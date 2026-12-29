'use strict';

const bubbleEl = document.getElementById('bubble');
const petBox = document.getElementById('pet-box');
const shadowEl = document.getElementById('shadow');
const coverEl = document.getElementById('cover');
const videoEl = document.getElementById('video');
const fxCanvas = document.getElementById('fx');
const hitEl = document.getElementById('hit');
const fxCtx = fxCanvas.getContext('2d');

let currentVideoURL = null;
let loopStart = 0;
let loopEnd = null;
let isSeeking = false;
let flippedX = false;
let peekEdge = null;
let isDizzy = false;
let isSleeping = false;
let isAirborne = false;
let dragTilt = 0;
let fileHovering = false;
let squashStart = -10;
let squashX = 1, squashY = 1;
let hearts = [];
let bubbleTimer = null;
let ignoringMouse = true;
let pointerInsideHit = false;

function resizeFX() {
  const dpr = window.devicePixelRatio || 1;
  fxCanvas.width = Math.round(window.innerWidth * dpr);
  fxCanvas.height = Math.round(window.innerHeight * dpr);
  fxCanvas.style.width = window.innerWidth + 'px';
  fxCanvas.style.height = window.innerHeight + 'px';
  fxCtx.setTransform(dpr, 0, 0, dpr, 0, 0);
}
window.addEventListener('resize', resizeFX);
resizeFX();

function setMouseIgnore(ignore) {
  if (ignoringMouse === ignore) return;
  ignoringMouse = ignore;
  window.pawpet.setIgnoreMouse(ignore);
}

// Click-through everywhere except inside #hit character silhouette!
window.addEventListener('pointermove', (e) => {
  if (dragging) return;
  const r = hitEl.getBoundingClientRect();
  const inside = e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom;
  if (inside !== pointerInsideHit) {
    pointerInsideHit = inside;
    window.pawpet.hoverChanged(inside);
  }
  setMouseIgnore(!inside);
});

window.addEventListener('pointerleave', () => {
  if (!dragging) {
    if (pointerInsideHit) {
      pointerInsideHit = false;
      window.pawpet.hoverChanged(false);
    }
    setMouseIgnore(true);
  }
});

// Seamless transparent VP9 WebM video playback with mid-stride loop & zero blank flash
function playVideo(url, startSec, endSec) {
  if (!url) {
    if (currentVideoURL) {
      currentVideoURL = null;
      isSeeking = false;
      videoEl.pause();
      videoEl.style.opacity = '0';
      coverEl.style.opacity = '1';
      window.pawpet.videoReady(false);
    }
    return;
  }
  if (currentVideoURL === url && loopStart === startSec && loopEnd === endSec) {
    if (!isSeeking && videoEl.paused) videoEl.play().catch(() => {});
    return;
  }
  currentVideoURL = url;
  loopStart = startSec || 0;
  loopEnd = endSec || null;
  isSeeking = loopStart > 0;
  window.pawpet.videoReady(false);

  // Keep cover visible while switching video so there is never an invisible flash
  videoEl.style.opacity = '0';
  coverEl.style.opacity = '1';
  videoEl.src = url;
  videoEl.load();
}

videoEl.addEventListener('loadeddata', () => {
  if (!currentVideoURL) return;
  if (loopStart > 0) {
    try {
      videoEl.currentTime = loopStart;
    } catch (_) {
      isSeeking = false;
      revealAndPlay();
    }
  } else {
    revealAndPlay();
  }
});

videoEl.addEventListener('seeked', () => {
  if (!currentVideoURL) return;
  if (isSeeking) {
    isSeeking = false;
    revealAndPlay();
  }
});

videoEl.addEventListener('timeupdate', () => {
  if (loopEnd && !isSeeking && videoEl.currentTime >= loopEnd) {
    videoEl.currentTime = loopStart;
  }
});

videoEl.addEventListener('ended', () => {
  if (!currentVideoURL) return;
  videoEl.currentTime = loopStart;
  videoEl.play().catch(() => {});
});

function revealAndPlay() {
  videoEl.play().then(() => {
    videoEl.style.opacity = '1';
    coverEl.style.opacity = '0';
    window.pawpet.videoReady(true);
  }).catch(() => {});
}

// Receive state from main process
window.pawpet.onRenderState((st) => {
  if (st.coverURL && coverEl.src !== st.coverURL) {
    coverEl.src = st.coverURL;
  }
  flippedX = !!st.flippedX;
  peekEdge = st.peekEdge || null;
  isDizzy = !!st.isDizzy;
  isSleeping = !!st.isSleeping;
  isAirborne = !!st.isAirborne;
  shadowEl.style.opacity = (dragging || isAirborne || peekEdge) ? '0' : '1';
  playVideo(st.videoURL, st.loopStart || 0, st.loopEnd || null);
});

window.pawpet.onBubble(({ text, duration }) => {
  if (bubbleTimer) clearTimeout(bubbleTimer);
  if (!text) {
    bubbleEl.classList.remove('show');
    return;
  }
  bubbleEl.textContent = text;
  bubbleEl.classList.add('show');
  bubbleTimer = setTimeout(() => bubbleEl.classList.remove('show'), (duration || 3.6) * 1000);
});

