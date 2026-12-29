'use strict';

const fs = require('fs');
const path = require('path');
const https = require('https');
const { pathToFileURL } = require('url');
const { app, BrowserWindow, Tray, Menu, ipcMain, screen, powerMonitor, nativeImage } = require('electron');
const {
  SpinDetector,
  getBioPeriod,
  ChimeMonitor,
  parseWttrJSON,
  detectOuterScreenEdge,
  PetBrain,
} = require('./brain');

const SIZES = {
  small:  { label: '小 (130px)', width: 196, height: 182 },
  medium: { label: '中 (170px)', width: 256, height: 222 },
  large:  { label: '大 (215px)', width: 322, height: 267 },
  xlarge: { label: '超大 (260px)', width: 388, height: 312 },
};

const PRESET_CITIES = [
  { label: '自动定位', value: '' },
  { label: '深圳', value: '深圳' },
  { label: '北京', value: '北京' },
  { label: '上海', value: '上海' },
  { label: '广州', value: '广州' },
  { label: '杭州', value: '杭州' },
  { label: '成都', value: '成都' },
  { label: '武汉', value: '武汉' },
  { label: '南京', value: '南京' },
  { label: '西安', value: '西安' },
];

const DEFAULT_PREFS = {
  size: 'medium',
  mode: 'wander',
  bubblesEnabled: true,
  alwaysOnTop: true,
  visible: true,
  bioClockEnabled: true,
  chimeEnabled: true,
  weatherReactionEnabled: true,
  weatherCity: '',
  edgePeekEnabled: true,
  originX: null,
  originY: null,
  firstMetTimestamp: Date.now(),
  totalPats: 0,
  totalFeeds: 0,
};

let prefs = { ...DEFAULT_PREFS };
let mainWin = null;
let teaserWin = null;
let tray = null;
let brain = null;
let coverURL = '';
let clips = [];
let videoReady = false;
let spin = new SpinDetector();
let chimeMonitor = new ChimeMonitor();
let edgePeek = null;
let isHoveringPeek = false;
let dragRelX = 0, dragRelY = 0;
let lastTick = performance.now() / 1000;
let lastSensorPoll = 0;
let lastWeatherTime = 0;
let weatherInFlight = false;
let lastSentRenderKey = '';

function statePath() {
  return path.join(app.getPath('userData'), 'state.json');
}

function loadPrefs() {
  try {
    const raw = fs.readFileSync(statePath(), 'utf8');
    prefs = { ...DEFAULT_PREFS, ...JSON.parse(raw) };
    if (!SIZES[prefs.size]) prefs.size = 'medium';
  } catch (_) {
    prefs = { ...DEFAULT_PREFS };
  }
}

function savePrefs() {
  try {
    fs.mkdirSync(path.dirname(statePath()), { recursive: true });
    fs.writeFileSync(statePath(), JSON.stringify(prefs, null, 2), 'utf8');
  } catch (_) {}
}

function companionDays() {
  return Math.max(1, Math.floor((Date.now() - (prefs.firstMetTimestamp || Date.now())) / 86400000) + 1);
}

function findPetDir() {
  const candidates = [
    path.join(process.resourcesPath || '', 'pets', 'dsh-dafeiyu'),
    path.join(__dirname, '..', 'assets', 'pets', 'dsh-dafeiyu'),
  ];
  return candidates.find(p => fs.existsSync(p)) || null;
}

