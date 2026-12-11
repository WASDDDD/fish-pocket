// The agent's own display surface, as the `vscreen` command (run through `bash`)
// and the tool behind it.
//
// A virtual screen is a WKWebView the app owns and the agent fills: it writes
// the HTML, clicks by coordinate, types, and reads the screen back as text and
// as pixels. It is deliberately not the browser — no page the user signed in to
// is reachable from it, and its storage goes away with the screen — so it is
// the place to build a form, a chart or a small interface of your own and then
// look at what you built.
//
// Like `browser`, the operations are listed by the app (`VScreenCatalog.swift`
// on the other side of the addon), so this tool only shapes that list into a
// tool and passes calls through: a new screen ability is written in the app
// alone. The definition is registered the way `browser`'s is (cli.mjs): gated
// behind the command, never listed to the model, so the tool list a
// conversation sends stays the same.
import { defineTool } from '@deepseek-ai/dsh-tools';
import { capabilities, describe, invoke as invokeNative } from '../ios-native/binding.mjs';
import { ENGINE_CLAIM } from '../ios-native/caller.mjs';
import { registerDeviceTools } from '../ios-native/cli.mjs';

const invoke = (op, args) => invokeNative('vscreen', op, args, ENGINE_CLAIM);

const RESULT_LIMIT = 12000;

function cut(value, limit, what) {
  if (typeof value !== 'string' || value.length <= limit) return value ?? '';
  return `${value.slice(0, limit)}\n… ${what} cut at ${limit} of ${value.length} characters`;
}

const NO_CATALOG = {
  description: 'Use a virtual screen of this conversation: a display the app renders, which you fill with '
    + 'HTML you write, click, type into and read back as text or as a picture. '
    + 'Its actions are listed by the app, and this build of the app lists none.',
  actions: [],
  params: [],
};

function describeVScreen(catalog) {
  const lines = [typeof catalog.description === 'string' ? catalog.description : NO_CATALOG.description];
  if (catalog.actions?.length) {
    lines.push('', 'Actions:');
    for (const action of catalog.actions) {
      const needs = action.needs?.length ? ` (needs ${action.needs.map((name) => `\`${name}\``).join(', ')})` : '';
      lines.push(`- \`${action.name}\`${needs}: ${action.does}`);
    }
  }
  return lines.join('\n');
}

function vscreenParameters(catalog) {
  const names = (catalog.actions ?? []).map((action) => action.name);
  const parameters = {
    action: {
      type: 'string',
      ...(names.length > 0 ? { enum: names } : {}),
      description: 'what to do; the Actions list says what each one takes',
      required: true,
    },
  };
  for (const param of catalog.params ?? []) {
    // `session` is this tool's to fill in, never the model's.
    if (typeof param?.name !== 'string' || param.name === 'action' || param.name === 'session') continue;
    if (param.schema === null || typeof param.schema !== 'object') continue;
    parameters[param.name] = { ...param.schema };
  }
  return parameters;
}

/**
 * Refuse a picture the model on this route could not look at: it would
 * otherwise be stored and sent to a model that rejects it, and the whole turn
 * would fail instead of this call.
 */
async function assertSeesImages(ctx, exec) {
  const routed = exec.agent?.session.requestHeader?.()?.config;
  const provider = routed?.provider ?? exec.agent?.options?.provider;
  const model = routed?.model ?? exec.agent?.options?.model;
  const llm = ctx.get('llm');
  if (provider === undefined || model === undefined || llm === undefined) {
    throw new Error('vscreen: could not tell which model this conversation uses, so no picture was taken');
  }
  const info = await llm.resolveModelInfo(provider, model, exec.signal);
  if (!info.inputModalities?.includes('image')) {
    throw new Error(`vscreen: model "${model}" cannot look at images, so no picture was taken. `
      + 'Use `inspect` for the text, or `eval` to measure layout and styles.');
  }
}

