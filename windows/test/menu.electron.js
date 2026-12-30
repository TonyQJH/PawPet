'use strict';

// Windows runner smoke test: load the production window, renderer, preload
// and IPC handlers. The mouse stays stationary, and no system clicks are sent.
const assert = require('node:assert/strict');
const { once } = require('node:events');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { app, ipcMain, Menu, nativeImage, screen } = require('electron');

app.setPath('userData', fs.mkdtempSync(path.join(os.tmpdir(), 'pawpet-menu-')));
require('../src/win_sensors').WindowsSensorBridge.prototype.start = () => {};

function fail(err) {
  console.error(err);
  app.exit(1);
}
process.on('uncaughtException', fail);
setTimeout(() => fail(new Error('Timed out waiting for the Windows menu')), 20000);

async function waitFor(check, message) {
  for (let i = 0; i < 80; ++i) {
    if (await check()) return;
    await new Promise(resolve => setTimeout(resolve, 40));
  }
  throw new Error(message);
}

app.whenReady().then(async () => {
  // A known opaque corner outside the former rounded #hit, plus a clear
  // center. This also verifies that alpha, not just element bounds, matters.
  const pixels = Buffer.alloc(128 * 128 * 4);
  for (let y = 6; y < 26; y++) pixels.fill(255, (y * 128 + 6) * 4, (y * 128 + 26) * 4);
  const idle = nativeImage.createFromBitmap(pixels, { width: 128, height: 128 }).toDataURL();
  require('../src/catalog').discoverPets = () => [{
    id: 'test', displayName: 'Test', kind: 'pawskin', seriesGroup: 'Test',
    assets: { idle }, clips: [], hasRealWalk: false,
  }];
  const created = once(app, 'browser-window-created');
  require('../src/main');
  const [, win] = await created;
  const contents = win.webContents;
  await once(contents, 'did-finish-load');
  await waitFor(() => contents.executeJavaScript('document.querySelector("#cover").naturalWidth === 128'),
    'Renderer never displayed the fixture');

  let ignored = true;
  ipcMain.on('set-ignore-mouse', (e, value) => { if (e.sender === contents) ignored = value; });
  const pt = screen.getCursorScreenPoint();
  win.setPosition(pt.x - 68, pt.y - 82);
  await waitFor(() => !ignored, 'Visible corner stayed click-through under the stationary pointer');
  win.setPosition(pt.x - 128, pt.y - 145);
  await waitFor(() => ignored, 'Transparent center still blocks the desktop');
  win.setPosition(pt.x - 68, pt.y - 82);
  await waitFor(() => !ignored, 'Re-entering a visible pixel did not restore clicks');
  console.log('PASS: Electron stationary cursor, visible corner and transparent center');

  let opened = 0, closed = 0;
  const popup = Menu.prototype.popup;
  Menu.prototype.popup = function (options) {
    assert.equal(options.window, win);
    this.once('menu-will-show', () => {
      opened++;
      setTimeout(() => this.closePopup(win), 150);
    });
    this.once('menu-will-close', () => { closed++; });
    return popup.call(this, options);
  };
  for (let i = 1; i <= 2; i++) {
    await contents.executeJavaScript(`document.elementFromPoint(68, 82).dispatchEvent(
      new MouseEvent('contextmenu', { bubbles: true, cancelable: true, button: 2, clientX: 68, clientY: 82 }))`);
    await waitFor(() => closed === i, 'Native menu did not open and close');
    assert.equal(opened, i);
  }
  console.log('PASS: two contextmenu events reached native Menu.popup and closed');
  app.exit(0);
}).catch(fail);