function loadClips() {
  const dir = findPetDir();
  if (!dir) return { coverURL: '', clips: [] };
  const coverPath = path.join(dir, 'cover.webp');
  const cov = fs.existsSync(coverPath) ? pathToFileURL(coverPath).href : '';
  const loaded = [];
  const seen = new Set();

  // 1) Load plus manifest.json (167 VP9 WebM clips)
  const manifestPath = path.join(dir, 'manifest.json');
  if (fs.existsSync(manifestPath)) {
    try {
      const m = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
      for (const item of (m.actions || [])) {
        const fp = path.join(dir, item.file);
        if (!fs.existsSync(fp) || seen.has(item.id)) continue;
        seen.add(item.id);
        loaded.push({
          id: item.id,
          category: item.category || '其他',
          url: pathToFileURL(fp).href,
          duration: Math.max(4, (item.durationMs || 10000) / 1000),
        });
      }
    } catch (_) {}
  }

  // 2) Load optional core/*.webm clips from PC2005-cloud/dsh-pet
  const coreDir = path.join(dir, 'core');
  if (fs.existsSync(coreDir)) {
    for (const fname of fs.readdirSync(coreDir).sort()) {
      if (!fname.toLowerCase().endsWith('.webm')) continue;
      const id = fname.replace(/\.webm$/i, '');
      if (seen.has(id)) continue;
      seen.add(id);
      loaded.push({
        id,
        category: '核心原版',
        url: pathToFileURL(path.join(coreDir, fname)).href,
        duration: 10.0,
      });
    }
  }
  return { coverURL: cov, clips: loaded };
}

function displayForBounds(bounds) {
  const cx = bounds.x + bounds.width / 2;
  const cy = bounds.y + bounds.height / 2;
  const displays = screen.getAllDisplays();
  return displays.find(d =>
    cx >= d.bounds.x && cx <= d.bounds.x + d.bounds.width &&
    cy >= d.bounds.y && cy <= d.bounds.y + d.bounds.height
  ) || screen.getDisplayMatching(bounds) || screen.getPrimaryDisplay();
}

function clampToWorkArea() {
  if (!mainWin || edgePeek) return;
  const b = mainWin.getBounds();
  const wa = displayForBounds(b).workArea;
  const x = Math.round(Math.max(wa.x + 4, Math.min(wa.x + wa.width - b.width - 4, b.x)));
  const y = Math.round(Math.max(wa.y + 4, Math.min(wa.y + wa.height - b.height - 4, b.y)));
  if (x !== b.x || y !== b.y) {
    mainWin.setBounds({ x, y, width: b.width, height: b.height });
  }
}

function peekingX(edge, wa, width, hovered) {
  const shift = hovered ? width * 0.13 : 0;
  return edge === 'left'
    ? Math.round(wa.x - width * 0.45 + shift)
    : Math.round(wa.x + wa.width - width * 0.55 - shift);
}

function tryEdgePeek(now) {
  if (!prefs.edgePeekEnabled || !mainWin) return false;
  const b = mainWin.getBounds();
  const target = detectOuterScreenEdge(b, screen.getAllDisplays());
  if (!target) return false;
  edgePeek = target;
  isHoveringPeek = false;
  const x = peekingX(target.edge, target.workArea, b.width, false);
  const y = Math.round(Math.max(target.workArea.y + 8, Math.min(target.workArea.y + target.workArea.height - b.height - 8, b.y)));
  mainWin.setBounds({ x, y, width: b.width, height: b.height });
  brain.onEdgePeek(target.edge, now);
  rebuildTrayMenu();
  return true;
}

function popOutFromEdge(now) {
  if (!edgePeek || !mainWin) return;
  const target = edgePeek;
  edgePeek = null;
  isHoveringPeek = false;
  const b = mainWin.getBounds();
  const wa = target.workArea;
  const x = target.edge === 'left' ? Math.round(wa.x + 18) : Math.round(wa.x + wa.width - b.width - 18);
  const y = Math.round(Math.max(wa.y + 8, Math.min(wa.y + wa.height - b.height - 8, b.y)));
  mainWin.setBounds({ x, y, width: b.width, height: b.height });
  brain.onEdgePopOut(now);
  mainWin.webContents.send('fx-event', { hearts: 4, squash: true });
  saveOrigin();
  rebuildTrayMenu();
}

function saveOrigin() {
  if (!mainWin) return;
  const b = mainWin.getBounds();
  prefs.originX = b.x;
  prefs.originY = b.y;
  savePrefs();
}

