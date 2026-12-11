// `vscreen` in the shell: the conversation's virtual screen, a phone-sized screen
// the app owns — pages and web apps on this phone, or the screen of another phone
// running Agent-VScreen (plugins/vscreen). Like `browser`, the actions and their
// arguments come from the app's catalog, so this file only parses a command line
// and hands it over.
import path from 'node:path';
import { describe } from '../plugins/ios-native/binding.mjs';
import { invokeDeviceTool } from '../plugins/ios-native/cli.mjs';
import { actionCaller, nativeCommand, resultText } from './action-command.mjs';
import { optionHelp, parseOptions } from './cli-arguments.mjs';

export function vscreenAvailable() {
  return describe('vscreen') !== null;
}

/** One `vscreen` command line, read against the app's catalog. */
export function parseVScreenCommand(argv, catalog) {
  const [op, ...rest] = argv;
  if (!op || op === '--help' || (op === 'help' && !rest.length)) {
    return { help: 'vscreen <action> [arguments]\n' + catalog.actions.map(item => item.name).join(', ')
      + '\nUse vscreen help <action> for parameters.' };
  }
  const name = op === 'help' ? rest[0] : op;
  const action = catalog.actions.find(item => item.name === name);
  if (!action) throw new Error('Unknown vscreen command. Run vscreen --help.');
  const takes = action.takes ?? [], needs = action.needs ?? [];
  const properties = Object.fromEntries(catalog.params.filter(p => takes.includes(p.name)).map(p => [p.name, p.schema]));
  if (action.image) properties.out = { type: 'string', description: 'Save the picture to a file.' };
  if (op === 'help' || rest[0] === '--help') {
    return { help: [action.does, 'vscreen ' + [name, ...needs.map(key => '<' + key + '>')].join(' '), ...optionHelp(properties)].join('\n') };
  }
  const { out, ...params } = parseOptions(rest, properties, needs);
  if (out === '') throw new Error('--out needs a file path');
  return { args: { action: name, ...params }, out };
}

export function vscreenCommand(defineCommand, { catalog = () => describe('vscreen'), invoke = invokeDeviceTool } = {}) {
  return nativeCommand(defineCommand, 'vscreen', async (argv, shell) => {
    const parsed = parseVScreenCommand(argv, catalog());
    if (parsed.help !== undefined) return parsed.help;
    const { args, out } = parsed;
    const owner = actionCaller();
    const signal = shell.signal ?? owner.signal;
    signal.throwIfAborted();
    const absolute = file => path.posix.resolve('/', shell.cwd, file);
    const result = await invoke(owner.tools, owner.agent, 'vscreen', args, signal);
    const lines = [resultText(result)];
    for (const block of result.content.filter(block => block.type === 'image')) {
      const attachments = owner.agent.ctx.get('attachments');
      let file = attachments.imageHostPath(block.attachment);
      if (out !== undefined) {
        const stored = await attachments.readImage(block.attachment, signal);
        signal.throwIfAborted();
        file = absolute(out);
        await shell.fs.writeFile(file, stored.data);
      } else if (owner.images) {
        owner.images.push(block);
      } else if (!file) {
        throw new Error(`Use vscreen ${args.action} --out <file> to save the picture.`);
      }
      if (file) lines.push('Image file: ' + file);
    }
    return lines.filter(Boolean).join('\n');
  });
}