window.pawpet.onFX((ev) => {
  const now = performance.now() / 1000;
  if (ev.hearts) spawnHearts(ev.hearts, now);
  if (ev.squash) squashStart = now;
});

function spawnHearts(count, now) {
  const cx = window.innerWidth / 2;
  const cy = window.innerHeight * 0.42;
  for (let i = 0; i < count; i++) {
    const spread = i - (count - 1) / 2;
    hearts.push({
      x: cx + spread * 14 + (Math.random() * 12 - 6),
      y: cy + (Math.random() * 10 - 5),
      vx: spread * 14 + (Math.random() * 16 - 8),
      vy: -(36 + Math.random() * 18),
      born: now + i * 0.06,
      scale: 0.85 + Math.random() * 0.3,
    });
  }
}

// Mouse drag, multi-zone patting, double-click feeding & right-click context menu
let dragging = false;
let downScreenX = 0, downScreenY = 0;
let lastScreenX = 0, lastScreenY = 0;
let dragMoved = false;

function classifyZone(clientX, clientY) {
  const r = hitEl.getBoundingClientRect();
  let nx = (clientX - r.left) / Math.max(1, r.width);
  const nyFromTop = (clientY - r.top) / Math.max(1, r.height);
  if (flippedX) nx = 1 - nx;
  if (nyFromTop <= 0.42) return 'head';
  if (nyFromTop <= 0.64 && nx >= 0.25 && nx <= 0.75) return 'face';
  if (nyFromTop > 0.64 && nx >= 0.56) return 'tail';
  return 'body';
}

hitEl.addEventListener('pointerdown', (e) => {
  if (e.button === 2) return;
  if (e.button !== 0) return;
  hitEl.setPointerCapture(e.pointerId);
  downScreenX = lastScreenX = e.screenX;
  downScreenY = lastScreenY = e.screenY;
  dragMoved = false;
  setMouseIgnore(false);
});

hitEl.addEventListener('pointermove', (e) => {
  if (!(e.buttons & 1)) return;
  const dxTotal = e.screenX - downScreenX;
  const dyTotal = e.screenY - downScreenY;
  if (!dragMoved && Math.hypot(dxTotal, dyTotal) > 4) {
    dragMoved = true;
    dragging = true;
    shadowEl.style.opacity = '0';
    window.pawpet.dragStart();
  }
  if (!dragMoved) return;
  const stepX = e.screenX - lastScreenX;
  const stepY = e.screenY - lastScreenY;
  lastScreenX = e.screenX;
  lastScreenY = e.screenY;
  const targetTilt = Math.max(-0.14, Math.min(0.14, stepX * 0.009));
  dragTilt = dragTilt * 0.65 + targetTilt * 0.35;
  window.pawpet.dragMove(stepX, stepY);
});

hitEl.addEventListener('pointerup', (e) => {
  if (e.button !== 0) return;
  if (hitEl.hasPointerCapture(e.pointerId)) {
    hitEl.releasePointerCapture(e.pointerId);
  }
  if (dragMoved) {
    dragMoved = false;
    dragging = false;
    window.pawpet.dragEnd();
  } else {
    const zone = classifyZone(e.clientX, e.clientY);
    window.pawpet.pat(zone, e.detail >= 2);
  }
});

hitEl.addEventListener('contextmenu', (e) => {
  e.preventDefault();
  window.pawpet.contextMenu();
});

// Read-only File Drag & Drop onto pet
window.addEventListener('dragover', (e) => {
  e.preventDefault();
  fileHovering = true;
  setMouseIgnore(false);
});
window.addEventListener('dragleave', () => {
  fileHovering = false;
});
window.addEventListener('drop', (e) => {
  e.preventDefault();
  fileHovering = false;
  const files = e.dataTransfer && e.dataTransfer.files;
  if (files && files.length > 0) {
    const f = files[0];
    window.pawpet.fileDrop(f.name || '文件', f.size || 0);
  } else {
    const text = (e.dataTransfer && e.dataTransfer.getData('text/plain') || '').trim();
    if (text) {
      const snippet = text.length > 16 ? text.slice(0, 16) + '…' : text;
      window.pawpet.fileDrop(snippet, text.length);
    }
  }
});

// 60Hz transforms + FX canvas (hearts, dizzy stars, sleeping zZ)
let lastFXTime = performance.now() / 1000;
function drawStar(cx, cy, r, spin) {
  fxCtx.save();
  fxCtx.translate(cx, cy);
  fxCtx.rotate(spin);
  fxCtx.beginPath();
  for (let i = 0; i < 10; i++) {
    const a = (i * Math.PI) / 5 - Math.PI / 2;
    const rad = i % 2 === 0 ? r : r * 0.48;
    const px = Math.cos(a) * rad, py = Math.sin(a) * rad;
    if (i === 0) fxCtx.moveTo(px, py); else fxCtx.lineTo(px, py);
  }
  fxCtx.closePath();
  fxCtx.fillStyle = '#ffd142';
  fxCtx.strokeStyle = 'rgba(118, 69, 36, 0.92)';
  fxCtx.lineWidth = 1.4;
  fxCtx.fill();
  fxCtx.stroke();
  fxCtx.restore();
}