function fetchWeather(announce) {
  if (!prefs.weatherReactionEnabled || weatherInFlight) return;
  weatherInFlight = true;
  lastWeatherTime = Date.now();
  const city = (prefs.weatherCity || '').trim();
  const url = city ? `https://wttr.in/${encodeURIComponent(city)}?format=j1` : 'https://wttr.in/?format=j1';
  const req = https.get(url, { headers: { 'User-Agent': 'curl/8.0' }, timeout: 8000 }, (res) => {
    let body = '';
    res.on('data', chunk => { body += chunk; });
    res.on('end', () => {
      weatherInFlight = false;
      try {
        const snap = parseWttrJSON(JSON.parse(body), city);
        if (!snap) return;
        const p = getBioPeriod();
        const isNight = p.id === 'nightRelax' || p.id === 'lateNight';
        brain.onWeatherUpdated(snap, isNight, announce, performance.now() / 1000);
        rebuildTrayMenu();
      } catch (_) {}
    });
  });
  req.on('error', () => { weatherInFlight = false; });
  req.on('timeout', () => { req.destroy(); weatherInFlight = false; });
}

function showTeaserToy(show) {
  if (show) {
    if (!teaserWin) {
      teaserWin = new BrowserWindow({
        width: 64, height: 54,
        transparent: true, frame: false, hasShadow: false,
        alwaysOnTop: true, skipTaskbar: true, focusable: false, resizable: false,
        backgroundColor: '#00000000',
        webPreferences: { contextIsolation: true, nodeIntegration: false },
      });
      teaserWin.setIgnoreMouseEvents(true);
      teaserWin.loadFile(path.join(__dirname, 'teaser.html'));
    }
    const pt = screen.getCursorScreenPoint();
    teaserWin.setBounds({ x: Math.round(pt.x + 6), y: Math.round(pt.y + 4), width: 64, height: 54 });
    teaserWin.showInactive();
  } else if (teaserWin && !teaserWin.isDestroyed()) {
    teaserWin.hide();
  }
}

function stopTeaserSilently(now) {
  if (!brain.teaserActive) return;
  brain.setTeaserActive(false, now);
  showTeaserToy(false);
}

function toggleTeaser() {
  if (!prefs.visible) toggleVisible();
  const now = performance.now() / 1000;
  const next = !brain.teaserActive;
  if (next && edgePeek) {
    edgePeek = null;
    isHoveringPeek = false;
    brain.dockedEdge = null;
    clampToWorkArea();
  }
  brain.setTeaserActive(next, now);
  showTeaserToy(next);
  if (!next) {
    clampToWorkArea();
    saveOrigin();
  }
  rebuildTrayMenu();
}

function toggleVisible() {
  prefs.visible = !prefs.visible;
  if (prefs.visible) {
    mainWin.showInactive();
  } else {
    stopTeaserSilently(performance.now() / 1000);
    mainWin.hide();
  }
  savePrefs();
  rebuildTrayMenu();
}

