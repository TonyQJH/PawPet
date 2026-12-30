'use strict';

const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const {
  SpinDetector,
  getBioPeriod,
  ChimeMonitor,
  classifyWeather,
  parseWttrJSON,
  classifyDroppedFile,
  detectOuterScreenEdge,
  MUSIC_CLIP_IDS,
  PetBrain,
} = require('../src/brain');
const {
  MusicMonitor,
  SystemStatusMonitor,
  WindowDockMonitor,
} = require('../src/win_sensors');
const { discoverPets, importPetItem, seriesGroup } = require('../src/catalog');

const sampleIDs = [
  '走路', '待机呼吸休闲', '点击回应-元气挥手', '写代码', '吃Token', '超大伸懒腰', '哈欠连天',
  '开合跳', '滑雪', '狂喜原地跳', '得意炫耀转圈', '放礼花筒', '害羞捂脸偷看',
  '生气鼓腮跺脚', '梳理鲸鱼尾巴', '雪克杯摇奶茶', '切蛋糕', '被雨淋', '堆雪人',
  '摇铃铛报喜', '敲木鱼祈福', '换装侦探服思考', '侧身举相机拍别人', '沙发打瞌睡',
  '无语扶额', '煮泡面', '冰箱翻吃的', '风扇前啊啊叫', '打太极拳', '压腿拉伸', '瑜伽树式',
  ...MUSIC_CLIP_IDS,
];
const sampleClips = Array.from(new Set(sampleIDs)).map(id => ({ id, category: '测试', url: `file:///tmp/${id}.webm`, duration: 15 }));

// 1) Spin detector
for (const dir of [-1, 1]) {
  const spin = new SpinDetector();
  let hits = 0;
  for (let i = 0; i <= 64; i++) {
    const t = i / 32;
    const a = dir * t * 2 * Math.PI;
    if (spin.push(65 * Math.cos(a), 60 * Math.sin(a), t)) hits++;
  }
  assert.strictEqual(hits, 1);
}

// 2) Chime :00 & :30
const cm = new ChimeMonitor(new Date(2026, 11, 29, 11, 59, 50));
assert.strictEqual(cm.poll(new Date(2026, 11, 29, 11, 59, 59)), null);
const c12 = cm.poll(new Date(2026, 11, 29, 12, 0, 2));
assert.ok(c12 && c12.isOnTheHour && c12.bubbleText.includes('12:00'));
assert.strictEqual(cm.poll(new Date(2026, 11, 29, 12, 0, 5)), null);
const c1230 = cm.poll(new Date(2026, 11, 29, 12, 30, 1));
assert.ok(c1230 && !c1230.isOnTheHour && c1230.bubbleText.includes('12:30'));
assert.strictEqual(cm.poll(new Date(2026, 11, 29, 13, 0, 25)), null);

// 3) MusicMonitor classification & 2s/3s debounce (excludes WeCom/Zoom/mic!)
assert.strictEqual(MusicMonitor.classify([{ appId: 'WXWork.exe', isPlaying: true }]).active, false);
assert.strictEqual(MusicMonitor.classify([{ appId: 'Spotify.exe', isPlaying: true }, { appId: 'Zoom.exe', isMicActive: true }]).active, false);
const mm = new MusicMonitor();
assert.strictEqual(mm.update([{ appId: 'Spotify.exe', isPlaying: true }], 10).isPlaying, false);
const started = mm.update([{ appId: 'Spotify.exe', isPlaying: true }], 12.2);
assert.strictEqual(started.isPlaying, true);
assert.strictEqual(started.appName, 'Spotify');
assert.strictEqual(mm.update([], 13.5).isPlaying, true); // < 3s silence
assert.strictEqual(mm.update([], 16.6).isPlaying, false); // >= 3s silence

