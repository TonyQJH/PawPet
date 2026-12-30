'use strict';

const assert = require('node:assert/strict');
const { test } = require('node:test');
const { EventEmitter } = require('node:events');
const { bindPetInput } = require('../src/pet-input');

function fixture() {
  const target = new EventEmitter();
  target.addEventListener = target.on;
  global.window = Object.assign(new EventEmitter(), {
    innerWidth: 256, innerHeight: 222, addEventListener: EventEmitter.prototype.on,
  });
  global.document = Object.assign(new EventEmitter(), { addEventListener: EventEmitter.prototype.on });
  let captured = null;
  target.setPointerCapture = id => { captured = id; };
  target.hasPointerCapture = id => captured === id;
  target.releasePointerCapture = id => {
    captured = null;
    target.emit('lostpointercapture', { pointerId: id });
  };
  const calls = { ignore: [], hover: [], ends: [], moves: [], pats: [], menus: 0, starts: 0 };
  const bridge = {
    onCursor(fn) { this.cursor = fn; },
    onResetPointer(fn) { this.reset = fn; },
    setIgnoreMouse: value => calls.ignore.push(value),
    hoverChanged: value => calls.hover.push(value),
    dragStart: () => calls.starts++,
    dragMove: (dx, dy) => calls.moves.push([dx, dy]),
    dragEnd: cancelled => calls.ends.push(cancelled),
    pat: (zone, twice) => calls.pats.push([zone, twice]),
    contextMenu: () => calls.menus++,
  };
  let opaque = true;
  const hit = (x, y) => opaque && x > 100 && x < 160 && y > 80 && y < 200 ? { nx: 0.5, ny: 0.5 } : null;
  const input = bindPetInput(target, hit, bridge, () => {});
  function send(type, overrides = {}) {
    const event = { pointerId: 1, clientX: 128, clientY: 145, screenX: -120, screenY: 880,
      button: 0, buttons: 1, timeStamp: 1000, preventDefault() {}, ...overrides };
    (type === 'pointermove' ? window : target).emit(type, event);
  }
  return { calls, bridge, send, input, setOpaque: value => { opaque = value; } };
}

test('native cursor sync and pose changes work without any pointermove', () => {
  const { bridge, calls, input, setOpaque } = fixture();
  bridge.cursor({ x: 0.5, y: 0.65 });
  bridge.cursor({ x: 0.5, y: 0.65 });
  setOpaque(false);
  input.tick(1);
  setOpaque(true);
  input.tick(2);
  bridge.cursor(null);
  assert.deepEqual(calls.ignore, [false, true, false, true]);
  assert.deepEqual(calls.hover, [true, false, true, false]);
});

test('right click survives a pose change, but empty space does not open a menu', () => {
  const { calls, send, setOpaque } = fixture();
  send('pointerdown', { button: 2, buttons: 2 });
  setOpaque(false);
  send('pointerup', { button: 2, buttons: 0 });
  send('contextmenu', { button: 2 });
  send('contextmenu', { button: 2, timeStamp: 1500 });
  assert.equal(calls.menus, 1);
  assert.equal(calls.starts, 0);
  assert.equal(calls.pats.length, 0);
});

for (const interrupt of ['pointercancel', 'lostpointercapture', 'blur', 'hide', 'released']) {
  test(`drag cleanup: ${interrupt}, late up and next tap`, () => {
    const { input, bridge, calls, send } = fixture();
    send('pointermove', { screenX: -100 });
    assert.equal(calls.starts, 0, 'no drag without a matching press');
    send('pointerdown');
    send('pointermove', { screenX: -105, screenY: 890 });
    assert.deepEqual(calls.moves, [[15, 10]]);
    assert(input.dragging);
    if (interrupt === 'blur') window.emit('blur');
    else if (interrupt === 'hide') bridge.reset();
    else if (interrupt === 'released') send('pointermove', { buttons: 0 });
    else send(interrupt);
    send('pointerup');
    assert.equal(input.dragging, false);
    assert.deepEqual(calls.ends, [true]);
    assert.equal(calls.ignore.at(-1), true);
    assert.equal(calls.pats.length, 0);
    send('pointerdown');
    send('pointerup');
    assert.deepEqual(calls.pats, [['face', false]]);
  });
}

test('only the initiating pointer finishes the drag, and capture loss is idempotent', () => {
  const { calls, send } = fixture();
  send('pointerdown');
  send('pointermove', { screenX: -110 });
  send('pointerup', { pointerId: 2 });
  assert.deepEqual(calls.ends, []);
  send('pointerup');
  send('lostpointercapture');
  assert.deepEqual(calls.ends, [false]);
  assert.equal(calls.pats.length, 0);
});