function buildMenuTemplate() {
  const nonWalk = clips.filter(c => c.id !== '走路');
  const byCat = new Map();
  for (const c of nonWalk) {
    if (!byCat.has(c.category)) byCat.set(c.category, []);
    byCat.get(c.category).push(c);
  }
  const catMenus = [
    {
      label: '🎲 随机表演一个动作',
      click: () => {
        if (!nonWalk.length) return;
        const c = nonWalk[Math.floor(Math.random() * nonWalk.length)];
        stopTeaserSilently(performance.now() / 1000);
        brain.triggerClip(c.id, performance.now() / 1000);
      },
    },
    { type: 'separator' },
  ];
  for (const [cat, list] of byCat.entries()) {
    catMenus.push({
      label: `${cat} (${list.length})`,
      submenu: list.map(c => ({
        label: c.id,
        type: 'checkbox',
        checked: brain.activeClipID === c.id,
        click: () => {
          stopTeaserSilently(performance.now() / 1000);
          brain.triggerClip(c.id, performance.now() / 1000);
        },
      })),
    });
  }

  const weatherSummary = (brain.currentWeather && brain.currentWeather.summaryLabel) || (prefs.weatherCity || '自动获取中…');

  return [
    {
      label: `大肥鱼 (Win Beta · ${clips.length}动作) · 第 ${companionDays()} 天 · 摸 ${prefs.totalPats} · 喂 ${prefs.totalFeeds}`,
      enabled: false,
    },
    {
      label: brain.teaserActive ? '🛑 退出逗鱼模式' : '🎣 逗鱼玩（鼠标变小鱼干）',
      type: 'checkbox',
      checked: brain.teaserActive,
      click: toggleTeaser,
    },
    {
      label: '🍰 投喂一份小零食（也可双击桌宠）',
      click: () => {
        const now = performance.now() / 1000;
        if (edgePeek) popOutFromEdge(now);
        stopTeaserSilently(now);
        const res = brain.onPat(now, 'head', true);
        prefs.totalFeeds += 1;
        savePrefs();
        mainWin.webContents.send('fx-event', { hearts: res.hearts, squash: true });
        rebuildTrayMenu();
      },
    },
    ...(edgePeek ? [{
      label: '👀 从屏幕边边叫出来',
      click: () => popOutFromEdge(performance.now() / 1000),
    }] : []),
    { type: 'separator' },
    { label: `动作库 (${nonWalk.length} 个动作)`, submenu: catMenus },
    {
      label: '智能陪伴',
      submenu: [
        { label: `当前作息：${getBioPeriod().label}`, enabled: false },
        { label: `当前天气：${weatherSummary}`, enabled: false },
        { type: 'separator' },
        {
          label: '生物钟作息',
          type: 'checkbox',
          checked: prefs.bioClockEnabled,
          click: () => { prefs.bioClockEnabled = !prefs.bioClockEnabled; brain.bioClockEnabled = prefs.bioClockEnabled; savePrefs(); rebuildTrayMenu(); },
        },
        {
          label: '整点 & 半点报时（:00 / :30）',
          type: 'checkbox',
          checked: prefs.chimeEnabled,
          click: () => { prefs.chimeEnabled = !prefs.chimeEnabled; savePrefs(); rebuildTrayMenu(); },
        },
        {
          label: '实时本地天气联动',
          type: 'checkbox',
          checked: prefs.weatherReactionEnabled,
          click: () => {
            prefs.weatherReactionEnabled = !prefs.weatherReactionEnabled;
            brain.weatherReactionEnabled = prefs.weatherReactionEnabled;
            savePrefs();
            if (prefs.weatherReactionEnabled) fetchWeather(true);
            rebuildTrayMenu();
          },
        },
        {
          label: '设置天气城市',
          submenu: PRESET_CITIES.map(c => ({
            label: c.label,
            type: 'radio',
            checked: (prefs.weatherCity || '') === c.value,
            click: () => {
              prefs.weatherCity = c.value;
              savePrefs();
              fetchWeather(true);
              rebuildTrayMenu();
            },
          })),
        },
        {
          label: '拖到屏幕边边自动靠边偷看',
          type: 'checkbox',
          checked: prefs.edgePeekEnabled,
          click: () => {
            prefs.edgePeekEnabled = !prefs.edgePeekEnabled;
            if (!prefs.edgePeekEnabled && edgePeek) popOutFromEdge(performance.now() / 1000);
            savePrefs();
            rebuildTrayMenu();
          },
        },
      ],
    },
    { type: 'separator' },
    {
      label: '行为模式',
      submenu: [
        { label: '自由散步（全向 2D）', type: 'radio', checked: prefs.mode === 'wander', click: () => { prefs.mode = 'wander'; brain.mode = 'wander'; savePrefs(); rebuildTrayMenu(); } },
        { label: '原地陪伴', type: 'radio', checked: prefs.mode === 'stay', click: () => { prefs.mode = 'stay'; brain.mode = 'stay'; brain.vx = 0; brain.vy = 0; savePrefs(); rebuildTrayMenu(); } },
      ],
    },
    {
      label: '宠物大小',
      submenu: Object.entries(SIZES).map(([key, sz]) => ({
        label: sz.label,
        type: 'radio',
        checked: prefs.size === key,
        click: () => {
          prefs.size = key;
          const b = mainWin.getBounds();
          const nx = edgePeek
            ? peekingX(edgePeek.edge, edgePeek.workArea, sz.width, isHoveringPeek)
            : Math.round(b.x + (b.width - sz.width) / 2);
          const ny = Math.round(b.y + (b.height - sz.height));
          mainWin.setBounds({ x: nx, y: ny, width: sz.width, height: sz.height });
          clampToWorkArea();
          saveOrigin();
          rebuildTrayMenu();
        },
      })),
    },
    {
      label: '显示台词气泡',
      type: 'checkbox',
      checked: prefs.bubblesEnabled,
      click: () => { prefs.bubblesEnabled = !prefs.bubblesEnabled; if (!prefs.bubblesEnabled) mainWin.webContents.send('show-bubble', { text: '' }); savePrefs(); rebuildTrayMenu(); },
    },
    {
      label: '窗口置顶',
      type: 'checkbox',
      checked: prefs.alwaysOnTop,
      click: () => { prefs.alwaysOnTop = !prefs.alwaysOnTop; mainWin.setAlwaysOnTop(prefs.alwaysOnTop, 'screen-saver'); savePrefs(); rebuildTrayMenu(); },
    },
    {
      label: prefs.visible ? '暂时隐藏桌宠' : '显示桌宠',
      click: toggleVisible,
    },
    { type: 'separator' },
    { label: '退出 PawPet', click: () => app.quit() },
  ];
}

