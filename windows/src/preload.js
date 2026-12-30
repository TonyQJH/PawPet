'use strict';

const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('pawpet', {
  onRenderState: (cb) => ipcRenderer.on('render-state', (_ev, payload) => cb(payload)),
  onBubble: (cb) => ipcRenderer.on('show-bubble', (_ev, payload) => cb(payload)),
  onFX: (cb) => ipcRenderer.on('fx-event', (_ev, payload) => cb(payload)),
  onCursor: (cb) => ipcRenderer.on('pet-cursor', (_ev, point) => cb(point)),
  onResetPointer: (cb) => ipcRenderer.on('reset-pointer', () => cb()),
  setIgnoreMouse: (ignore) => ipcRenderer.send('set-ignore-mouse', !!ignore),
  pat: (zone, isDouble) => ipcRenderer.send('pet-pat', { zone, isDouble: !!isDouble }),
  dragStart: () => ipcRenderer.send('pet-drag-start'),
  dragMove: (dx, dy) => ipcRenderer.send('pet-drag-move', { dx, dy }),
  dragEnd: (cancelled) => ipcRenderer.send('pet-drag-end', !!cancelled),
  hoverChanged: (hovering) => ipcRenderer.send('pet-hover', !!hovering),
  contextMenu: () => ipcRenderer.send('pet-context-menu'),
  fileDrop: (name, sizeBytes) => ipcRenderer.send('pet-file-drop', { name, sizeBytes }),
  videoReady: (ready) => ipcRenderer.send('video-ready', !!ready),
});

contextBridge.exposeInMainWorld('cityPrompt', {
  onInit: (cb) => ipcRenderer.on('init-city', (_ev, val) => cb(val)),
  submit: (val) => ipcRenderer.send('city-prompt-submit', String(val || '')),
  cancel: () => ipcRenderer.send('city-prompt-cancel'),
});