// 4) SystemStatusMonitor (battery plug-in, low battery, high CPU, 45-min sedentary break & 5-min idle reset)
const sm = new SystemStatusMonitor();
sm.update({ batteryPercent: 50, isOnAC: false, cpuPercent: 20, idleSeconds: 1 }, 0);
assert.deepStrictEqual(sm.update({ batteryPercent: 18, isOnAC: false, cpuPercent: 20, idleSeconds: 1 }, 2), [{ type: 'lowBattery', percent: 18 }]);
assert.deepStrictEqual(sm.update({ batteryPercent: 18, isOnAC: true, cpuPercent: 20, idleSeconds: 1 }, 4), [{ type: 'pluggedIn', percent: 18 }]);
sm.update({ batteryPercent: 80, isOnAC: true, cpuPercent: 85, idleSeconds: 1 }, 10);
assert.deepStrictEqual(sm.update({ batteryPercent: 80, isOnAC: true, cpuPercent: 90, idleSeconds: 1 }, 21), [{ type: 'highCPU', percent: 90 }]);
const sed = new SystemStatusMonitor();
let sawBreak = false;
for (let i = 0; i <= 280; i++) {
  const evs = sed.update({ batteryPercent: 100, isOnAC: true, cpuPercent: 10, idleSeconds: 2 }, i * 10);
  if (evs.some(e => e.type === 'sedentaryBreak')) sawBreak = true;
}
assert.strictEqual(sawBreak, true);
sed.update({ batteryPercent: 100, isOnAC: true, cpuPercent: 5, idleSeconds: 310 }, 2820);
assert.strictEqual(sed.activeWorkSeconds, 0);

// 5) Window top-bar docking math (headroom & occlusion!)
const workAreas = [{ x: 0, y: 0, width: 1920, height: 1040 }];
const winOK = { hwnd: '101', owner: 'Code', x: 200, y: 260, width: 1000, height: 600 };
const winMax = { hwnd: '102', owner: 'Chrome', x: 0, y: 0, width: 1920, height: 1040 };
const petSize = { width: 256, height: 222 };
const perchY = WindowDockMonitor.perchOriginY(winOK, petSize.height);
const droppedNear = { x: 450, y: perchY + 8, width: petSize.width, height: petSize.height };
assert.strictEqual(WindowDockMonitor.findSnapCandidate(droppedNear, [winOK], workAreas).hwnd, '101');
assert.strictEqual(WindowDockMonitor.findSnapCandidate({ x: 450, y: -150, width: 256, height: 222 }, [winMax], workAreas), null);
const cover = { hwnd: '103', owner: 'Front', x: 300, y: 100, width: 800, height: 500 };
assert.strictEqual(WindowDockMonitor.findSnapCandidate(droppedNear, [cover, winOK], workAreas), null);

// 6) Weather, file drop & outer-edge peek
const w = parseWttrJSON({
  current_condition: [{ weatherCode: '353', temp_C: '22', windspeedKmph: '10' }],
  nearest_area: [{ areaName: [{ value: 'Shenzhen' }] }],
});
assert.strictEqual(w.kind, 'rain');
assert.strictEqual(classifyWeather(338, 10), 'snow');
assert.strictEqual(classifyDroppedFile('main.py', 1024), 'code');
assert.strictEqual(classifyDroppedFile('pic.png', 2048), 'image');
assert.strictEqual(classifyDroppedFile('big.bin', 50 * 1024 * 1024), 'bigOrDoc');

const displays = [
  { bounds: { x: 0, y: 0, width: 1920, height: 1080 }, workArea: { x: 0, y: 0, width: 1920, height: 1040 } },
  { bounds: { x: 1920, y: 0, width: 1920, height: 1080 }, workArea: { x: 1920, y: 0, width: 1920, height: 1040 } },
];
assert.strictEqual(detectOuterScreenEdge({ x: -10, y: 300, width: 256, height: 222 }, displays).edge, 'left');
assert.strictEqual(detectOuterScreenEdge({ x: 1680, y: 300, width: 256, height: 222 }, displays), null);
assert.strictEqual(detectOuterScreenEdge({ x: 3610, y: 300, width: 256, height: 222 }, displays).edge, 'right');

// 7) PetBrain: no-slide guard, music party, docked horizontal-only patrol, teaser 2D chase, smart sleep/wake
const noWalkBrain = new PetBrain([], 0, false);
for (const s of [0, 5, 15, 30, 50]) {
  const tk = noWalkBrain.tick(10 + s * 10, getBioPeriod(new Date(2026, 11, 29, 14, 0)), 0, s);
  assert.strictEqual(tk.vx, 0);
  assert.strictEqual(tk.vy, 0);
}