function rebuildTrayMenu() {
  if (tray) tray.setContextMenu(Menu.buildFromTemplate(buildMenuTemplate()));
}

function createWindow() {
  const sz = SIZES[prefs.size] || SIZES.medium;
  const primary = screen.getPrimaryDisplay().workArea;
  let x = prefs.originX !== null ? Math.round(prefs.originX) : Math.round(primary.x + primary.width - sz.width - 50);
  let y = prefs.originY !== null ? Math.round(prefs.originY) : Math.round(primary.y + primary.height - sz.height - 12);

  mainWin = new BrowserWindow({
    x, y, width: sz.width, height: sz.height,
    transparent: true, frame: false, hasShadow: false,
    alwaysOnTop: prefs.alwaysOnTop, skipTaskbar: true, resizable: false,
    backgroundColor: '#00000000',
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });
  mainWin.setAlwaysOnTop(prefs.alwaysOnTop, 'screen-saver');
  mainWin.setIgnoreMouseEvents(true, { forward: true });
  mainWin.loadFile(path.join(__dirname, 'index.html'));
  clampToWorkArea();
}

function stepLoop() {
  if (!mainWin || mainWin.isDestroyed() || !prefs.visible) return;
  const now = performance.now() / 1000;
  const dt = Math.min(0.05, Math.max(0.001, now - lastTick));
  lastTick = now;

  // Slow 2s sensor poll: chime + weather refresh + power idle
  if (now - lastSensorPoll >= 2.0) {
    lastSensorPoll = now;
    if (prefs.chimeEnabled) {
      const ch = chimeMonitor.poll(new Date());
      if (ch) brain.onChime(ch, now);
    }
    if (prefs.weatherReactionEnabled && Date.now() - lastWeatherTime >= 1800000) {
      fetchWeather(false);
    }
  }

  // Teaser 2D cross-monitor chase
  if (brain.teaserActive) {
    const pt = screen.getCursorScreenPoint();
    if (teaserWin && !teaserWin.isDestroyed()) {
      teaserWin.setBounds({ x: Math.round(pt.x + 6), y: Math.round(pt.y + 4), width: 64, height: 54 });
    }
    if (!brain.isDragging) {
      const b = mainWin.getBounds();
      const targetX = pt.x + 38;
      const targetY = pt.y + 34;
      const dx = targetX - (b.x + b.width / 2);
      const dy = targetY - (b.y + 52 + (b.height - 52) / 2);
      if (brain.stepTeaser(dx, dy, now)) {
        showTeaserToy(false);
        prefs.totalFeeds += 1;
        mainWin.webContents.send('fx-event', { hearts: 5, squash: true });
        clampToWorkArea();
        saveOrigin();
        rebuildTrayMenu();
      }
    }
  }

  const idleSec = powerMonitor.getSystemIdleTime ? powerMonitor.getSystemIdleTime() : 0;
  const state = brain.tick(now, getBioPeriod(), idleSec);

  const clip = state.clipID ? brain.byID.get(state.clipID) : null;
  const isMoving = state.vx !== 0 || state.vy !== 0;
  let loopStart = 0, loopEnd = null;
  let flippedX = false;
  if (clip) {
    if (clip.id === '走路') {
      loopStart = 2.6; loopEnd = 7.6;
      flippedX = !state.facingLeft;
    } else if (clip.id === '开合跳' && isMoving) {
      loopStart = 1.4; loopEnd = 12.2;
    } else if (clip.id === '滑雪') {
      if (isMoving) { loopStart = 2.5; loopEnd = 12.2; }
      flippedX = !state.facingLeft;
    }
  }

  const isAirborne = Math.abs(state.vy) > 25;
  const renderKey = `${clip ? clip.id : ''}|${loopStart}|${loopEnd}|${flippedX}|${edgePeek ? edgePeek.edge : ''}|${state.isDizzy}|${state.isSleeping}|${isAirborne}`;
  if (renderKey !== lastSentRenderKey) {
    lastSentRenderKey = renderKey;
    mainWin.webContents.send('render-state', {
      coverURL,
      videoURL: clip ? clip.url : null,
      loopStart,
      loopEnd,
      flippedX,
      peekEdge: edgePeek ? edgePeek.edge : null,
      isDizzy: state.isDizzy,
      isSleeping: state.isSleeping,
      isAirborne,
    });
  }

  if (state.bubble && prefs.bubblesEnabled) {
    const dur = state.bubble.startsWith('🔔') ? 5.2 : 3.6;
    mainWin.webContents.send('show-bubble', { text: state.bubble, duration: dur });
  }

  // Move window only when video is actually playing (zero standing-still slide!)
  if (isMoving && (!clip || videoReady) && !brain.isDragging) {
    const b = mainWin.getBounds();
    let nx = b.x + state.vx * dt;
    let ny = b.y + state.vy * dt;

    if (brain.teaserActive) {
      const cx = nx + b.width / 2, cy = ny + b.height / 2;
      const all = screen.getAllDisplays();
      const insideAny = all.some(d =>
        cx >= d.bounds.x && cx <= d.bounds.x + d.bounds.width &&
        cy >= d.bounds.y && cy <= d.bounds.y + d.bounds.height
      );
      if (!insideAny) {
        const wa = displayForBounds(b).bounds;
        nx = Math.max(wa.x - b.width * 0.25, Math.min(wa.x + wa.width - b.width * 0.75, nx));
        ny = Math.max(wa.y - b.height * 0.15, Math.min(wa.y + wa.height - b.height * 0.85, ny));
      }
    } else {
      const wa = displayForBounds(b).workArea;
      if (nx <= wa.x + 4) { nx = wa.x + 4; brain.hitWall(true, now); }
      else if (nx + b.width >= wa.x + wa.width - 4) { nx = wa.x + wa.width - b.width - 4; brain.hitWall(false, now); }
      if (ny <= wa.y + 4) { ny = wa.y + 4; brain.hitVerticalWall(true, now); }
      else if (ny + b.height >= wa.y + wa.height - 4) { ny = wa.y + wa.height - b.height - 4; brain.hitVerticalWall(false, now); }
    }
    mainWin.setBounds({ x: Math.round(nx), y: Math.round(ny), width: b.width, height: b.height });
  }
}

