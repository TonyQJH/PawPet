'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const https = require('https');
const { app, BrowserWindow, Tray, Menu, ipcMain, screen, powerMonitor, nativeImage, dialog, shell } = require('electron');
const {
  SpinDetector,
  getBioPeriod,
  ChimeMonitor,
  parseWttrJSON,
  detectOuterScreenEdge,
  PetBrain,
} = require('./brain');
const {
  MusicMonitor,
  SystemStatusMonitor,
  WindowDockMonitor,
  WindowsSensorBridge,
} = require('./win_sensors');
const { discoverPets, importPetItem } = require('./catalog');

const SIZES = {
  small:  { label: '小 (130px)', width: 196, height: 182 },
  medium: { label: '中 (170px)', width: 256, height: 222 },
  large:  { label: '大 (215px)', width: 322, height: 267 },
  xlarge: { label: '超大 (260px)', width: 388, height: 312 },
};

const PRESET_CITIES = [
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
  selectedPetID: 'dsh-dafeiyu',
  size: 'medium',
  mode: 'wander',
  bubblesEnabled: true,
  alwaysOnTop: true,
  visible: true,
  bioClockEnabled: true,
  musicReactionEnabled: true,
  sedentaryReminderEnabled: true,
  windowDockingEnabled: true,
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
let catalog = [];
let activePet = null;
let mainWin = null;
let teaserWin = null;
let cityWin = null;
let tray = null;
let brain = null;
let videoReady = false;
let rendererReady = false;
let cursorInWindow = false;
let lastCursorPoll = 0;
let activeMenu = null;
let dragGeneration = 0;

const spin = new SpinDetector();
const chimeMonitor = new ChimeMonitor();
const musicMonitor = new MusicMonitor();
const statusMonitor = new SystemStatusMonitor();
const winSensors = new WindowsSensorBridge();

let dockedWindow = null;
let dockPollInFlight = false;
let lastDockPoll = 0;
let edgePeek = null;
let isHoveringPeek = false;
let dragRelX = 0, dragRelY = 0;
let lastTick = performance.now() / 1000;
let lastSensorPoll = 0;
let sensorPollInFlight = false;
let lastWeatherTime = 0;
let weatherInFlight = false;
let lastSentRenderKey = '';

function statePath() { return path.join(app.getPath('userData'), 'state.json'); }
function customPetsDir() { return path.join(app.getPath('userData'), 'pets'); }
function codexPetsDir() { return path.join(os.homedir(), '.codex', 'pets'); }
function bundledPetsDirs() {
  return [
    path.join(process.resourcesPath || '', 'pets'),
    path.join(__dirname, '..', 'assets', 'pets'),
  ];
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

function reloadCatalog() {
  catalog = discoverPets([customPetsDir(), codexPetsDir(), ...bundledPetsDirs()]);
}

function selectPet(id, announce) {
  const entry = catalog.find(p => p.id === id) || catalog[0];
  if (!entry) return;
  resetPointer();
  const now = performance.now() / 1000;
  stopTeaserSilently(now);
  activePet = entry;
  prefs.selectedPetID = entry.id;
  savePrefs();
  brain.setPet(entry.clips || [], entry.hasRealWalk, now, entry.id);
  lastSentRenderKey = '';
  if (announce) brain.onLaunch(entry.displayName, now);
  rebuildTrayMenu();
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
  if (!mainWin || mainWin.isDestroyed() || edgePeek) return;
  const b = mainWin.getBounds();
  const wa = displayForBounds(b).workArea;
  const x = Math.round(Math.max(wa.x + 4, Math.min(wa.x + wa.width - b.width - 4, b.x)));
  const y = Math.round(Math.max(wa.y + 4, Math.min(wa.y + wa.height - b.height - 4, b.y)));
  if (x !== b.x || y !== b.y) {
    mainWin.setBounds({ x, y, width: b.width, height: b.height });
  }
}

function toDipWindows(rawList) {
  if (!Array.isArray(rawList)) return [];
  return rawList.map((w) => {
    try {
      const dip = screen.screenToDipRect(null, { x: w.x, y: w.y, width: w.width, height: w.height });
      return { hwnd: w.hwnd, owner: w.owner, x: dip.x, y: dip.y, width: dip.width, height: dip.height };
    } catch (_) {
      return w;
    }
  });
}

async function listVisibleWindowsDip() {
  const raw = await winSensors.listWindows(process.pid);
  return toDipWindows(raw);
}

function dockOnto(win, keepCurrentX, now) {
  if (!mainWin) return;
  const b = mainWin.getBounds();
  const perchY = WindowDockMonitor.perchOriginY(win, b.height);
  const minX = win.x + 6;
  const maxX = Math.max(minX, win.x + win.width - b.width - 6);
  const desiredX = keepCurrentX ? b.x : (win.x + (win.width - b.width) / 2);
  const clampedX = Math.round(Math.max(minX, Math.min(maxX, desiredX)));

  mainWin.setBounds({ x: clampedX, y: Math.round(perchY), width: b.width, height: b.height });
  dockedWindow = win;
  lastDockPoll = now;
  brain.onDocked(win.owner, now);
  mainWin.webContents.send('fx-event', { squash: true });
  saveOrigin();
  rebuildTrayMenu();
}

async function trySnapToWindowTopBar(now, generation) {
  if (!prefs.windowDockingEnabled || !mainWin) return false;
  const wins = await listVisibleWindowsDip();
  if (!wins.length || generation !== dragGeneration || !prefs.windowDockingEnabled) return false;
  const workAreas = screen.getAllDisplays().map(d => d.workArea);
  const cand = WindowDockMonitor.findSnapCandidate(mainWin.getBounds(), wins, workAreas);
  if (!cand) return false;
  dockOnto(cand, true, now);
  return true;
}

async function dockToFrontWindow() {
  if (!prefs.visible) toggleVisible();
  const now = performance.now() / 1000;
  if (edgePeek) { edgePeek = null; isHoveringPeek = false; brain.dockedEdge = null; }
  const wins = await listVisibleWindowsDip();
  const workAreas = screen.getAllDisplays().map(d => d.workArea);
  const b = mainWin.getBounds();
  const target = WindowDockMonitor.findFrontmostDockable({ width: b.width, height: b.height }, wins, workAreas);
  if (target) {
    dockOnto(target, false, now);
  } else if (prefs.bubblesEnabled) {
    mainWin.webContents.send('show-bubble', { text: '当前窗口顶到屏幕最上方啦，稍微往下拖一点窗口就能趴上去哦~', duration: 3.8 });
  }
}

function undockFromWindow() {
  if (!dockedWindow || !mainWin) return;
  dockedWindow = null;
  const now = performance.now() / 1000;
  const b = mainWin.getBounds();
  const wa = displayForBounds(b).workArea;
  const x = Math.round(Math.max(wa.x + 12, Math.min(wa.x + wa.width - b.width - 12, b.x)));
  const y = Math.round(wa.y + wa.height - b.height - 12);
  mainWin.setBounds({ x, y, width: b.width, height: b.height });
  brain.onUndocked(true, now);
  mainWin.webContents.send('fx-event', { squash: true });
  saveOrigin();
  rebuildTrayMenu();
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
  const city = (prefs.weatherCity || '').trim();
  if (!city) return;
  weatherInFlight = true;
  lastWeatherTime = Date.now();
  const url = `https://wttr.in/${encodeURIComponent(city)}?format=j1`;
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

function openCustomCityPrompt() {
  if (cityWin && !cityWin.isDestroyed()) { cityWin.focus(); return; }
  cityWin = new BrowserWindow({
    width: 360, height: 175, resizable: false, minimizable: false, maximizable: false,
    title: '设置天气城市', alwaysOnTop: true, autoHideMenuBar: true,
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false },
  });
  cityWin.loadFile(path.join(__dirname, 'city-prompt.html'));
  cityWin.webContents.once('did-finish-load', () => {
    cityWin.webContents.send('init-city', prefs.weatherCity || '');
  });
  cityWin.on('closed', () => { cityWin = null; });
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
  if (next) {
    if (edgePeek) { edgePeek = null; isHoveringPeek = false; brain.dockedEdge = null; clampToWorkArea(); }
    dockedWindow = null;
    brain.isDocked = false;
  }
  brain.setTeaserActive(next, now);
  showTeaserToy(next);
  if (!next) { clampToWorkArea(); saveOrigin(); }
  rebuildTrayMenu();
}

function toggleVisible() {
  prefs.visible = !prefs.visible;
  if (prefs.visible) mainWin.showInactive();
  else { stopTeaserSilently(performance.now() / 1000); mainWin.hide(); }
  savePrefs();
  rebuildTrayMenu();
}

async function importNewPet() {
  const res = await dialog.showOpenDialog({
    title: '选择宠物文件夹（含 manifest.json / pet.json）或 .pawskin 文件',
    properties: ['openFile', 'openDirectory'],
    filters: [{ name: 'PawSkin', extensions: ['pawskin'] }, { name: 'All Files', extensions: ['*'] }],
  });
  if (res.canceled || !res.filePaths.length) return;
  try {
    const entry = importPetItem(res.filePaths[0], customPetsDir());
    reloadCatalog();
    selectPet(entry.id, true);
    if (!prefs.visible) toggleVisible();
  } catch (err) {
    dialog.showErrorBox('导入失败', err.message || String(err));
  }
}

function buildMenuTemplate() {
  const clips = (activePet && activePet.clips) || [];
  const nonWalk = clips.filter(c => c.id !== '走路');

  // Series-grouped character switcher (1:1 with macOS!)
  const groups = new Map();
  for (const entry of catalog) {
    if (!groups.has(entry.seriesGroup)) groups.set(entry.seriesGroup, []);
    groups.get(entry.seriesGroup).push(entry);
  }
  const switchMenu = Array.from(groups.entries()).map(([group, list]) => ({
    label: `${group} (${list.length})`,
    submenu: list.map(entry => ({
      label: entry.displayName,
      type: 'radio',
      checked: entry.id === prefs.selectedPetID,
      click: () => { if (!prefs.visible) toggleVisible(); selectPet(entry.id, true); },
    })),
  }));

  // Action library (1:1 categorized + dizzy!)
  let actionSub = [];
  if (nonWalk.length > 0) {
    actionSub.push({
      label: '🎲 随机表演一个动作',
      click: () => {
        const c = nonWalk[Math.floor(Math.random() * nonWalk.length)];
        stopTeaserSilently(performance.now() / 1000);
        brain.triggerClip(c.id, performance.now() / 1000);
      },
    });
    actionSub.push({ type: 'separator' });

    const byCat = new Map();
    for (const c of nonWalk) {
      if (!byCat.has(c.category)) byCat.set(c.category, []);
      byCat.get(c.category).push(c);
    }
    // Put 核心原版 first!
    const cats = Array.from(byCat.keys()).sort((a, b) => (a === '核心原版' ? -1 : b === '核心原版' ? 1 : 0));
    for (const cat of cats) {
      const list = byCat.get(cat);
      const sub = list.map(c => ({
        label: c.id,
        type: 'checkbox',
        checked: brain.activeClipID === c.id,
        click: () => { stopTeaserSilently(performance.now() / 1000); brain.triggerClip(c.id, performance.now() / 1000); },
      }));
      if (cat === '核心原版') {
        sub.push({ type: 'separator' });
        sub.push({ label: '试试转晕星星', click: () => brain.onDizzy(performance.now() / 1000) });
      }
      actionSub.push({ label: `${cat} (${list.length})`, submenu: sub });
    }
  } else if (activePet && /phrolova-violin/i.test(activePet.id)) {
    actionSub = [
      { label: '🎻 拉小提琴演奏', click: () => brain.triggerSpriteAction('review', performance.now() / 1000, '🎻 弦声响起…听一曲找找灵感吧~') },
      { label: '👋 优雅挥手', click: () => brain.triggerSpriteAction('wave', performance.now() / 1000, '你好，我会安静陪在你桌边。') },
      { label: '✨ 轻盈跃动', click: () => brain.triggerSpriteAction('jump', performance.now() / 1000, '偶尔也要放松一下哦~') },
      { label: '🌺 彼岸花指挥', click: () => brain.triggerSpriteAction('work', performance.now() / 1000, '指挥彼岸花与代码一起奏响节拍~') },
      { label: '💧 落泪委屈', click: () => brain.triggerSpriteAction('fail', performance.now() / 1000, '别碰绷带那边…会有点疼的。') },
      { label: '🥀 静默守候', click: () => brain.triggerSpriteAction('wait', performance.now() / 1000, '乐章暂歇，静静等你…') },
      { type: 'separator' },
      { label: '💫 试试转晕星星', click: () => brain.onDizzy(performance.now() / 1000) },
    ];
  } else if (activePet && /phrolova|nuonuo/i.test(activePet.id)) {
    actionSub = [
      { label: '💻 抱电脑敲代码', click: () => brain.triggerSpriteAction('work', performance.now() / 1000, '糯糯抱好小电脑，陪你一起敲代码~') },
      { label: '👋 开心打招呼', click: () => brain.triggerSpriteAction('wave', performance.now() / 1000, '嗨呀~ 今天也一起加油吧！') },
      { label: '😳 害羞脸红', click: () => brain.triggerSpriteAction('jump', performance.now() / 1000, '呜哇…突然靠近会害羞的啦…') },
      { label: '😭 捂嘴哭哭', click: () => brain.triggerSpriteAction('fail', performance.now() / 1000, '呜呜…糯糯受委屈啦…') },
      { label: '🔍 认真检查思考', click: () => brain.triggerSpriteAction('review', performance.now() / 1000, '嗯…糯糯帮你仔细检查一下~') },
      { label: '🎀 安静等待', click: () => brain.triggerSpriteAction('wait', performance.now() / 1000, '糯糯乖乖等你回来哦…') },
      { type: 'separator' },
      { label: '💫 试试转晕星星', click: () => brain.onDizzy(performance.now() / 1000) },
    ];
  } else {
    actionSub = [
      { label: '👋 元气挥手', click: () => brain.triggerSpriteAction('wave', performance.now() / 1000, '嘿嘿，你好呀~') },
      { label: '✨ 开心蹦跳', click: () => brain.triggerSpriteAction('jump', performance.now() / 1000, '好耶！蹦高高！') },
      { label: '😭 委屈 / 惊吓', click: () => brain.triggerSpriteAction('fail', performance.now() / 1000, '呜哇…吓一跳…') },
      { label: '💭 认真思考', click: () => brain.triggerSpriteAction('review', performance.now() / 1000, '嗯…让我想想看~') },
      { label: '💻 努力干活', click: () => brain.triggerSpriteAction('work', performance.now() / 1000, '一起加油干活！') },
      { label: '💤 乖乖等待', click: () => brain.triggerSpriteAction('wait', performance.now() / 1000, '乖乖等你哦…') },
      { type: 'separator' },
      { label: '💫 试试转晕星星', click: () => brain.onDizzy(performance.now() / 1000) },
    ];
  }

  const weatherSummary = (brain.currentWeather && brain.currentWeather.summaryLabel) || (prefs.weatherCity || '请先设置城市');
  const petTitle = (activePet && activePet.displayName) || '未加载宠物';
  const hasFeed = Boolean(activePet && activePet.hasSnackFeeding);
  const statText = hasFeed ? `摸 ${prefs.totalPats} · 喂 ${prefs.totalFeeds}` : `摸摸 ${prefs.totalPats} 次`;

  return [
    { label: `${petTitle} · 第 ${companionDays()} 天 · ${statText}`, enabled: false },
    { label: brain.teaserActive ? '🛑 退出逗鱼模式' : '🎣 逗宠物玩（追鼠标小鱼干）', type: 'checkbox', checked: brain.teaserActive, click: toggleTeaser },
    ...(hasFeed ? [{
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
    }] : []),
    dockedWindow
      ? { label: `⬇️ 从「${dockedWindow.owner}」顶栏下来`, click: undockFromWindow }
      : edgePeek
        ? { label: '👀 从屏幕边边叫出来', click: () => popOutFromEdge(performance.now() / 1000) }
        : { label: '📌 爬到当前窗口顶栏上', click: () => { dockToFrontWindow(); } },
    { type: 'separator' },
    { label: `切换宠物 (${catalog.length})`, submenu: switchMenu.length ? switchMenu : [{ label: '暂无宠物', enabled: false }] },
    { label: nonWalk.length ? `动作库 (${nonWalk.length + 1} 个动作)` : '互动一下', submenu: actionSub },
    {
      label: '智能陪伴',
      submenu: [
        { label: `当前作息：${getBioPeriod().label}`, enabled: false },
        { label: `当前天气：${weatherSummary}`, enabled: false },
        { type: 'separator' },
        {
          label: '生物钟作息 & 电脑状态彩蛋',
          type: 'checkbox', checked: prefs.bioClockEnabled,
          click: () => { prefs.bioClockEnabled = !prefs.bioClockEnabled; brain.bioClockEnabled = prefs.bioClockEnabled; savePrefs(); rebuildTrayMenu(); },
        },
        {
          label: '久坐 45 分钟伸懒腰提醒',
          type: 'checkbox', checked: prefs.sedentaryReminderEnabled,
          click: () => { prefs.sedentaryReminderEnabled = !prefs.sedentaryReminderEnabled; brain.sedentaryReminderEnabled = prefs.sedentaryReminderEnabled; savePrefs(); rebuildTrayMenu(); },
        },
        {
          label: '整点 & 半点报时（:00 / :30）',
          type: 'checkbox', checked: prefs.chimeEnabled,
          click: () => { prefs.chimeEnabled = !prefs.chimeEnabled; savePrefs(); rebuildTrayMenu(); },
        },
        {
          label: '听歌自动蹦迪 / 演奏',
          type: 'checkbox', checked: prefs.musicReactionEnabled,
          click: () => {
            prefs.musicReactionEnabled = !prefs.musicReactionEnabled;
            brain.musicReactionEnabled = prefs.musicReactionEnabled;
            if (!prefs.musicReactionEnabled && brain.musicActive) {
              brain.onMusicStateChanged(false, null, performance.now() / 1000);
            }
            savePrefs(); rebuildTrayMenu();
          },
        },
        {
          label: '实时本地天气联动',
          type: 'checkbox', checked: prefs.weatherReactionEnabled,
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
          submenu: [
            { label: '✏️ 自定义输入城市…', click: openCustomCityPrompt },
            { type: 'separator' },
            ...PRESET_CITIES.map(c => ({
              label: c.label, type: 'radio', checked: (prefs.weatherCity || '') === c.value,
              click: () => { prefs.weatherCity = c.value; savePrefs(); fetchWeather(true); rebuildTrayMenu(); },
            })),
          ],
        },
        {
          label: '允许拖拽吸附到窗口顶栏',
          type: 'checkbox', checked: prefs.windowDockingEnabled,
          click: () => {
            prefs.windowDockingEnabled = !prefs.windowDockingEnabled;
            if (!prefs.windowDockingEnabled) { dockedWindow = null; brain.isDocked = false; }
            savePrefs(); rebuildTrayMenu();
          },
        },
        {
          label: '拖到屏幕边边自动靠边偷看',
          type: 'checkbox', checked: prefs.edgePeekEnabled,
          click: () => {
            prefs.edgePeekEnabled = !prefs.edgePeekEnabled;
            if (!prefs.edgePeekEnabled && edgePeek) popOutFromEdge(performance.now() / 1000);
            savePrefs(); rebuildTrayMenu();
          },
        },
      ],
    },
    { type: 'separator' },
    {
      label: '行为模式',
      submenu: [
        { label: '自由散步', type: 'radio', checked: prefs.mode === 'wander', click: () => { prefs.mode = 'wander'; brain.mode = 'wander'; savePrefs(); rebuildTrayMenu(); } },
        { label: '原地陪伴', type: 'radio', checked: prefs.mode === 'stay', click: () => { prefs.mode = 'stay'; brain.mode = 'stay'; brain.vx = 0; brain.vy = 0; savePrefs(); rebuildTrayMenu(); } },
      ],
    },
    {
      label: '宠物大小',
      submenu: Object.entries(SIZES).map(([key, sz]) => ({
        label: sz.label, type: 'radio', checked: prefs.size === key,
        click: () => {
          prefs.size = key;
          const b = mainWin.getBounds();
          let nx = Math.round(b.x + (b.width - sz.width) / 2);
          let ny = Math.round(b.y + (b.height - sz.height));
          if (edgePeek) {
            nx = peekingX(edgePeek.edge, edgePeek.workArea, sz.width, isHoveringPeek);
          } else if (dockedWindow) {
            const workAreas = screen.getAllDisplays().map(d => d.workArea);
            if (WindowDockMonitor.hasHeadroom(dockedWindow, sz.height, workAreas)) {
              ny = WindowDockMonitor.perchOriginY(dockedWindow, sz.height);
              nx = Math.round(Math.max(dockedWindow.x + 6, Math.min(dockedWindow.x + dockedWindow.width - sz.width - 6, nx)));
            } else {
              dockedWindow = null; brain.isDocked = false;
            }
          }
          mainWin.setBounds({ x: nx, y: ny, width: sz.width, height: sz.height });
          clampToWorkArea(); saveOrigin(); rebuildTrayMenu();
        },
      })),
    },
    {
      label: '显示台词气泡', type: 'checkbox', checked: prefs.bubblesEnabled,
      click: () => { prefs.bubblesEnabled = !prefs.bubblesEnabled; if (!prefs.bubblesEnabled) mainWin.webContents.send('show-bubble', { text: '' }); savePrefs(); rebuildTrayMenu(); },
    },
    {
      label: '窗口置顶', type: 'checkbox', checked: prefs.alwaysOnTop,
      click: () => { prefs.alwaysOnTop = !prefs.alwaysOnTop; mainWin.setAlwaysOnTop(prefs.alwaysOnTop, 'screen-saver'); savePrefs(); rebuildTrayMenu(); },
    },
    { label: prefs.visible ? '暂时隐藏桌宠' : '显示桌宠', click: toggleVisible },
    { type: 'separator' },
    { label: '导入新宠物 / .pawskin…', click: () => { importNewPet(); } },
    {
      label: '重新扫描宠物目录',
      click: () => {
        reloadCatalog(); rebuildTrayMenu();
        if (prefs.bubblesEnabled && prefs.visible) {
          mainWin.webContents.send('show-bubble', { text: `已刷新，共找到 ${catalog.length} 位桌宠~`, duration: 3.6 });
        }
      },
    },
    { label: '打开宠物文件夹', click: () => { fs.mkdirSync(customPetsDir(), { recursive: true }); shell.openPath(customPetsDir()); } },
    { type: 'separator' },
    { label: '退出 PawPet', click: () => app.quit() },
  ];
}

function rebuildTrayMenu() {
  if (tray) tray.setContextMenu(Menu.buildFromTemplate(buildMenuTemplate()));
}

// Electron forwards mouse *movement* through a click-through window, but the
// cursor need not move when the pet walks, docks or reappears underneath it.
// Both native coordinates are in DIPs, including on negative-origin displays.
function syncCursor(force = false) {
  if (!rendererReady || !prefs.visible || brain.isDragging || activeMenu || mainWin.isDestroyed()) return;
  const bounds = mainWin.getContentBounds();
  const pt = screen.getCursorScreenPoint();
  const x = (pt.x - bounds.x) / bounds.width;
  const y = (pt.y - bounds.y) / bounds.height;
  const inside = x >= 0 && x < 1 && y >= 0 && y < 1;
  if (inside || cursorInWindow || force) mainWin.webContents.send('pet-cursor', inside ? { x, y } : null);
  cursorInWindow = inside;
}

function resetPointer() {
  ++dragGeneration;
  if (brain.isDragging) {
    spin.reset();
    brain.onDragEnd(performance.now() / 1000);
    clampToWorkArea();
  }
  if (rendererReady && !mainWin.isDestroyed()) mainWin.webContents.send('reset-pointer');
  cursorInWindow = false;
}

function createWindow() {
  const sz = SIZES[prefs.size] || SIZES.medium;
  const primary = screen.getPrimaryDisplay().workArea;
  const x = prefs.originX !== null ? Math.round(prefs.originX) : Math.round(primary.x + primary.width - sz.width - 50);
  const y = prefs.originY !== null ? Math.round(prefs.originY) : Math.round(primary.y + primary.height - sz.height - 12);

  mainWin = new BrowserWindow({
    x, y, width: sz.width, height: sz.height,
    transparent: true, frame: false, hasShadow: false,
    alwaysOnTop: prefs.alwaysOnTop, skipTaskbar: true, resizable: false,
    backgroundColor: '#00000000',
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false },
  });
  mainWin.setAlwaysOnTop(prefs.alwaysOnTop, 'screen-saver');
  mainWin.setIgnoreMouseEvents(true, { forward: true });
  mainWin.webContents.on('did-start-loading', () => {
    rendererReady = false;
    resetPointer();
    mainWin.setIgnoreMouseEvents(true, { forward: true });
  });
  mainWin.webContents.on('did-finish-load', () => {
    rendererReady = true;
    lastSentRenderKey = '';
    syncCursor(true);
  });
  mainWin.on('move', () => syncCursor());
  mainWin.on('resize', () => syncCursor(true));
  mainWin.on('show', () => syncCursor(true));
  mainWin.on('hide', resetPointer);
  mainWin.on('blur', resetPointer);
  powerMonitor.on('resume', () => { resetPointer(); syncCursor(true); });
  screen.on('display-metrics-changed', () => syncCursor(true));
  screen.on('display-removed', () => {
    resetPointer();
    edgePeek = null;
    isHoveringPeek = false;
    brain.dockedEdge = null;
    clampToWorkArea();
    syncCursor(true);
  });
  mainWin.loadFile(path.join(__dirname, 'index.html'));
  clampToWorkArea();
}

async function pollSensorsAsync(now) {
  if (sensorPollInFlight) return;
  sensorPollInFlight = true;
  try {
    // 1) Chime (:00 / :30)
    if (prefs.chimeEnabled) {
      const ch = chimeMonitor.poll(new Date());
      if (ch) brain.onChime(ch, now);
    }

    // 2) Weather (30-min wall clock)
    if (prefs.weatherReactionEnabled && (prefs.weatherCity || '').trim() && Date.now() - lastWeatherTime >= 1800000) {
      fetchWeather(false);
    }

    // 3) Music playback (Windows GSMTC)
    if (prefs.musicReactionEnabled) {
      const sessions = await winSensors.readMediaSessions();
      const m = musicMonitor.update(sessions, now);
      brain.onMusicStateChanged(m.isPlaying, m.appName, now);
    } else if (brain.musicActive) {
      brain.onMusicStateChanged(false, null, now);
    }

    // 4) System status (CPU + Battery + 45-min Sedentary)
    const bat = await winSensors.readBattery();
    const cpu = statusMonitor.sampleCPUPercent();
    const idleSec = powerMonitor.getSystemIdleTime ? powerMonitor.getSystemIdleTime() : 0;
    const events = statusMonitor.update({
      batteryPercent: bat.percent,
      isOnAC: bat.onAC,
      cpuPercent: cpu,
      idleSeconds: idleSec,
    }, now);
    for (const ev of events) brain.onSystemStatusEvent(ev, now);
  } finally {
    sensorPollInFlight = false;
  }
}

async function pollDockedWindowAsync(now) {
  if (!dockedWindow || brain.isDragging || dockPollInFlight || !mainWin) return;
  dockPollInFlight = true;
  try {
    const prev = dockedWindow;
    const wins = await listVisibleWindowsDip();
    if (prev !== dockedWindow || brain.isDragging) return;
    const workAreas = screen.getAllDisplays().map(d => d.workArea);
    const b = mainWin.getBounds();
    const updated = WindowDockMonitor.refresh(prev.hwnd, b, wins, workAreas);
    if (!updated) {
      dockedWindow = null;
      brain.isDocked = false;
      clampToWorkArea();
      rebuildTrayMenu();
      return;
    }
    if (updated.x !== prev.x || updated.y !== prev.y || updated.width !== prev.width || updated.height !== prev.height) {
      const dx = updated.x - prev.x;
      const newY = WindowDockMonitor.perchOriginY(updated, b.height);
      const minX = updated.x + 6;
      const maxX = Math.max(minX, updated.x + updated.width - b.width - 6);
      const newX = Math.round(Math.max(minX, Math.min(maxX, b.x + dx)));
      mainWin.setBounds({ x: newX, y: Math.round(newY), width: b.width, height: b.height });
    }
    dockedWindow = updated;
  } finally {
    dockPollInFlight = false;
  }
}

function stepLoop() {
  if (!rendererReady || mainWin.isDestroyed() || !prefs.visible || activeMenu) return;
  const now = performance.now() / 1000;
  const dt = Math.min(0.05, Math.max(0.001, now - lastTick));
  lastTick = now;

  if (now - lastCursorPoll >= 0.1) {
    lastCursorPoll = now;
    syncCursor();
  }

  if (now - lastSensorPoll >= 2.0) {
    lastSensorPoll = now;
    pollSensorsAsync(now);
  }

  if (dockedWindow && now - lastDockPoll >= 0.12) {
    lastDockPoll = now;
    pollDockedWindowAsync(now);
  }

  if (brain.teaserActive) {
    const pt = screen.getCursorScreenPoint();
    if (teaserWin && !teaserWin.isDestroyed()) {
      teaserWin.setBounds({ x: Math.round(pt.x + 6), y: Math.round(pt.y + 4), width: 64, height: 54 });
    }
    if (!brain.isDragging) {
      const b = mainWin.getBounds();
      const dx = (pt.x + 38) - (b.x + b.width / 2);
      const dy = (pt.y + 34) - (b.y + 52 + (b.height - 52) / 2);
      if (brain.stepTeaser(dx, dy, now)) {
        showTeaserToy(false);
        prefs.totalFeeds += 1;
        mainWin.webContents.send('fx-event', { hearts: 5, squash: true });
        clampToWorkArea(); saveOrigin(); rebuildTrayMenu();
      }
    }
  }

  const state = brain.tick(now, getBioPeriod(), statusMonitor.lastIdleSeconds);
  const petKind = (activePet && activePet.kind) || 'webmPack';
  const clip = state.clipID ? brain.byID.get(state.clipID) : null;
  const isMoving = state.vx !== 0 || state.vy !== 0;

  let loopStart = 0, loopEnd = null, flippedX = false;
  if (clip) {
    if (clip.id === '走路') { loopStart = 2.6; loopEnd = 7.6; flippedX = !state.facingLeft; }
    else if (clip.id === '开合跳' && isMoving) { loopStart = 1.4; loopEnd = 12.2; }
    else if (clip.id === '滑雪') { if (isMoving) { loopStart = 2.5; loopEnd = 12.2; } flippedX = !state.facingLeft; }
  }

  let pawskinSrc = '';
  if (petKind === 'pawskin' && activePet && activePet.assets) {
    const a = activePet.assets;
    if (state.spriteAction === 'wave' && a.pat) pawskinSrc = a.pat;
    else if (state.spriteAction === 'jump' && a.drag) pawskinSrc = a.drag;
    else if ((state.spriteAction === 'wait' || state.spriteAction === 'fail') && a.rest) pawskinSrc = a.rest;
    else pawskinSrc = a.idle || '';
  }

  const isAirborne = !dockedWindow && Math.abs(state.vy) > 25;
  const renderKey = `${petKind}|${activePet ? activePet.id : ''}|${clip ? clip.id : ''}|${state.spriteAction}|${loopStart}|${loopEnd}|${flippedX}|${edgePeek ? edgePeek.edge : ''}|${state.isDizzy}|${state.isSleeping}|${state.isGrooving}|${isAirborne}`;
  if (renderKey !== lastSentRenderKey) {
    lastSentRenderKey = renderKey;
    mainWin.webContents.send('render-state', {
      petKind,
      isPixelArt: Boolean(activePet && activePet.isPixelArt),
      coverURL: (activePet && activePet.coverURL) || '',
      sheetURL: (activePet && activePet.sheetURL) || '',
      pawskinSrc,
      videoURL: clip ? clip.url : null,
      spriteAction: state.spriteAction,
      loopStart, loopEnd, flippedX,
      peekEdge: edgePeek ? edgePeek.edge : null,
      isDizzy: state.isDizzy,
      isSleeping: state.isSleeping,
      isGrooving: state.isGrooving,
      isAirborne,
    });
  }

  if (state.bubble && prefs.bubblesEnabled) {
    const dur = state.bubble.startsWith('🔔') ? 5.2 : 3.6;
    mainWin.webContents.send('show-bubble', { text: state.bubble, duration: dur });
  }

  const needsVideoReady = (petKind === 'webmPack' && !!clip);
  if (isMoving && (!needsVideoReady || videoReady) && !brain.isDragging) {
    const b = mainWin.getBounds();
    let nx = b.x + state.vx * dt;
    let ny = b.y + state.vy * dt;

    if (brain.teaserActive) {
      const cx = nx + b.width / 2, cy = ny + b.height / 2;
      const insideAny = screen.getAllDisplays().some(d =>
        cx >= d.bounds.x && cx <= d.bounds.x + d.bounds.width &&
        cy >= d.bounds.y && cy <= d.bounds.y + d.bounds.height
      );
      if (!insideAny) {
        const wa = displayForBounds(b).bounds;
        nx = Math.max(wa.x - b.width * 0.25, Math.min(wa.x + wa.width - b.width * 0.75, nx));
        ny = Math.max(wa.y - b.height * 0.15, Math.min(wa.y + wa.height - b.height * 0.85, ny));
      }
    } else if (dockedWindow) {
      const minX = dockedWindow.x + 6;
      const maxX = dockedWindow.x + dockedWindow.width - b.width - 6;
      ny = b.y;
      if (maxX > minX + 12) {
        if (nx <= minX) { nx = minX; brain.hitWall(true, now); }
        else if (nx >= maxX) { nx = maxX; brain.hitWall(false, now); }
      } else {
        nx = b.x;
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
  if (!mainWin || mainWin.isDestroyed()) return;
  if (!ignore) cursorInWindow = true;
  mainWin.setIgnoreMouseEvents(!!ignore, { forward: true });
});
ipcMain.on('video-ready', (_ev, ready) => { videoReady = !!ready; });

ipcMain.on('pet-pat', (_ev, { zone, isDouble }) => {
  const now = performance.now() / 1000;
  if (edgePeek && !isDouble) { popOutFromEdge(now); return; }
  if (edgePeek) popOutFromEdge(now);
  if (isDouble) stopTeaserSilently(now);
  const res = brain.onPat(now, zone, isDouble);
  if (res.isFeed) prefs.totalFeeds += 1; else prefs.totalPats += 1;
  savePrefs();
  mainWin.webContents.send('fx-event', { hearts: res.hearts, squash: res.isFeed });
  rebuildTrayMenu();
});

ipcMain.on('pet-hover', (_ev, hovering) => {
  if (!edgePeek || brain.isDragging || !mainWin) return;
  if (isHoveringPeek === hovering) return;
  isHoveringPeek = hovering;
  const b = mainWin.getBounds();
  mainWin.setBounds({ x: peekingX(edgePeek.edge, edgePeek.workArea, b.width, hovering), y: b.y, width: b.width, height: b.height });
});

ipcMain.on('pet-drag-start', () => {
  if (!prefs.visible || brain.isDragging || activeMenu) return;
  ++dragGeneration;
  const now = performance.now() / 1000;
  if (edgePeek) { edgePeek = null; isHoveringPeek = false; rebuildTrayMenu(); }
  if (dockedWindow) { dockedWindow = null; brain.isDocked = false; rebuildTrayMenu(); }
  spin.reset();
  dragRelX = 0; dragRelY = 0;
  mainWin.webContents.send('show-bubble', { text: '' });
  brain.onDragStart(now);
});

ipcMain.on('pet-drag-move', (_ev, { dx, dy }) => {
  if (!mainWin || !brain.isDragging) return;
  const now = performance.now() / 1000;
  const b = mainWin.getBounds();
  mainWin.setBounds({ x: Math.round(b.x + dx), y: Math.round(b.y + dy), width: b.width, height: b.height });
  dragRelX += dx; dragRelY += dy;
  brain.onDragVelocity(dx, now);
  if (spin.push(dragRelX, dragRelY, now)) brain.onDizzy(now);
});

ipcMain.on('pet-drag-end', async (_ev, cancelled) => {
  if (!brain.isDragging) return;
  const generation = dragGeneration;
  const now = performance.now() / 1000;
  spin.reset();
  brain.onDragEnd(now);
  const snappedWindow = !cancelled && await trySnapToWindowTopBar(now, generation);
  if (generation !== dragGeneration) return;
  if (!snappedWindow && (cancelled || !tryEdgePeek(now))) {
    clampToWorkArea();
  }
  syncCursor(true);
  saveOrigin();
  rebuildTrayMenu();
});

ipcMain.on('pet-file-drop', (_ev, { name, sizeBytes }) => {
  const now = performance.now() / 1000;
  stopTeaserSilently(now);
  brain.onFileDropped(name, sizeBytes, now);
  mainWin.webContents.send('fx-event', { hearts: 4, squash: true });
});

ipcMain.on('pet-context-menu', (event) => {
  if (!rendererReady || activeMenu || !prefs.visible || mainWin.isDestroyed() ||
      event.sender !== mainWin.webContents) return;
  const { x, y } = screen.getCursorScreenPoint();
  const menu = Menu.buildFromTemplate(buildMenuTemplate());
  activeMenu = menu;
  const closed = () => {
    if (activeMenu !== menu) return;
    activeMenu = null;
    syncCursor(true);
  };
  menu.once('menu-will-close', closed);
  try {
    menu.popup({ window: mainWin, x, y, callback: closed });
  } catch (error) {
    closed();
    console.warn('Pet menu unavailable:', error.message);
    tray?.popUpContextMenu();
  }
});

ipcMain.on('city-prompt-submit', (_ev, val) => {
  const city = String(val || '').trim();
  if (!city) return;
  prefs.weatherCity = city;
  savePrefs();
  if (cityWin && !cityWin.isDestroyed()) cityWin.close();
  fetchWeather(true);
  rebuildTrayMenu();
});

ipcMain.on('city-prompt-cancel', () => {
  if (cityWin && !cityWin.isDestroyed()) cityWin.close();
});

if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.whenReady().then(() => {
    loadPrefs();
    winSensors.start();
    reloadCatalog();

    const now = performance.now() / 1000;
    brain = new PetBrain([], now);
    brain.mode = prefs.mode;
    brain.bioClockEnabled = prefs.bioClockEnabled;
    brain.musicReactionEnabled = prefs.musicReactionEnabled;
    brain.sedentaryReminderEnabled = prefs.sedentaryReminderEnabled;
    brain.weatherReactionEnabled = prefs.weatherReactionEnabled;

    createWindow();
    selectPet(prefs.selectedPetID, true);

    const trayIconPath = path.join(__dirname, '..', 'assets', 'tray.png');
    tray = new Tray(nativeImage.createFromPath(trayIconPath));
    tray.setToolTip('PawPet (Windows Beta)');
    rebuildTrayMenu();
    tray.on('double-click', toggleVisible);

    if (prefs.weatherReactionEnabled) {
      setTimeout(() => fetchWeather(false), 2500);
    }

    setInterval(stepLoop, 16);
  });

  app.on('before-quit', () => {
    winSensors.stop();
    saveOrigin();
  });

  app.on('window-all-closed', () => {
    winSensors.stop();
    app.quit();
  });
}
