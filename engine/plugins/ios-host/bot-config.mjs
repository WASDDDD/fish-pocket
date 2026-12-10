// Apply the app's defaults after Cordis has resolved the user's profile. The
// config editor still owns the original value, including across live edits.
export function apply(ctx) {
  ctx.on('internal/config', (fiber, next) => {
    const config = next();
    const entry = fiber.entry;
    if (entry?.options.id !== 'bot' || entry.options.name !== 'ds-bot' || fiber.parent.fiber?.entry === entry) {
      return config;
    }
    return {
      ...config,
      mainName: config?.mainName ?? '大肥鱼',
      mainRole: config?.mainRole ?? '',
      updateCheck: false,   // The app pins the plugin version.
      commandShield: false, // The native composer already filters commands and supports /export.
      telemetry: false,     // The app doesn't offer DS Bot's consent prompt.
    };
  }, { prepend: true, global: true });
  ctx.provide('iosBotConfig', true);
}