// IPC bindings
ipcMain.on('set-ignore-mouse', (_ev, ignore) => {
  if (mainWin && !mainWin.isDestroyed()) {
    mainWin.setIgnoreMouseEvents(!!ignore, { forward: true });
  }
});

ipcMain.on('video-ready', (_ev, ready) => {
  videoReady = !!ready;
});

ipcMain.on('pet-pat', (_ev, { zone, isDouble }) => {
  const now = performance.now() / 1000;
  if (edgePeek && !isDouble) {
    popOutFromEdge(now);
    return;
  }
  if (edgePeek) popOutFromEdge(now);
  if (isDouble) stopTeaserSilently(now);
  const res = brain.onPat(now, zone, isDouble);
  if (res.isFeed) prefs.totalFeeds += 1;
  else prefs.totalPats += 1;
  savePrefs();
  mainWin.webContents.send('fx-event', { hearts: res.hearts, squash: res.isFeed });
  rebuildTrayMenu();
});

ipcMain.on('pet-hover', (_ev, hovering) => {
  if (!edgePeek || brain.isDragging || !mainWin) return;
  if (isHoveringPeek === hovering) return;
  isHoveringPeek = hovering;
  const b = mainWin.getBounds();
  const x = peekingX(edgePeek.edge, edgePeek.workArea, b.width, hovering);
  mainWin.setBounds({ x, y: b.y, width: b.width, height: b.height });
});

