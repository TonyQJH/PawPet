'use strict';

// Coordinates are CSS pixels. Undo the pet's transform, then the centered
// object-fit:contain of the bottom-aligned image, canvas or video.
function sourcePoint(x, y, box, media) {
  const width = media.videoWidth ?? media.naturalWidth ?? media.width;
  const height = media.videoHeight ?? media.naturalHeight ?? media.height;
  if (!width || !height) return null;
  const scale = Math.min(media.offsetWidth / width, media.offsetHeight / height);
  if (!(scale > 0)) return null;
  const pivotY = box.offsetHeight * 0.85;
  const inverse = new DOMMatrix(box.style.transform || undefined).inverse();
  const p = inverse.transformPoint({
    x: x - box.offsetLeft - box.offsetWidth / 2,
    y: y - box.offsetTop - pivotY,
  });
  const u = p.x / scale + width / 2;
  const v = (p.y + pivotY - box.offsetHeight + media.offsetHeight / 2) / scale + height / 2;
  if (!(u >= 0 && u < width && v >= 0 && v < height)) return null;
  return { u, v, scale, nx: u / width, ny: v / height };
}

function createPetHitTest(box, getMedia) {
  const sample = document.createElement('canvas');
  sample.width = sample.height = 3;
  const ctx = sample.getContext('2d', { willReadFrequently: true });
  let unreadable = null;
  return (x, y) => {
    const media = getMedia();
    if (!media) return null;
    const p = sourcePoint(x, y, box, media);
    if (!p) return null;
    // Only sample a small patch under the cursor. Include thin, antialiased
    // edges, but never use the bubble, shadow or visual effects as a hit.
    const key = media.currentSrc || media.src || media;
    if (!ctx || unreadable === key) return p;
    try {
      const radius = 1.5 / p.scale;
      ctx.clearRect(0, 0, 3, 3);
      ctx.drawImage(media, p.u - radius, p.v - radius, radius * 2, radius * 2, 0, 0, 3, 3);
      const pixels = ctx.getImageData(0, 0, 3, 3).data;
      for (let i = 3; i < pixels.length; i += 4) if (pixels[i] >= 16) return p;
      return null;
    } catch (err) {
      // Imported media can be origin-restricted. Keep the fitted bounds
      // usable without relaxing Chromium's security or tainting later pets.
      if (err.name === 'SecurityError') {
        unreadable = key;
        sample.width = 3;
      }
      return p;
    }
  };
}

function zoneAt({ nx, ny }) {
  if (ny <= 0.42) return 'head';
  if (ny <= 0.64 && nx >= 0.25 && nx <= 0.75) return 'face';
  if (ny > 0.64 && nx >= 0.56) return 'tail';
  return 'body';
}

function bindPetInput(target, hitTest, bridge, onTilt) {
  let cursor = null, press = null, lastTap = null;
  let hovering = false, ignored = true, fileHovering = false;
  let lastProbe = 0, secondaryUp = -Infinity;

  function refresh() {
    const inside = !!(press || fileHovering || (cursor && hitTest(cursor.x, cursor.y)));
    const ignore = !inside;
    if (ignore !== ignored) {
      ignored = ignore;
      bridge.setIgnoreMouse(ignored);
    }
    if (!press && !fileHovering && inside !== hovering) {
      hovering = inside;
      bridge.hoverChanged(inside);
    }
  }

  function locate(x, y) {
    cursor = x >= 0 && x < window.innerWidth && y >= 0 && y < window.innerHeight ? { x, y } : null;
    refresh();
  }

  function finish(e, cancelled) {
    if (!press || (e && e.pointerId !== press.id)) return;
    const held = press;
    press = null; // lostpointercapture can follow a perfectly normal release
    if (target.hasPointerCapture(held.id)) target.releasePointerCapture(held.id);
    if (held.dragging) bridge.dragEnd(cancelled);
    if (!cancelled && held.button === 2) secondaryUp = e.timeStamp;
    if (!cancelled && !held.dragging && held.button === 0) {
      const double = e.detail >= 2 || !!(lastTap && e.timeStamp - lastTap.time < 300 &&
        Math.hypot(e.screenX - lastTap.x, e.screenY - lastTap.y) <= 8);
      lastTap = double ? null : { time: e.timeStamp, x: e.screenX, y: e.screenY };
      bridge.pat(zoneAt(held.point), double);
    } else {
      lastTap = null;
    }
    if (cancelled) locate(-1, -1);
    else locate(e.clientX, e.clientY);
  }

  function reset() {
    fileHovering = false;
    lastTap = null;
    secondaryUp = -Infinity;
    finish(null, true);
    locate(-1, -1);
  }

  target.addEventListener('pointerdown', e => {
    if (press || (e.button !== 0 && e.button !== 2)) return;
    secondaryUp = -Infinity;
    const point = hitTest(e.clientX, e.clientY);
    if (!point) return;
    target.setPointerCapture(e.pointerId);
    press = { id: e.pointerId, button: e.button, point, dragging: false,
      x: e.screenX, y: e.screenY, lastX: e.screenX, lastY: e.screenY };
    refresh();
  });

  window.addEventListener('pointermove', e => {
    if (!press) { locate(e.clientX, e.clientY); return; }
    if (e.pointerId !== press.id) return;
    if (!(e.buttons & (press.button === 0 ? 1 : 2))) { finish(e, true); return; }
    if (press.button !== 0) return;
    if (!press.dragging) {
      if (Math.hypot(e.screenX - press.x, e.screenY - press.y) <= 4) return;
      press.dragging = true;
      bridge.dragStart();
    }
    const dx = e.screenX - press.lastX, dy = e.screenY - press.lastY;
    press.lastX = e.screenX;
    press.lastY = e.screenY;
    onTilt(dx);
    bridge.dragMove(dx, dy);
  });
  target.addEventListener('pointerup', e => finish(e, false));
  target.addEventListener('pointercancel', e => finish(e, true));
  target.addEventListener('lostpointercapture', e => finish(e, true));
  target.addEventListener('contextmenu', e => {
    e.preventDefault();
    // Windows can dispatch contextmenu after pointerup. Honor the original
    // press even if the active frame changed beneath it before release.
    const releasedRight = e.timeStamp >= secondaryUp && e.timeStamp - secondaryUp < 250;
    secondaryUp = -Infinity;
    if (press?.dragging || (!press && !releasedRight && !hitTest(e.clientX, e.clientY))) return;
    finish(null, true);
    bridge.contextMenu();
  });
  window.addEventListener('pointerleave', () => locate(-1, -1));
  window.addEventListener('blur', reset);
  window.addEventListener('pagehide', reset);
  document.addEventListener('visibilitychange', () => { if (document.hidden) reset(); });
  bridge.onResetPointer(reset);
  bridge.onCursor(point => {
    if (point) locate(point.x * window.innerWidth, point.y * window.innerHeight);
    else locate(-1, -1);
  });

  return {
    get dragging() { return !!press?.dragging; },
    get fileHovering() { return fileHovering; },
    setFileHover(value) { fileHovering = value; refresh(); },
    // A pose or a flip can change the pixel under an unmoving mouse.
    tick(now) {
      if (!press && !fileHovering && cursor && now - lastProbe >= 1 / 30) {
        lastProbe = now;
        refresh();
      }
    },
  };
}

if (typeof module !== 'undefined') module.exports = { bindPetInput, createPetHitTest, sourcePoint };