function frameLoop() {
  const now = performance.now() / 1000;
  const dt = Math.min(0.05, Math.max(0.001, now - lastFXTime));
  lastFXTime = now;

  // Squash bounce
  const sqAge = now - squashStart;
  if (sqAge >= 0 && sqAge < 0.34) {
    const p = sqAge / 0.34;
    const env = Math.exp(-p * 5.2) * Math.sin(p * Math.PI * 2.5);
    squashX = 1 + env * 0.22;
    squashY = 1 - env * 0.20;
  } else {
    squashX = 1; squashY = 1;
  }

  if (!dragging && Math.abs(dragTilt) > 0.003) dragTilt *= 0.80;
  else if (!dragging) dragTilt = 0;

  const peekAngle = peekEdge === 'left' ? 0.22 : (peekEdge === 'right' ? -0.22 : 0);
  const dizzyAngle = isDizzy ? Math.sin(now * 8.5) * 0.12 : 0;
  const shiftX = isDizzy ? Math.sin(now * 8.5) * 2.5 : 0;
  const hoverScale = fileHovering ? 1.07 : 1.0;
  const sx = (flippedX ? -1 : 1) * squashX * hoverScale;
  const sy = squashY * hoverScale;
  const rot = dragTilt + peekAngle + dizzyAngle;
  petBox.style.transform = `translateX(${shiftX.toFixed(2)}px) rotate(${rot.toFixed(4)}rad) scale(${sx.toFixed(4)}, ${sy.toFixed(4)})`;

  // Draw FX
  fxCtx.clearRect(0, 0, window.innerWidth, window.innerHeight);
  const bodyH = window.innerHeight - 52;

  if (isDizzy) {
    const topY = 58 + bodyH * 0.08;
    const cx = window.innerWidth / 2;
    const rx = bodyH * 0.24, ry = Math.max(6, bodyH * 0.05);
    fxCtx.save();
    fxCtx.translate(cx, topY);
    fxCtx.rotate(-0.08);
    fxCtx.strokeStyle = 'rgba(255, 240, 173, 0.85)';
    fxCtx.lineWidth = 1.6;
    fxCtx.beginPath();
    fxCtx.ellipse(0, 0, rx, ry, 0, 0, Math.PI * 2);
    fxCtx.stroke();
    for (let i = 0; i < 3; i++) {
      const th = now * 4.2 + i * (2 * Math.PI / 3);
      const depth = 0.82 + 0.28 * ((1 + Math.sin(th)) * 0.5);
      drawStar(rx * Math.cos(th), ry * Math.sin(th), Math.max(6, bodyH * 0.06) * depth, th * 1.4);
    }
    fxCtx.restore();
  }

  if (isSleeping && !isDizzy) {
    const cycle = (now % 2.6) / 2.6;
    for (let i = 0; i < 2; i++) {
      const p = (cycle + i * 0.5) % 1;
      const a = Math.sin(p * Math.PI);
      const sz = Math.max(11, bodyH * (0.095 + 0.03 * p));
      const x = window.innerWidth / 2 + bodyH * 0.22 + p * 14;
      const y = 52 + bodyH * 0.28 - p * 20;
      fxCtx.font = `bold ${sz.toFixed(1)}px sans-serif`;
      fxCtx.lineWidth = 3;
      fxCtx.strokeStyle = `rgba(255,255,255,${(a * 0.95).toFixed(2)})`;
      fxCtx.fillStyle = `rgba(117,107,224,${a.toFixed(2)})`;
      const ch = i === 0 ? 'z' : 'Z';
      fxCtx.strokeText(ch, x, y);
      fxCtx.fillText(ch, x, y);
    }
  }

  if (hearts.length) {
    hearts = hearts.filter((h) => {
      const age = now - h.born;
      if (age > 1.15) return false;
      if (age >= 0) {
        h.x += h.vx * dt;
        h.y += h.vy * dt;
        h.vx *= 0.96;
        const t = Math.min(1, age / 1.15);
        const alpha = t < 0.2 ? t / 0.2 : Math.max(0, 1 - (t - 0.2) / 0.8);
        const sz = Math.max(13, bodyH * 0.115) * h.scale * (0.75 + 0.35 * Math.min(1, t * 2));
        fxCtx.font = `bold ${sz.toFixed(1)}px sans-serif`;
        fxCtx.lineWidth = 2.5;
        fxCtx.strokeStyle = `rgba(255,255,255,${(alpha * 0.9).toFixed(2)})`;
        fxCtx.fillStyle = `rgba(252,102,138,${alpha.toFixed(2)})`;
        fxCtx.strokeText('♥', h.x - sz / 2, h.y);
        fxCtx.fillText('♥', h.x - sz / 2, h.y);
      }
      return true;
    });
  }

  requestAnimationFrame(frameLoop);
}
requestAnimationFrame(frameLoop);