ipcMain.on('pet-drag-start', () => {
  const now = performance.now() / 1000;
  if (edgePeek) {
    edgePeek = null;
    isHoveringPeek = false;
    rebuildTrayMenu();
  }
  spin.reset();
  dragRelX = 0; dragRelY = 0;
  mainWin.webContents.send('show-bubble', { text: '' });
  brain.onDragStart(now);
});

ipcMain.on('pet-drag-move', (_ev, { dx, dy }) => {
  if (!mainWin) return;
  const now = performance.now() / 1000;
  const b = mainWin.getBounds();
  mainWin.setBounds({ x: Math.round(b.x + dx), y: Math.round(b.y + dy), width: b.width, height: b.height });
  dragRelX += dx; dragRelY += dy;
  brain.onDragVelocity(dx, now);
  if (spin.push(dragRelX, dragRelY, now)) {
    brain.onDizzy(now);
  }
});

ipcMain.on('pet-drag-end', () => {
  const now = performance.now() / 1000;
  spin.reset();
  brain.onDragEnd(now);
  if (!tryEdgePeek(now)) {
    clampToWorkArea();
  }
  saveOrigin();
  rebuildTrayMenu();
});

ipcMain.on('pet-file-drop', (_ev, { name, sizeBytes }) => {
  const now = performance.now() / 1000;
  stopTeaserSilently(now);
  brain.onFileDropped(name, sizeBytes, now);
  mainWin.webContents.send('fx-event', { hearts: 4, squash: true });
});

ipcMain.on('pet-context-menu', () => {
  Menu.buildFromTemplate(buildMenuTemplate()).popup({ window: mainWin });
});

// Single-instance lock
if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.whenReady().then(() => {
    loadPrefs();
    const loaded = loadClips();
    coverURL = loaded.coverURL;
    clips = loaded.clips;

    const now = performance.now() / 1000;
    brain = new PetBrain(clips, now);
    brain.mode = prefs.mode;
    brain.bioClockEnabled = prefs.bioClockEnabled;
    brain.weatherReactionEnabled = prefs.weatherReactionEnabled;
    brain.onLaunch(now);

    createWindow();

    const trayIconPath = path.join(__dirname, '..', 'assets', 'tray.png');
    tray = new Tray(nativeImage.createFromPath(trayIconPath));
    tray.setToolTip('PawPet (Windows Beta)');
    rebuildTrayMenu();
    tray.on('double-click', toggleVisible);

    powerMonitor.on('on-ac', () => {
      if (prefs.bioClockEnabled) {
        brain.triggerClip('放礼花筒', performance.now() / 1000, '插上电源啦！能量满格复活~');
      }
    });

    if (prefs.weatherReactionEnabled) {
      setTimeout(() => fetchWeather(false), 2500);
    }

    setInterval(stepLoop, 16);
  });

  app.on('before-quit', () => {
    saveOrigin();
  });

  app.on('window-all-closed', () => {
    app.quit();
  });
}
