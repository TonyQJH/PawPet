'use strict';

const assert = require('assert');
const {
  SpinDetector,
  getBioPeriod,
  ChimeMonitor,
  classifyWeather,
  parseWttrJSON,
  classifyDroppedFile,
  detectOuterScreenEdge,
  PetBrain,
} = require('../src/brain');

const sampleIDs = [
  '走路', '待机呼吸休闲', '点击回应-元气挥手', '写代码', '吃Token', '超大伸懒腰', '哈欠连天',
  '开合跳', '滑雪', '狂喜原地跳', '得意炫耀转圈', '放礼花筒', '害羞捂脸偷看',
  '生气鼓腮跺脚', '梳理鲸鱼尾巴', '雪克杯摇奶茶', '切蛋糕', '被雨淋', '堆雪人',
  '摇铃铛报喜', '敲木鱼祈福', '换装侦探服思考', '侧身举相机拍别人', '沙发打瞌睡', '无语扶额', '煮泡面',
];
const sampleClips = sampleIDs.map(id => ({ id, category: '测试', url: `file:///tmp/${id}.webm`, duration: 15 }));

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

// 3) Weather & file drop
const w = parseWttrJSON({
  current_condition: [{ weatherCode: '353', temp_C: '22', windspeedKmph: '10' }],
  nearest_area: [{ areaName: [{ value: 'Shenzhen' }] }],
});
assert.strictEqual(w.kind, 'rain');
assert.strictEqual(classifyWeather(338, 10), 'snow');
assert.strictEqual(classifyDroppedFile('main.py', 1024), 'code');
assert.strictEqual(classifyDroppedFile('pic.png', 2048), 'image');
assert.strictEqual(classifyDroppedFile('big.bin', 50 * 1024 * 1024), 'bigOrDoc');

// 4) Multi-monitor outer-edge peek (Windows top-left coords)
const displays = [
  { bounds: { x: 0, y: 0, width: 1920, height: 1080 }, workArea: { x: 0, y: 0, width: 1920, height: 1040 } },
  { bounds: { x: 1920, y: 0, width: 1920, height: 1080 }, workArea: { x: 1920, y: 0, width: 1920, height: 1040 } },
];
assert.strictEqual(detectOuterScreenEdge({ x: -10, y: 300, width: 256, height: 222 }, displays).edge, 'left');
assert.strictEqual(detectOuterScreenEdge({ x: 1680, y: 300, width: 256, height: 222 }, displays), null); // shared seam!
assert.strictEqual(detectOuterScreenEdge({ x: 3610, y: 300, width: 256, height: 222 }, displays).edge, 'right');

// 5) PetBrain: 2D wander, teaser chase (up = dy < 0, down = dy > 0), catch auto-end, sleep/wake
const brain = new PetBrain(sampleClips, 0);
brain.onLaunch(0, getBioPeriod(new Date(2026, 11, 29, 14, 0)));
brain.setTeaserActive(true, 10);
assert.strictEqual(brain.stepTeaser(10, -180, 10.1), false); // UP in Windows coords!
let t = brain.tick(10.1);
assert.strictEqual(t.clipID, '开合跳');
assert.ok(t.vy < -100);

assert.strictEqual(brain.stepTeaser(-15, 190, 10.2), false); // DOWN in Windows coords!
t = brain.tick(10.2);
assert.strictEqual(t.clipID, '滑雪');
assert.ok(t.vy > 100);

assert.strictEqual(brain.stepTeaser(20, 20, 10.4), true); // Caught -> auto ends!
assert.strictEqual(brain.teaserActive, false);

// Smart sleep & auto-wake
const away = brain.tick(200, getBioPeriod(new Date(2026, 11, 29, 15, 0)), 620);
assert.strictEqual(away.isSleeping, true);
const woke = brain.tick(210, getBioPeriod(new Date(2026, 11, 29, 15, 0)), 1);
assert.strictEqual(woke.isSleeping, false);
assert.ok(woke.bubble && woke.bubble.includes('回来'));

console.log('ALL WINDOWS PAWPET BRAIN TESTS PASSED');
