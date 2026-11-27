"use strict";
// Runs before the app's own entry point. The bundle is the Windows build, so
// it calls Electron's Windows-only BrowserWindow methods on every window with
// no platform check. On Linux those methods don't exist; give them their
// "nothing to do" behavior so the features built on them stay idle.
const { BrowserWindow } = require("electron");

const noop = () => {};
const windowsOnly = {
  hookWindowMessage: noop,
  unhookWindowMessage: noop,
  unhookAllWindowMessages: noop,
  isWindowMessageHooked: () => false,
  setThumbarButtons: () => false,
  setThumbnailClip: () => false,
  setThumbnailToolTip: noop,
  setAppDetails: noop,
  setOverlayIcon: noop,
};
for (const [name, fn] of Object.entries(windowsOnly)) {
  if (typeof BrowserWindow.prototype[name] !== "function") {
    Object.defineProperty(BrowserWindow.prototype, name, { value: fn, writable: true, configurable: true });
  }
}

require("./launcher.js");