const brain = new PetBrain(sampleClips, 0);
brain.onLaunch('大肥鱼', 0, getBioPeriod(new Date(2026, 11, 29, 14, 0)));

// Music auto-party
brain.onMusicStateChanged(true, 'Spotify', 10);
let mt = brain.tick(10.1);
assert.strictEqual(mt.isGrooving, true);
assert.ok(MUSIC_CLIP_IDS.includes(mt.clipID));
assert.strictEqual(mt.vx, 0);
brain.onMusicStateChanged(false, null, 20);
assert.strictEqual(brain.tick(20.1).isGrooving, false);

// Docked horizontal-only patrol
brain.onDocked('Code', 30);
for (const s of [5, 25, 40, 48]) {
  const dt = brain.tick(40 + s * 15, getBioPeriod(new Date(2026, 11, 29, 14, 0)), 0, s);
  assert.strictEqual(dt.vy, 0);
  assert.notStrictEqual(dt.clipID, '开合跳');
  assert.notStrictEqual(dt.clipID, '滑雪');
}
brain.onUndocked(false, 900);

// Teaser 2D chase (up = dy < 0, down = dy > 0, auto-end on catch)
brain.setTeaserActive(true, 1000);
assert.strictEqual(brain.stepTeaser(10, -180, 1000.1), false);
let t = brain.tick(1000.1);
assert.strictEqual(t.clipID, '开合跳');
assert.ok(t.vy < -100);
assert.strictEqual(brain.stepTeaser(-15, 190, 1000.2), false);
t = brain.tick(1000.2);
assert.strictEqual(t.clipID, '滑雪');
assert.ok(t.vy > 100);
assert.strictEqual(brain.stepTeaser(20, 20, 1000.4), true);
assert.strictEqual(brain.teaserActive, false);

// Smart sleep & auto-wake
const away = brain.tick(1200, getBioPeriod(new Date(2026, 11, 29, 15, 0)), 620);
assert.strictEqual(away.isSleeping, true);
const woke = brain.tick(1210, getBioPeriod(new Date(2026, 11, 29, 15, 0)), 1);
assert.strictEqual(woke.isSleeping, false);
assert.ok(woke.bubble && woke.bubble.includes('回来'));

// 8) Catalog discovery & .pawskin import
const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'pawpet-cat-'));
try {
  const skinFile = path.join(tmpRoot, 'test.pawskin');
  fs.writeFileSync(skinFile, JSON.stringify({ format: 'pawpatch', version: 1, name: '测试大肥鱼', assets: { idle: 'data:image/png;base64,AA==' } }));
  const customDir = path.join(tmpRoot, 'custom');
  const imported = importPetItem(skinFile, customDir);
  assert.strictEqual(imported.kind, 'pawskin');
  assert.strictEqual(seriesGroup(imported.id, imported.displayName), '大肥鱼');
  assert.strictEqual(seriesGroup('phrolova-nuonuo', '弗洛洛 · 糯糯 Q版'), '鸣潮');
  assert.strictEqual(seriesGroup('phrolova-violin', '弗洛洛 · 原设小提琴'), '鸣潮');
  const list = discoverPets([customDir]);
  assert.strictEqual(list.length, 1);

  // 9) Phrolova dual-pack violin music & dialogue
  const vBrain = new PetBrain([], 0, true);
  vBrain.setPet([], true, 0, 'phrolova-violin');
  vBrain.onMusicStateChanged(true, 'Spotify', 10);
  const vTick = vBrain.tick(10.1);
  assert.strictEqual(vTick.spriteAction, 'review');
  assert.strictEqual(vTick.isGrooving, true);
  assert.ok(vTick.bubble && vTick.bubble.includes('小提琴'));
} finally {
  fs.rmSync(tmpRoot, { recursive: true, force: true });
}

console.log('ALL WINDOWS 1:1 PAWPET TESTS PASSED');