function renderScreen(value) {
  if (value?.image?.attachmentId !== undefined) {
    const where = typeof value.app === 'string' && value.app ? ` of ${value.app}` : '';
    const said = typeof value.text === 'string' && value.text ? value.text : 'what the screen shows now';
    return [
      {
        type: 'text',
        text: `The virtual screen${where}, ${value.image.width}x${value.image.height} px: ${said}`,
      },
      { type: 'image', attachment: value.image },
    ];
  }
  // A run answers with the host's own sentence, where it stopped (`code`/`next`), and the
  // elements it saw. Nothing here is drawn by this app, so there is no page title or viewport.
  const head = typeof value?.app === 'string' && value.app ? value.app : 'the virtual screen';
  const size = value?.size ? `${value.size.width}x${value.size.height} px` : '';
  const lines = [[head, size].filter(Boolean).join(' · ')];
  if (typeof value?.text === 'string' && value.text) lines.push(value.text);
  if (value?.ok === false) lines.push(`stopped: ${value.code ?? 'unknown'}; next: ${value.next ?? 'look'}`);
  if (Array.isArray(value?.notes) && value.notes.length) lines.push(...value.notes.map((note) => '- ' + note));
  if (Array.isArray(value?.elements) && value.elements.length) {
    lines.push(`${value.elements.length} element(s):`);
    for (const node of value.elements) {
      const where = node.x === undefined ? '' : ` @ ${node.x},${node.y}`;
      const label = node.text || node.desc || '';
      lines.push(`- #${node.n}${label ? ' ' + label : ''}${where}${node.clickable ? ' (tappable)' : ''}`);
    }
  }
  const text = lines.filter(Boolean).join('\n');
  return [{ type: 'text', text: text || JSON.stringify(value ?? null) }];
}

/**
 * The virtual screen tool. Needs the engine like the browser's does: a picture
 * goes into the attachment store, which is how an image reaches the model.
 * @param ctx - the context the tool is registered in.
 * @param catalog - what the app's screens can do; read from the app by default.
 */
function vscreen(ctx, catalog = describe('vscreen') ?? NO_CATALOG) {
  return defineTool({
    name: 'vscreen',
    description: describeVScreen(catalog),
    parameters: vscreenParameters(catalog),
    output: { schema: { type: 'json' }, render: (args, value) => renderScreen(value) },
    execute: async (args, exec) => {
      // A screen belongs to a conversation, so a call from outside one has
      // nowhere to go.
      const session = exec?.agent?.session?.id;
      if (typeof session !== 'string' || session.length === 0) {
        throw new Error('vscreen: this call is not part of a conversation, so there is no screen to use');
      }
      const { action, ...rest } = args;
      if (typeof action !== 'string' || action.length === 0) {
        throw new Error('vscreen: give an action; the Actions list says what each one takes');
      }
      const shows = catalog.actions?.find((entry) => entry.name === action)?.image === true;
      const attachments = ctx.get('attachments');
      if (shows) {
        if (attachments === undefined) throw new Error('vscreen: this engine has no attachment store, so it cannot show images');
        await assertSeesImages(ctx, exec);
      }
      const value = await invoke(action, { ...rest, session });
      if (typeof value?.image?.data !== 'string') return value;

      // The picture goes to the attachment store; the model gets a reference.
      if (attachments === undefined) throw new Error('vscreen: this engine has no attachment store, so it cannot show images');
      if (!shows) await assertSeesImages(ctx, exec);
      const ref = await attachments.saveImage({
        data: Buffer.from(value.image.data, 'base64'),
        mediaType: value.image.mediaType,
        name: value.image.name ?? 'vscreen-shot.jpg',
      });
      return {
        ...value,
        image: {
          attachmentId: ref.attachmentId,
          mediaType: ref.mediaType,
          bytes: ref.bytes,
          width: ref.width,
          height: ref.height,
          ...(ref.originalDimensions === undefined ? {} : { originalDimensions: { ...ref.originalDimensions } }),
        },
      };
    },
  });
}

export default function VScreen(ctx) {
  const available = capabilities();
  if (available === null || available.vscreen === undefined) {
    ctx.logger.debug('no vscreen capability in this build; the virtual screen is off');
    return;
  }
  const catalog = describe('vscreen') ?? NO_CATALOG;
  ctx.inject(['tools'], (toolsCtx) => {
    const definition = vscreen(toolsCtx, catalog);
    registerDeviceTools(toolsCtx, [definition], new Map([[definition.name, 'vscreen']]));
    toolsCtx.logger.info('virtual screen: %s', (catalog.actions ?? []).map((action) => action.name).join(', '));
  });
}
