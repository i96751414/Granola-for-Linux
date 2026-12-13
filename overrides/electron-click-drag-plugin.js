// Installed by granola-linux.sh in place of electron-click-drag-plugin's
// index.js, in app.asar.unpacked. The original is kept as index.granola.js.
//
// Granola calls startDrag(win.getNativeWindowHandle()) when you press the
// mouse on its floating meeting indicator, so a plain click calls it too. The
// plugin's Linux build only speaks X11. Under Wayland that handle is not an X
// window: the X server answers BadWindow, Xlib's default error handler exits
// the process, and Granola quits in the middle of the meeting. Wayland does
// not let apps move their own windows, so on Wayland startDrag does nothing.
// Under X11 the original is used unchanged. Today it rejects the Buffer
// Granola passes and Granola catches that, so there the indicator simply
// doesn't move.
'use strict';

function runsOnWayland() {
  // Mirrors how Chromium picks its Ozone backend.
  const { app } = require('electron');
  const platform = app.commandLine.getSwitchValue('ozone-platform');
  if (platform) return platform === 'wayland';
  const hint = app.commandLine.getSwitchValue('ozone-platform-hint');
  if (hint === 'x11') return false;
  if (hint === 'wayland') return Boolean(process.env.WAYLAND_DISPLAY);
  return Boolean(process.env.WAYLAND_DISPLAY) || process.env.XDG_SESSION_TYPE === 'wayland';
}

if (process.platform === 'linux' && runsOnWayland()) {
  module.exports = { startDrag() {} };
} else {
  // index.granola.js isn't listed in app.asar's header, so load it from the
  // real directory rather than through the app.asar path.
  const dir = __dirname.replace(/\.asar(?=[\\/])/, '.asar.unpacked');
  module.exports = require(require('path').join(dir, 'index.granola.js'));
}
