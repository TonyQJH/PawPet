'use strict';

// 1:1 Cross-Platform Port of PetBrain.swift:
// - Strict no-slide guard (never translates unless playing a real walk/jump/ski locomotion animation!)
// - 7-period Biological Clock + Mac/PC status reactions (charging, low battery, high CPU, 45-min sedentary break)
// - Music auto-party (16 original dance & instrument clips + floating musical notes)
// - Multi-zone touch reactions (head/face/tail/body) + 3x combo + double-click snack feeding
// - Full-2D & window-docked wander + cross-monitor 2D teaser chase (auto-ends on catch)
// - :00 / :30 chime, live weather, file drop, outer-edge screen peek, smart 10-min sleep & auto-wake

class SpinDetector {
  constructor() { this.samples = []; }
  reset() { this.samples = []; }

  push(x, y, time) {
    const last = this.samples[this.samples.length - 1];
    if (last) {
      const dist = Math.hypot(x - last.x, y - last.y);
      if (time < last.time || time - last.time > 0.42 || dist > 320) {
        this.reset();
      } else if (dist < 5) {
        return false;
      }
    }
    this.samples.push({ x, y, time });
    while (this.samples.length > 180 || (this.samples.length && time - this.samples[0].time > 3.6)) {
      this.samples.shift();
    }
    if (this.samples.length < 12) return false;
    const step = Math.max(3, Math.ceil(this.samples.length / 8));
    for (let start = 0; start <= this.samples.length - 12; start += step) {
      if (this._circlesFrom(start)) { this.reset(); return true; }
    }
    return false;
  }

  _circlesFrom(start) {
    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    for (let i = start; i < this.samples.length; i++) {
      const s = this.samples[i];
      if (s.x < minX) minX = s.x;
      if (s.x > maxX) maxX = s.x;
      if (s.y < minY) minY = s.y;
      if (s.y > maxY) maxY = s.y;
    }
    const w = maxX - minX, h = maxY - minY;
    const span = Math.min(w, h);
    if (span < 44 || span < Math.max(w, h) / 3.0) return false;

    const cx = (minX + maxX) / 2, cy = (minY + maxY) / 2;
    let lastAngle = null, net = 0, total = 0;
    for (let i = start; i < this.samples.length; i++) {
      const dx = this.samples[i].x - cx, dy = this.samples[i].y - cy;
      if (Math.hypot(dx, dy) < span * 0.12) return false;
      const angle = Math.atan2(dy, dx);
      if (lastAngle !== null) {
        let delta = angle - lastAngle;
        if (delta > Math.PI) delta -= 2 * Math.PI;
        if (delta < -Math.PI) delta += 2 * Math.PI;
        if (Math.abs(delta) > Math.PI * 0.65) return false;
        net += delta;
        total += Math.abs(delta);
      }
      lastAngle = angle;
    }
    return Math.abs(net) >= 3.5 * Math.PI && Math.abs(net) >= 0.8 * total;
  }
}

const BIO_PERIODS = {
  morning: {
    id: 'morning',
    label: '清晨洗漱 (06:00–10:00)',
    clips: ['刷牙', '洗脸', '扎马尾', '手冲咖啡', '手摇磨咖啡', '铺床单', '压腿拉伸', '被阳光晃眼', '超大伸懒腰'],
    spriteActions: ['jump', 'idle', 'wave'],
    greeting: '早安呀！先刷牙洗脸冲杯咖啡再开工~',
  },
  focusMorning: {
    id: 'focusMorning',
    label: '上午专注 (10:00–11:30)',
    clips: ['写代码', '工作状态-思考冒泡', '工作状态-清点归档', '收拾书桌', '换装侦探服思考', '转魔方', '滴眼药水', '工作加班'],
    spriteActions: ['work', 'review', 'idle'],
    greeting: null,
  },
  lunch: {
    id: 'lunch',
    label: '午饭干饭 (11:30–13:30)',
    clips: ['煮泡面', '冰箱翻吃的', '甩拉面', '包饺子', '雪克杯摇奶茶', '厨师抛饼', '吃Token'],
    spriteActions: ['jump', 'wave', 'idle'],
    greeting: '干饭时间到！今天中午吃什么好呢~',
  },
  afternoon: {
    id: 'afternoon',
    label: '午后茶歇 (13:30–17:00)',
    clips: ['切蛋糕', '舔冰淇淋球', '烤饼干', '掰巧克力', '剥橘子', '举糖葫芦', '雪克杯摇奶茶', '手冲咖啡', '沙发打瞌睡', '梳理鲸鱼尾巴'],
    spriteActions: ['wait', 'work', 'idle'],
    greeting: '下午茶时间~ 来点甜品或咖啡提提神！',
  },
  evening: {
    id: 'evening',
    label: '傍晚运动与晚饭 (17:00–20:30)',
    clips: ['煮泡面', '包饺子', '打太极拳', '跳绳-减肥', '中国功夫', '打乒乓球', '原地打羽毛球', '转呼啦圈', '瑜伽树式', '逗猫', '逗狗', '钓鱼', '打主机游戏'],
    spriteActions: ['jump', 'wave', 'idle'],
    greeting: '傍晚啦，记得吃晚饭和活动活动筋骨~',
  },
  nightRelax: {
    id: 'nightRelax',
    label: '晚间休闲 (20:30–23:00)',
    clips: ['打主机游戏', '敷面膜', '换装浴袍', '织毛衣', '拼拼图', '看恐怖片捂眼', '观星指认', '弹钢琴', '弹尤克里里', '逗猫', '点许愿灯', '吹泡泡'],
    spriteActions: ['idle', 'wave', 'work'],
    greeting: null,
  },
  lateNight: {
    id: 'lateNight',
    label: '深夜护肝 (23:00–06:00)',
    clips: ['熬夜刷手机', '沙发打瞌睡', '站着晃神打瞌睡', '观星指认', '敷面膜', '换装浴袍', '敲木鱼祈福', '哈欠连天'],
    spriteActions: ['wait', 'idle'],
    greeting: '都这么晚啦，早点休息护肝哦…zZz',
  },
};

function getBioPeriod(date = new Date()) {
  const mins = date.getHours() * 60 + date.getMinutes();
  if (mins >= 360 && mins < 600) return BIO_PERIODS.morning;
  if (mins >= 600 && mins < 690) return BIO_PERIODS.focusMorning;
  if (mins >= 690 && mins < 810) return BIO_PERIODS.lunch;
  if (mins >= 810 && mins < 1020) return BIO_PERIODS.afternoon;
  if (mins >= 1020 && mins < 1230) return BIO_PERIODS.evening;
  if (mins >= 1230 && mins < 1380) return BIO_PERIODS.nightRelax;
  return BIO_PERIODS.lateNight;
}

class ChimeMonitor {
  constructor(now = new Date()) {
    const m = now.getMinutes();
    this.lastSlotKey = (m === 0 || m === 30) ? ChimeMonitor.slotKey(now) : null;
  }

  static slotKey(d) {
    return `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()} ${d.getHours()}:${d.getMinutes()}`;
  }

  poll(now = new Date()) {
    const hour = now.getHours(), minute = now.getMinutes(), second = now.getSeconds();
    if ((minute !== 0 && minute !== 30) || second > 15) return null;
    const key = ChimeMonitor.slotKey(now);
    if (key === this.lastSlotKey) return null;
    this.lastSlotKey = key;
    const t = `${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}`;
    return { hour, minute, isOnTheHour: minute === 0, formattedTime: t, bubbleText: ChimeMonitor.bubbleFor(hour, minute, t) };
  }

  static bubbleFor(hour, minute, t) {
    if ((hour === 8 || hour === 9) && (minute === 0 || minute === 30)) return `🔔 叮当！${t} 啦，早安打工人，今天也要元气满满~`;
    if (hour === 12 && minute === 0) return '🔔 叮当！12:00 整点报时，干饭时间到啦~';
    if (hour === 12 && minute === 30) return '🔔 12:30 半点报时！吃饱喝足午休一会儿吧~';
    if ((hour === 14 || hour === 15) && (minute === 0 || minute === 30)) return `🔔 ${t} 报时~ 喝口水提提神，下午继续加油！`;
    if (hour === 18 && minute === 0) return '🔔 叮当！18:00 整点啦，准备下班干饭咯~';
    if (hour === 18 && minute === 30) return '🔔 18:30 半点报时！晚饭吃点好吃的吧~';
    if (hour === 22) return `🔔 ${t} 啦，忙完早点洗漱放松哦~`;
    if (hour === 23 || hour <= 5) return `🔔 ${t} 啦，夜深了早点睡觉护肝哦…`;
    return minute === 0 ? `🔔 叮当！现在是 ${t} 整点报时~` : `🔔 叮当！现在是 ${t} 半点报时~`;
  }
}

const WEATHER_SNOW = new Set([179, 227, 230, 323, 326, 329, 332, 335, 338, 368, 371, 392, 395]);
const WEATHER_STORM = new Set([200, 386, 389]);
const WEATHER_RAIN = new Set([176, 263, 266, 281, 284, 293, 296, 299, 302, 305, 308, 311, 314, 353, 356, 359, 362, 365]);

function classifyWeather(code, windKmph) {
  if (WEATHER_SNOW.has(code)) return 'snow';
  if (WEATHER_STORM.has(code)) return 'storm';
  if (WEATHER_RAIN.has(code)) return 'rain';
  if (windKmph >= 28) return 'wind';
  if (code === 113) return 'clear';
  return 'cloudy';
}

function weatherClipIDs(kind, isNight) {
  switch (kind) {
    case 'snow': return ['堆雪人', '打雪仗', '滑雪'];
    case 'storm': return ['被雨淋', '看恐怖片捂眼'];
    case 'rain': return ['被雨淋'];
    case 'wind': return ['被风吹跑帽子'];
    case 'clear': return isNight ? ['观星指认', '点许愿灯'] : ['被阳光晃眼', '放风筝', '吹泡泡'];
    default: return isNight ? ['观星指认', '点许愿灯'] : ['放风筝', '吹泡泡'];
  }
}

function parseWttrJSON(json, fallbackCity = '') {
  const cur = json && json.current_condition && json.current_condition[0];
  if (!cur) return null;
  const code = parseInt(cur.weatherCode, 10) || 116;
  const tempC = parseInt(cur.temp_C, 10);
  const windKmph = parseInt(cur.windspeedKmph, 10) || 0;
  let city = (fallbackCity || '').trim();
  if (!city) {
    const area = json.nearest_area && json.nearest_area[0];
    city = (area && area.areaName && area.areaName[0] && area.areaName[0].value) || '当前城市';
  }
  const kind = classifyWeather(code, windKmph);
  const labels = { clear: '晴', cloudy: '多云', rain: '雨', snow: '雪', wind: '大风', storm: '雷雨' };
  const t = Number.isFinite(tempC) ? tempC : 20;
  return {
    city, tempC: t, windKmph, kind,
    summaryLabel: `${city} · ${labels[kind] || '多云'} ${t}°C`,
    bubbleText(isNight) {
      if (kind === 'rain') return `${city} 正在下雨 (${t}°C)，出门记得带伞呀~`;
      if (kind === 'storm') return `${city} 外面雷雨大作 (${t}°C)，乖乖待在室内哦！`;
      if (kind === 'snow') return `${city} 下雪啦 (${t}°C)！一起堆雪人打雪仗吧~`;
      if (kind === 'wind') return `${city} 外面风好大 (${windKmph} km/h)，帽子都要吹跑啦~`;
      if (kind === 'clear') return isNight ? `${city} 今晚夜空晴朗 (${t}°C)，一起看星星吧~` : `${city} 今天大晴天 (${t}°C)，阳光好晃眼呀~`;
      return `${city} 今日多云 (${t}°C)，挺适合窝着干活~`;
    },
  };
}

function classifyDroppedFile(filename, sizeBytes = 0) {
  const ext = (filename.split('.').pop() || '').toLowerCase();
  const codeExts = new Set(['swift', 'py', 'ts', 'tsx', 'js', 'jsx', 'rs', 'go', 'c', 'cpp', 'h', 'java', 'kt', 'rb', 'sh', 'ps1', 'sql', 'json', 'yaml', 'yml', 'md', 'html', 'css', 'vue']);
  const imgExts = new Set(['png', 'jpg', 'jpeg', 'webp', 'gif', 'heic', 'svg', 'bmp', 'psd', 'fig']);
  const mediaExts = new Set(['mp3', 'wav', 'flac', 'm4a', 'aac', 'ogg', 'mp4', 'mov', 'mkv', 'webm', 'avi']);
  const docExts = new Set(['pdf', 'doc', 'docx', 'ppt', 'pptx', 'xls', 'xlsx', 'zip', '7z', 'rar', 'tar', 'gz', 'exe', 'msi']);
  if (codeExts.has(ext)) return 'code';
  if (imgExts.has(ext)) return 'image';
  if (mediaExts.has(ext)) return 'media';
  if (sizeBytes >= 20 * 1024 * 1024 || docExts.has(ext)) return 'bigOrDoc';
  return 'other';
}

function formatBytes(bytes) {
  if (bytes >= 1073741824) return `${(bytes / 1073741824).toFixed(1)} GB`;
  if (bytes >= 1048576) return `${(bytes / 1048576).toFixed(1)} MB`;
  if (bytes >= 1024) return `${Math.round(bytes / 1024)} KB`;
  return `${Math.max(0, bytes)} B`;
}

function detectOuterScreenEdge(petBounds, displays, tolerance = 36) {
  if (!displays || !displays.length) return null;
  const cx = petBounds.x + petBounds.width / 2;
  const cy = petBounds.y + petBounds.height / 2;
  let idx = displays.findIndex(d =>
    cx >= d.bounds.x && cx <= d.bounds.x + d.bounds.width &&
    cy >= d.bounds.y && cy <= d.bounds.y + d.bounds.height
  );
  if (idx < 0) idx = 0;
  const disp = displays[idx];
  const full = disp.bounds;
  const work = disp.workArea || disp.bounds;

  const leftIsOuter = !displays.some((d, i) =>
    i !== idx &&
    (full.x - 10) >= d.bounds.x && (full.x - 10) <= d.bounds.x + d.bounds.width &&
    cy >= d.bounds.y && cy <= d.bounds.y + d.bounds.height
  );
  const rightIsOuter = !displays.some((d, i) =>
    i !== idx &&
    (full.x + full.width + 10) >= d.bounds.x && (full.x + full.width + 10) <= d.bounds.x + d.bounds.width &&
    cy >= d.bounds.y && cy <= d.bounds.y + d.bounds.height
  );

  const bodyMargin = petBounds.width * 0.16;
  if (leftIsOuter && (petBounds.x + bodyMargin) <= work.x + tolerance) return { edge: 'left', workArea: work };
  if (rightIsOuter && (petBounds.x + petBounds.width - bodyMargin) >= (work.x + work.width - tolerance)) return { edge: 'right', workArea: work };
  return null;
}

const MUSIC_CLIP_IDS = [
  '蹦迪-戴墨镜', '跳街舞', '举荧光棒应援',
  '弹钢琴', '拉小提琴', '弹尤克里里', '吹长笛',
  '唱歌-清唱', '拍手鼓', '摇沙锤', '敲木琴',
  '交响乐指挥', '指挥合唱', '踢踏舞', '跳芭蕾', '绸带舞',
];

const SNACK_CLIPS = [
  { id: '雪克杯摇奶茶', bubble: '投喂成功！现摇一杯大肥鱼特调奶茶~' },
  { id: '切蛋糕', bubble: '投喂小蛋糕！甜滋滋超幸福~' },
  { id: '舔冰淇淋球', bubble: '投喂冰淇淋！冰冰凉凉好好吃~' },
  { id: '举糖葫芦', bubble: '投喂冰糖葫芦！酸酸甜甜的~' },
  { id: '掰巧克力', bubble: '投喂巧克力！补充多巴胺和算力~' },
  { id: '剥橘子', bubble: '投喂大橘子！维 C 满满~' },
  { id: '煮泡面', bubble: '投喂热腾腾泡面！深夜最香的美食~' },
  { id: '烤饼干', bubble: '投喂刚出炉的小饼干！咔嚓咔嚓~' },
  { id: '手冲咖啡', bubble: '投喂手冲咖啡！瞬间清醒啦~' },
  { id: '蛋糕裱花', bubble: '投喂奶油小蛋糕！本鱼最爱吃甜食啦~' },
  { id: '吃Token', bubble: '咔嚓咔嚓~ Token 真香！' },
];

function pickRandom(arr) {
  return arr[Math.floor(Math.random() * arr.length)];
}

class PetBrain {
  constructor(clips = [], now = 0, hasRealWalkOverride = null) {
    this.clips = clips;
    this.byID = new Map(clips.map(c => [c.id, c]));
    this.hasRealWalkOverride = hasRealWalkOverride;
    this.mode = 'wander';
    this.bioClockEnabled = true;
    this.musicReactionEnabled = true;
    this.sedentaryReminderEnabled = true;
    this.weatherReactionEnabled = true;
    this.isDocked = false;
    this.dockedEdge = null;

    this.activeClipID = this.byID.has('待机呼吸休闲') ? '待机呼吸休闲' : null;
    this.spriteAction = 'idle';
    this.vx = 0;
    this.vy = 0; // Windows top-left coords: +vy = DOWN, -vy = UP
    this.facingLeft = false;
    this.isDragging = false;
    this.dizzyUntil = 0;
    this.sleeping = false;
    this.sleptFromUserIdle = false;
    this.musicActive = false;
    this.teaserActive = false;
    this.teaserCatchEnabledAt = 0;
    this.teaserArmed = false;
    this.currentWeather = null;
    this.lastAnnouncedPeriod = null;

    this.stateUntil = now + 4.5;
    this.manualOverrideUntil = 0;
    this.lastInteraction = now;
    this.recentPats = [];
    this.pendingBubble = null;
    this.lastIdleKey = null;
    this.idleStreak = 0;
    this.dragSmoothVX = 0;
    this.lastHorizMoveTime = now;
    this.dragWalkClip = null;
  }

  get hasRealWalk() {
    if (typeof this.hasRealWalkOverride === 'boolean') return this.hasRealWalkOverride;
    return this.byID.has('走路');
  }

  setPet(clips, hasRealWalkOverride, now, petID = '') {
    this.clips = clips || [];
    this.byID = new Map(this.clips.map(c => [c.id, c]));
    this.hasRealWalkOverride = hasRealWalkOverride;
    this.petID = String(petID || '');
    this.activeClipID = this.byID.has('待机呼吸休闲') ? '待机呼吸休闲' : null;
    this.spriteAction = 'idle';
    this._stopAndWake();
    this.teaserActive = false;
    this.stateUntil = now + 4.0;
  }

  _isPhrolovaViolin() { return /phrolova-violin/i.test(this.petID || ''); }
  _isPhrolova() { return /phrolova|nuonuo|弗洛洛|糯糯/i.test(this.petID || ''); }

  availableFrom(ids) {
    return ids.map(id => this.byID.get(id)).filter(Boolean);
  }

  _stopAndWake() {
    this.sleeping = false;
    this.sleptFromUserIdle = false;
    this.vx = 0;
    this.vy = 0;
  }

  onLaunch(petName, now, period = getBioPeriod()) {
    this.lastInteraction = now;
    this.lastAnnouncedPeriod = period.id;
    this._stopAndWake();
    this.activeClipID = this.byID.has('点击回应-元气挥手') ? '点击回应-元气挥手' : (this.byID.has('待机呼吸休闲') ? '待机呼吸休闲' : null);
    this.spriteAction = 'wave';
    this.stateUntil = now + 4.5;
    const raw = petName || '';
    if (/dafeiyu|大肥鱼|deepseek/i.test(raw)) {
      this.pendingBubble = `大肥鱼报到！${this.clips.length} 个原版动作全就位啦~`;
    } else if (/chiikawa|吉伊/i.test(raw)) {
      this.pendingBubble = '哇…哇啊！（吉伊报到啦，今天也一起加油~）';
    } else if (/hachiware|小八/i.test(raw)) {
      this.pendingBubble = '竟然是小八来陪你干活吗？！太好了呢！';
    } else if (this._isPhrolovaViolin() || /小提琴/.test(raw)) {
      this.pendingBubble = '弗洛洛应邀而来…要听一曲小提琴吗？';
    } else if (this._isPhrolova() || /phrolova|弗洛洛|糯糯/i.test(raw)) {
      this.pendingBubble = '糯糯来啦…抱好小电脑，会安静陪你干活的~';
    } else {
      this.pendingBubble = `${raw || '桌宠'}报到！今天也请多关照~`;
    }
  }

  onPat(now, zone = 'head', doubleClick = false) {
    this.lastInteraction = now;
    this._stopAndWake();
    this.dizzyUntil = 0;

    if (doubleClick) {
      this.recentPats = [];
      const avail = SNACK_CLIPS.filter(s => this.byID.has(s.id));
      const pool = avail.filter(s => s.id !== this.activeClipID);
      const chosen = pickRandom(pool.length ? pool : avail);
      if (chosen) {
        const clip = this.byID.get(chosen.id);
        this.activeClipID = clip.id;
        this.stateUntil = now + Math.min(clip.duration, 12.0);
        this.manualOverrideUntil = this.stateUntil;
        this.pendingBubble = chosen.bubble;
        return { hearts: 4, isFeed: true };
      } else {
        this.activeClipID = null;
        this.spriteAction = this._isPhrolovaViolin() ? 'review' : 'jump';
        this.stateUntil = now + 5.5;
        this.manualOverrideUntil = this.stateUntil;
        this.pendingBubble = this._isPhrolovaViolin()
          ? '🎻 为你奏一段小提琴独奏吧~'
          : (this._isPhrolova() ? '呜哇…糯糯害羞脸红啦~' : '哇啊！开心蹦高高~');
        return { hearts: 4, isFeed: false };
      }
    }

    this.recentPats = this.recentPats.filter(t => now - t < 2.4);
    this.recentPats.push(now);
    if (this.recentPats.length >= 3) {
      this.recentPats = [];
      const pool = this.availableFrom(['狂喜原地跳', '得意炫耀转圈', '放礼花筒']);
      if (pool.length) {
        const c = pickRandom(pool);
        this.activeClipID = c.id;
        this.stateUntil = now + Math.min(c.duration, 8.0);
      } else {
        this.activeClipID = null;
        this.spriteAction = 'jump';
        this.stateUntil = now + 5.0;
      }
      this.manualOverrideUntil = this.stateUntil;
      this.pendingBubble = pickRandom(['啊啊啊头发要炸毛啦！', '连摸这么多下，今天白饭管够吗？', '开心到起飞啦！！']);
      return { hearts: 5, isFeed: false };
    }

    const zoneMap = this._isPhrolovaViolin() ? {
      head: { ids: [], sprite: 'wave', lines: ['嗯…难得有人敢这样摸我的头呢。', '轻轻摸的话，我会替你拉一首安神的曲子。'], hearts: 3 },
      face: { ids: [], sprite: 'fail', lines: ['别碰绷带那边…会有点疼的。', '戳脸的话，今晚的乐章可要走音咯…'], hearts: 2 },
      tail: { ids: [], sprite: 'wave', lines: ['别拽大蝴蝶结呀，会散掉的…', '裙摆和长发都要好好整理哦~'], hearts: 2 },
      body: { ids: [], sprite: 'jump', lines: ['要听一段小提琴独奏吗？双击我可以演奏哦~', '蝴蝶结系得很工整吧~'], hearts: 2 },
    } : this._isPhrolova() ? {
      head: { ids: [], sprite: 'wave', lines: ['呜…被摸头了（糯糯悄悄开心）', '头发会揉乱的啦…不过挺舒服的~'], hearts: 3 },
      face: { ids: [], sprite: 'fail', lines: ['呜哇…别捏糯糯的脸啦（红透了）', '戳、戳脸会害羞的啦…'], hearts: 2 },
      tail: { ids: [], sprite: 'wave', lines: ['别拽红白蝴蝶结呀~', '长发飘起来啦…'], hearts: 2 },
      body: { ids: [], sprite: 'jump', lines: ['戳糯糯干嘛呀…（害羞低头）', '红白蝴蝶结好看吗？'], hearts: 2 },
    } : {
      head: { ids: ['点击回应-元气挥手', '待机呼吸休闲'], sprite: 'wave', lines: ['嘿嘿，摸摸头最舒服啦~', '再摸呆毛要翘起来啦！', '摸头可以，别捏脸~'], hearts: 3 },
      face: { ids: ['害羞捂脸偷看', '生气鼓腮跺脚', '尴尬抠手指', '打滚-原地'], sprite: 'fail', lines: ['呜哇不许捏脸！才没有肉嘟嘟！', '戳、戳脸干嘛呀…', '哼！再戳要委屈啦！'], hearts: 2 },
      tail: { ids: ['梳理鲸鱼尾巴', '鲸鱼吐泡泡特效', '得意炫耀转圈'], sprite: 'wave', lines: ['呀！鲸鱼尾巴很敏感的啦~', '再挠尾巴要甩你一脸泡泡哦！', '顺毛中…算你手法不错~'], hearts: 2 },
      body: { ids: ['吹泡泡', '衣服标签刺痒', '惊讶下巴掉'], sprite: 'jump', lines: ['戳我干嘛呀？陪我玩会儿！', '围裙上的小鲸鱼可爱吧~', '双击我可以投喂零食哦~'], hearts: 2 },
    };
    const cfg = zoneMap[zone] || zoneMap.head;
    const avail = this.availableFrom(cfg.ids);
    const pool = avail.filter(c => c.id !== this.activeClipID);
    const chosen = pickRandom(pool.length ? pool : avail);
    if (chosen) {
      this.activeClipID = chosen.id;
      this.stateUntil = now + Math.min(chosen.duration, 8.5);
    } else {
      this.activeClipID = null;
      this.spriteAction = cfg.sprite;
      this.stateUntil = now + 4.5;
    }
    this.manualOverrideUntil = this.stateUntil;
    this.pendingBubble = pickRandom(cfg.lines);
    return { hearts: cfg.hearts, isFeed: false };
  }

  onMusicStateChanged(playing, appName, now) {
    const shouldGroove = !!(playing && this.musicReactionEnabled);
    if (shouldGroove === this.musicActive) return;
    this.musicActive = shouldGroove;
    if (shouldGroove) {
      if (this.isDragging || now < this.dizzyUntil) return;
      this._stopAndWake();
      this._pickMusicClip(now, Math.floor(Math.random() * 1000));
      const src = appName ? `「${appName}」` : '音乐';
      this.pendingBubble = this._isPhrolovaViolin()
        ? `🎻 听到${src}啦！弗洛洛为你拉一曲小提琴~`
        : `♪ 听到${src}啦！开启蹦迪演奏模式~`;
    } else if (now >= this.manualOverrideUntil && !this.isDragging && now >= this.dizzyUntil) {
      this.activeClipID = this.byID.has('待机呼吸休闲') ? '待机呼吸休闲' : null;
      this.spriteAction = 'idle';
      this.vx = 0; this.vy = 0;
      this.stateUntil = now + 4.5;
      this.pendingBubble = '音乐停啦，歇口气~';
    }
  }

  onSystemStatusEvent(ev, now) {
    if (!ev || this.isDragging || now < this.dizzyUntil) return;
    if (ev.type === 'pluggedIn') {
      if (!this.bioClockEnabled) return;
      this._stopAndWake();
      const c = this.byID.get('放礼花筒') || this.byID.get('吃Token');
      if (c) { this.activeClipID = c.id; this.stateUntil = now + Math.min(c.duration, 9.0); }
      else { this.activeClipID = null; this.spriteAction = 'jump'; this.stateUntil = now + 7.0; }
      this.manualOverrideUntil = this.stateUntil;
      this.pendingBubble = `插上电源啦 (${ev.percent}%)！能量满格复活~`;
    } else if (ev.type === 'lowBattery') {
      if (!this.bioClockEnabled) return;
      this._stopAndWake();
      const c = this.byID.get('冰箱翻吃的');
      if (c) { this.activeClipID = c.id; this.stateUntil = now + Math.min(c.duration, 10.0); }
      else { this.activeClipID = null; this.spriteAction = 'fail'; this.stateUntil = now + 7.0; }
      this.manualOverrideUntil = this.stateUntil;
      this.pendingBubble = `电量只剩 ${ev.percent}% 啦，本鱼也快饿扁了…`;
    } else if (ev.type === 'highCPU') {
      if (!this.bioClockEnabled) return;
      this._stopAndWake();
      const c = this.byID.get('风扇前啊啊叫');
      if (c) { this.activeClipID = c.id; this.stateUntil = now + Math.min(c.duration, 12.0); }
      else { this.activeClipID = null; this.spriteAction = 'work'; this.stateUntil = now + 8.0; }
      this.manualOverrideUntil = this.stateUntil;
      this.pendingBubble = `CPU 飙到 ${ev.percent}% 啦！风扇前啊啊啊降温中~`;
    } else if (ev.type === 'sedentaryBreak') {
      if (!this.sedentaryReminderEnabled) return;
      this._stopAndWake();
      const pool = this.availableFrom(['打太极拳', '压腿拉伸', '瑜伽树式', '开合跳', '超大伸懒腰']);
      if (pool.length) { const c = pickRandom(pool); this.activeClipID = c.id; this.stateUntil = now + Math.min(c.duration, 14.0); }
      else { this.activeClipID = null; this.spriteAction = 'jump'; this.stateUntil = now + 9.0; }
      this.manualOverrideUntil = this.stateUntil;
      this.pendingBubble = `已经连续专注 ${ev.minutes} 分钟啦，起来喝口水伸个懒腰吧~`;
    }
  }

  onDocked(ownerName, now) {
    this.lastInteraction = now;
    this.isDocked = true;
    this.dockedEdge = null;
    this.sleeping = false;
    this.sleptFromUserIdle = false;
    this.vy = 0;
    this.pendingBubble = `趴到「${ownerName}」顶栏上陪你啦~`;
  }

  onUndocked(manual, now) {
    this.isDocked = false;
    if (manual) {
      this.lastInteraction = now;
      this.pendingBubble = '跳回桌面啦~';
    }
  }

  onEdgePeek(edge, now) {
    this.lastInteraction = now;
    this._stopAndWake();
    this.isDocked = false;
    this.dockedEdge = edge;
    const c = this.byID.get('害羞捂脸偷看');
    this.activeClipID = c ? c.id : (this.byID.has('待机呼吸休闲') ? '待机呼吸休闲' : null);
    this.spriteAction = 'idle';
    this.stateUntil = now + 10.0;
    this.manualOverrideUntil = this.stateUntil;
    this.pendingBubble = '我躲在屏幕边边偷看你哦~';
  }

  onEdgePopOut(now) {
    this.lastInteraction = now;
    this._stopAndWake();
    this.dockedEdge = null;
    const c = this.byID.get('得意炫耀转圈');
    this.activeClipID = c ? c.id : (this.byID.has('待机呼吸休闲') ? '待机呼吸休闲' : null);
    this.spriteAction = 'wave';
    this.stateUntil = now + 5.5;
    this.manualOverrideUntil = this.stateUntil;
    this.pendingBubble = '被你发现啦！出来陪你玩~';
  }

  onChime(event, now) {
    if (this.isDragging || now < this.dizzyUntil || this.teaserActive || this.sleeping) return;
    this.vx = 0; this.vy = 0;
    const pref = event.isOnTheHour ? '摇铃铛报喜' : (event.hour % 2 === 0 ? '摇铃铛报喜' : '敲木鱼祈福');
    const c = this.byID.get(pref) || this.byID.get('摇铃铛报喜');
    if (c) { this.activeClipID = c.id; this.stateUntil = now + Math.min(c.duration, 8.5); }
    else { this.activeClipID = null; this.spriteAction = event.isOnTheHour ? 'jump' : 'wave'; this.stateUntil = now + 6.0; }
    this.manualOverrideUntil = this.stateUntil;
    this.pendingBubble = event.bubbleText;
  }

  onWeatherUpdated(snapshot, isNight, announce, now) {
    const changed = !this.currentWeather || this.currentWeather.kind !== snapshot.kind || this.currentWeather.city !== snapshot.city;
    this.currentWeather = snapshot;
    if (!this.weatherReactionEnabled || (!announce && !changed) || this.isDragging || now < this.dizzyUntil || this.musicActive || this.teaserActive) return;
    const pool = this.availableFrom(weatherClipIDs(snapshot.kind, isNight));
    if (pool.length) {
      this._stopAndWake();
      const c = pickRandom(pool);
      this.activeClipID = c.id;
      this.stateUntil = now + Math.min(c.duration, 11.0);
      this.manualOverrideUntil = this.stateUntil;
    }
    this.pendingBubble = snapshot.bubbleText(isNight);
  }

  onFileDropped(name, sizeBytes, now) {
    this.lastInteraction = now;
    this._stopAndWake();
    this.dizzyUntil = 0;
    const kind = classifyDroppedFile(name, sizeBytes);
    const map = {
      code: { ids: ['换装侦探服思考', '写代码', '工作加班'], sprite: 'work', bubble: `侦探大肥鱼来审审「${name}」的代码~` },
      image: { ids: ['侧身举相机拍别人', '水彩作画'], sprite: 'wave', bubble: `咔嚓！把「${name}」画进大肥鱼画册啦~` },
      media: { ids: ['举荧光棒应援', '蹦迪-戴墨镜'], sprite: 'jump', bubble: `哇，「${name}」看起来超带感！举荧光棒打 call~` },
      bigOrDoc: { ids: ['惊讶下巴掉', '吃Token', '拆礼物'], sprite: 'jump', bubble: `「${name}」(${formatBytes(sizeBytes)}) 好大一份大餐！炫完啦（原文件完好无损~）` },
      other: { ids: ['拆礼物', '吹泡泡'], sprite: 'wave', bubble: `收到「${name}」啦！拆开看看是啥好东西~` },
    };
    const cfg = map[kind] || map.other;
    const pool = this.availableFrom(cfg.ids);
    if (pool.length) { const c = pickRandom(pool); this.activeClipID = c.id; this.stateUntil = now + Math.min(c.duration, 11.0); }
    else { this.activeClipID = null; this.spriteAction = cfg.sprite; this.stateUntil = now + 7.5; }
    this.manualOverrideUntil = this.stateUntil;
    this.pendingBubble = cfg.bubble;
  }

  onDragStart(now) {
    this.lastInteraction = now;
    this._stopAndWake();
    this.isDocked = false;
    this.dockedEdge = null;
    this.isDragging = true;
    this.dragSmoothVX = 0;
    this.dragWalkClip = null;
    this.lastHorizMoveTime = now;
  }

  onDragVelocity(dx, now) {
    if (!this.isDragging) return;
    this.dragSmoothVX = this.dragSmoothVX * 0.45 + dx * 0.55;
    if (this.dragSmoothVX > 1.2 && this.hasRealWalk) {
      this.dragWalkClip = this.byID.has('走路') ? '走路' : null;
      this.spriteAction = 'walkRight';
      this.facingLeft = false;
      this.lastHorizMoveTime = now;
    } else if (this.dragSmoothVX < -1.2 && this.hasRealWalk) {
      this.dragWalkClip = this.byID.has('走路') ? '走路' : null;
      this.spriteAction = 'walkLeft';
      this.facingLeft = true;
      this.lastHorizMoveTime = now;
    } else if (now - this.lastHorizMoveTime > 0.22) {
      this.dragWalkClip = null;
      this.spriteAction = 'idle';
    }
  }

  onDizzy(now) {
    this.lastInteraction = now;
    this.dizzyUntil = now + 3.2;
    this.pendingBubble = pickRandom(['转晕啦…全是小星星…', '呜哇别甩大肥鱼了！', '天旋地转…要吐泡泡了…']);
  }

  onDragEnd(now) {
    this.lastInteraction = now;
    this.isDragging = false;
    this.vx = 0; this.vy = 0;
    this.dragSmoothVX = 0;
    this.dragWalkClip = null;
    if (now < this.dizzyUntil) {
      this.dizzyUntil = Math.max(this.dizzyUntil, now + 3.0);
      this.stateUntil = this.dizzyUntil;
      this.activeClipID = this.byID.has('碰撞回应-眩晕扶额') ? '碰撞回应-眩晕扶额' : (this.byID.has('无语扶额') ? '无语扶额' : null);
      this.spriteAction = 'fail';
    } else if (this.musicActive && this.musicReactionEnabled) {
      this._pickMusicClip(now, Math.floor(Math.random() * 1000));
    } else {
      this.activeClipID = this.byID.has('待机呼吸休闲') ? '待机呼吸休闲' : null;
      this.spriteAction = 'idle';
      this.stateUntil = now + 4.5;
    }
  }

  triggerClip(id, now, bubble = null) {
    const c = this.byID.get(id);
    if (!c) return;
    this.lastInteraction = now;
    this._stopAndWake();
    this.dizzyUntil = 0;
    this.activeClipID = c.id;
    this.stateUntil = now + c.duration;
    this.manualOverrideUntil = this.stateUntil;
    this.pendingBubble = bubble || `正在「${c.id}」~`;
  }

  triggerSpriteAction(act, now, bubble = null) {
    this.lastInteraction = now;
    this._stopAndWake();
    this.dizzyUntil = 0;
    this.activeClipID = null;
    this.spriteAction = act;
    this.stateUntil = now + 8.0;
    this.manualOverrideUntil = this.stateUntil;
    if (bubble) this.pendingBubble = bubble;
  }

  setTeaserActive(active, now) {
    if (this.teaserActive === active) return;
    this.teaserActive = active;
    this.lastInteraction = now;
    this._stopAndWake();
    this.isDocked = false;
    this.dockedEdge = null;
    this.teaserCatchEnabledAt = now + 1.2;
    this.teaserArmed = false;
    this.activeClipID = this.byID.has('待机呼吸休闲') ? '待机呼吸休闲' : null;
    this.spriteAction = 'idle';
    this.stateUntil = now + 3.5;
    this.pendingBubble = active ? '🐟 发现小鱼干！满屏都能追着跑啦~' : '玩累啦，休息一下~';
  }

  stepTeaser(dx, dy, now) {
    if (!this.teaserActive || this.isDragging || now < this.dizzyUntil) {
      this.vx = 0; this.vy = 0;
      return false;
    }
    this.lastInteraction = now;
    this.sleeping = false;
    const dist = Math.hypot(dx, dy);
    if (dist > 110 || now >= this.teaserCatchEnabledAt) this.teaserArmed = true;

    if (this.teaserArmed && dist <= 78) {
      this.teaserActive = false;
      this.vx = 0; this.vy = 0;
      const pool = this.availableFrom(['狂喜原地跳', '得意炫耀转圈', '吃Token']);
      if (pool.length) {
        const c = pickRandom(pool);
        this.activeClipID = c.id;
        this.stateUntil = now + Math.min(c.duration, 6.0);
      } else {
        this.activeClipID = null;
        this.spriteAction = 'jump';
        this.stateUntil = now + 5.0;
      }
      this.manualOverrideUntil = this.stateUntil;
      this.pendingBubble = pickRandom([
        '抓到小鱼干啦！咔嚓咔嚓真香~',
        '哼哼，上天入地都能抓到！吃掉啦~',
        '到手啦！今天加餐小鱼干，任务完成~',
      ]);
      return true;
    }

    if (dist <= 42) {
      this.vx = 0; this.vy = 0;
      this.activeClipID = this.byID.has('待机呼吸休闲') ? '待机呼吸休闲' : null;
      this.spriteAction = 'idle';
      return false;
    }

    const speed = 165;
    this.vx = (dx / dist) * speed;
    this.vy = (dy / dist) * speed;
    if (Math.abs(dx) > 14) this.facingLeft = dx < 0;

    const upAmt = -dy;
    const downAmt = dy;
    const curJump = this.activeClipID === '开合跳';
    const curSki = this.activeClipID === '滑雪';
    const steepUp = curJump ? (upAmt > 18 && Math.abs(dx) < upAmt * 0.78) : (upAmt > 36 && Math.abs(dx) < upAmt * 0.52);
    const steepDown = curSki ? (downAmt > 18 && Math.abs(dx) < downAmt * 0.85) : (downAmt > 36 && Math.abs(dx) < downAmt * 0.58);

    if (steepUp && this.byID.has('开合跳')) {
      this.activeClipID = '开合跳';
    } else if (steepDown && this.byID.has('滑雪')) {
      this.activeClipID = '滑雪';
    } else if (this.byID.has('走路')) {
      this.activeClipID = '走路';
    } else if (this.hasRealWalk) {
      this.activeClipID = null;
      this.spriteAction = this.facingLeft ? 'walkLeft' : 'walkRight';
    } else {
      this.activeClipID = null;
      this.spriteAction = 'jump';
    }
    return false;
  }

  hitWall(leftEdge, now) {
    if (this.isDragging || !this.hasRealWalk) return;
    if (leftEdge && this.vx < 0) {
      this.vx = Math.abs(this.vx);
      this.facingLeft = false;
      if (!this.activeClipID) this.spriteAction = 'walkRight';
      this.stateUntil = Math.max(this.stateUntil, now + 2.2);
    } else if (!leftEdge && this.vx > 0) {
      this.vx = -Math.abs(this.vx);
      this.facingLeft = true;
      if (!this.activeClipID) this.spriteAction = 'walkLeft';
      this.stateUntil = Math.max(this.stateUntil, now + 2.2);
    }
  }

  hitVerticalWall(topEdge, now) {
    if (this.isDragging || !this.hasRealWalk) return;
    if (topEdge && this.vy < 0) {
      this.vy = Math.abs(this.vy);
      if (this.activeClipID === '开合跳' && this.byID.has('滑雪')) this.activeClipID = '滑雪';
      this.stateUntil = Math.max(this.stateUntil, now + 2.0);
    } else if (!topEdge && this.vy > 0) {
      this.vy = -Math.abs(this.vy);
      if (this.activeClipID === '滑雪' && this.byID.has('开合跳')) this.activeClipID = '开合跳';
      this.stateUntil = Math.max(this.stateUntil, now + 2.0);
    }
  }

  tick(now, period = getBioPeriod(), userIdleSeconds = 0, seed = null) {
    const dizzy = now < this.dizzyUntil;
    if (this.isDragging) {
      if (!dizzy && now - this.lastHorizMoveTime > 0.22) {
        this.dragWalkClip = null;
        this.spriteAction = 'idle';
      }
      const clipID = dizzy
        ? (this.byID.has('碰撞回应-眩晕扶额') ? '碰撞回应-眩晕扶额' : (this.byID.has('无语扶额') ? '无语扶额' : null))
        : (this.dragWalkClip || (this.byID.has('待机呼吸休闲') ? '待机呼吸休闲' : null));
      const bubble = this.pendingBubble; this.pendingBubble = null;
      return { clipID, spriteAction: dizzy ? 'fail' : this.spriteAction, vx: 0, vy: 0, facingLeft: this.facingLeft, isDizzy: dizzy, isSleeping: false, isGrooving: false, bubble };
    }

    if (dizzy) {
      const bubble = this.pendingBubble; this.pendingBubble = null;
      return { clipID: this.activeClipID, spriteAction: 'fail', vx: 0, vy: 0, facingLeft: false, isDizzy: true, isSleeping: false, isGrooving: false, bubble };
    }

    if (this.bioClockEnabled && this.lastAnnouncedPeriod !== period.id) {
      const prev = this.lastAnnouncedPeriod;
      this.lastAnnouncedPeriod = period.id;
      if (prev && !this.pendingBubble && !this.musicActive && period.greeting) {
        this.pendingBubble = period.greeting;
      }
    }

    const groovingNow = this.musicActive && this.musicReactionEnabled && now >= this.manualOverrideUntil && !this.teaserActive;

    if (this.teaserActive) {
      const canMove = this.activeClipID === '走路' || this.activeClipID === '开合跳' || this.activeClipID === '滑雪'
        || (!this.activeClipID && (this.spriteAction === 'walkLeft' || this.spriteAction === 'walkRight' || this.spriteAction === 'jump'));
      const bubble = this.pendingBubble; this.pendingBubble = null;
      return { clipID: this.activeClipID, spriteAction: this.spriteAction, vx: canMove ? this.vx : 0, vy: canMove ? this.vy : 0, facingLeft: this.facingLeft, isDizzy: false, isSleeping: false, isGrooving: false, bubble };
    }

    if (groovingNow) {
      this.sleeping = false;
      this.sleptFromUserIdle = false;
      this.vx = 0; this.vy = 0;
      if (now >= this.stateUntil) {
        this._pickMusicClip(now, seed !== null ? seed : Math.floor(Math.random() * 1000));
      }
    } else if (this.sleeping && this.sleptFromUserIdle && userIdleSeconds < 5 && period.id !== 'lateNight') {
      this._stopAndWake();
      this.lastInteraction = now;
      this.activeClipID = this.byID.has('超大伸懒腰') ? '超大伸懒腰' : (this.byID.has('压腿拉伸') ? '压腿拉伸' : null);
      this.spriteAction = 'jump';
      this.stateUntil = now + 8.0;
      this.pendingBubble = '你回来啦！伸个懒腰继续陪你~';
    } else if (!this.sleeping && !this.musicActive && (userIdleSeconds >= 600 || (period.id === 'lateNight' && (userIdleSeconds >= 300 || now - this.lastInteraction >= 600)))) {
      this.sleeping = true;
      this.sleptFromUserIdle = userIdleSeconds >= 600;
      this.vx = 0; this.vy = 0;
      this.activeClipID = this.byID.has('沙发打瞌睡') ? '沙发打瞌睡' : (this.byID.has('哈欠连天') ? '哈欠连天' : null);
      this.spriteAction = 'wait';
      this.stateUntil = now + 24;
      this.pendingBubble = pickRandom(['哈欠…有点困了…', 'DeepSleep 模式启动…zZz', '先打个盹，有事戳我哦…']);
    } else if (now >= this.stateUntil) {
      const roll = seed !== null ? seed : Math.floor(Math.random() * 100);
      this._chooseNext(now, period, roll);
    }

    const isVideoLocomotion = this.activeClipID === '走路' || this.activeClipID === '开合跳' || this.activeClipID === '滑雪';
    const isSpriteWalk = !this.activeClipID && this.hasRealWalk && (this.spriteAction === 'walkLeft' || this.spriteAction === 'walkRight');
    const canRoam = (isVideoLocomotion || isSpriteWalk) && this.mode === 'wander' && this.dockedEdge === null && now >= this.manualOverrideUntil;
    const bubble = this.pendingBubble; this.pendingBubble = null;
    return {
      clipID: this.activeClipID,
      spriteAction: this.spriteAction,
      vx: canRoam ? this.vx : 0,
      vy: (canRoam && !this.isDocked) ? this.vy : 0,
      facingLeft: this.facingLeft,
      isDizzy: false,
      isSleeping: this.sleeping,
      isGrooving: groovingNow,
      bubble,
    };
  }

  _pickMusicClip(now, roll) {
    this.vx = 0; this.vy = 0;
    const pool = this.availableFrom(MUSIC_CLIP_IDS);
    if (pool.length) {
      let idx = Math.abs(roll) % pool.length;
      if (pool[idx].id === this.lastIdleKey) idx = (idx + 1) % pool.length;
      const c = pool[idx];
      this.lastIdleKey = c.id;
      this.activeClipID = c.id;
      this.stateUntil = now + Math.min(c.duration, 18.0);
    } else {
      this.activeClipID = null;
      this.spriteAction = this._isPhrolovaViolin() ? 'review' : (roll % 2 === 0 ? 'jump' : 'wave');
      this.stateUntil = now + 6.0;
    }
  }

  _chooseNext(now, period, roll) {
    if (this.sleeping) {
      this.vx = 0; this.vy = 0;
      this.activeClipID = this.byID.has('沙发打瞌睡') ? '沙发打瞌睡' : null;
      this.spriteAction = 'wait';
      this.stateUntil = now + 22;
      return;
    }

    if (this.dockedEdge) {
      this.vx = 0; this.vy = 0;
      this.activeClipID = (roll < 38 && this.byID.has('害羞捂脸偷看')) ? '害羞捂脸偷看'
        : (this.byID.has('待机呼吸休闲') ? '待机呼吸休闲' : null);
      this.spriteAction = 'idle';
      this.stateUntil = now + 9.5;
      return;
    }

    const roamBand = (this.bioClockEnabled && period.id === 'lateNight') ? 28 : 52;
    const mustRoam = this.mode === 'wander' && this.hasRealWalk && this.idleStreak >= 2;
    if (this.mode === 'wander' && this.hasRealWalk && ((roll >= 0 && roll < roamBand) || mustRoam)) {
      this.idleStreak = 0;
      const dur = 4.0 + (Math.abs(roll) % 5) * 0.85;
      if (this.isDocked) {
        const goRight = roll % 2 === 0;
        this.activeClipID = this.byID.has('走路') ? '走路' : null;
        this.spriteAction = goRight ? 'walkRight' : 'walkLeft';
        this.facingLeft = !goRight;
        this.vx = goRight ? 76 : -76;
        this.vy = 0;
        this.stateUntil = now + dur;
        return;
      }

      const sub = Math.abs(roll) % 52;
      const diagVYs = [-48, -24, 0, 24, 48];
      const diagVY = diagVYs[Math.abs(roll * 3 + Math.floor(now)) % diagVYs.length];

      if (sub < 18) {
        this.activeClipID = this.byID.has('走路') ? '走路' : null;
        this.spriteAction = 'walkRight'; this.facingLeft = false; this.vx = 88; this.vy = diagVY; this.stateUntil = now + dur; return;
      } else if (sub < 36) {
        this.activeClipID = this.byID.has('走路') ? '走路' : null;
        this.spriteAction = 'walkLeft'; this.facingLeft = true; this.vx = -88; this.vy = diagVY; this.stateUntil = now + dur; return;
      } else if (sub < 44 && this.byID.has('开合跳')) {
        this.activeClipID = '开合跳'; this.facingLeft = roll % 2 !== 0; this.vx = this.facingLeft ? -26 : 26; this.vy = -78; this.stateUntil = now + Math.min(dur, 5.0); return;
      } else if (this.byID.has('滑雪')) {
        this.activeClipID = '滑雪'; this.facingLeft = roll % 2 !== 0; this.vx = this.facingLeft ? -40 : 40; this.vy = 82; this.stateUntil = now + Math.min(dur, 5.0); return;
      } else {
        const goRight = roll % 2 === 0;
        this.activeClipID = this.byID.has('走路') ? '走路' : null;
        this.spriteAction = goRight ? 'walkRight' : 'walkLeft';
        this.facingLeft = !goRight; this.vx = goRight ? 88 : -88; this.vy = diagVY; this.stateUntil = now + dur; return;
      }
    }

    this.idleStreak += 1;
    this.vx = 0; this.vy = 0;
    const isNight = period.id === 'nightRelax' || period.id === 'lateNight';

    if (this.weatherReactionEnabled && this.currentWeather && (roll % 100) < 22) {
      const wp = this.availableFrom(weatherClipIDs(this.currentWeather.kind, isNight));
      if (wp.length) {
        const chosen = wp[Math.abs(roll * 3 + Math.floor(now)) % wp.length];
        this.lastIdleKey = chosen.id;
        this.activeClipID = chosen.id;
        this.stateUntil = now + Math.min(chosen.duration, this.mode === 'wander' ? 11.0 : chosen.duration);
        return;
      }
    }

    if (this.bioClockEnabled && (roll % 100) < 70) {
      const pp = this.availableFrom(period.clips);
      if (pp.length) {
        let idx = Math.abs(roll * 5 + Math.floor(now)) % pp.length;
        if (pp[idx].id === this.lastIdleKey) idx = (idx + 1) % pp.length;
        const chosen = pp[idx];
        this.lastIdleKey = chosen.id;
        this.activeClipID = chosen.id;
        this.stateUntil = now + Math.min(chosen.duration, this.mode === 'wander' ? 11.0 : chosen.duration);
        return;
      }
    }

    const playable = this.clips.filter(c => c.id !== '走路');
    if (playable.length) {
      let idx = Math.abs(roll * 7 + Math.floor(now)) % playable.length;
      if (playable[idx].id === this.lastIdleKey) idx = (idx + 1) % playable.length;
      const chosen = playable[idx];
      this.lastIdleKey = chosen.id;
      this.activeClipID = chosen.id;
      this.stateUntil = now + Math.min(chosen.duration, this.mode === 'wander' ? 11.0 : chosen.duration);
    } else {
      this.activeClipID = null;
      const acts = period.spriteActions || ['idle', 'work', 'wave'];
      this.spriteAction = acts[Math.abs(roll) % acts.length];
      this.stateUntil = now + 8.0;
    }
  }
}

module.exports = {
  SpinDetector,
  BIO_PERIODS,
  getBioPeriod,
  ChimeMonitor,
  classifyWeather,
  weatherClipIDs,
  parseWttrJSON,
  classifyDroppedFile,
  formatBytes,
  detectOuterScreenEdge,
  MUSIC_CLIP_IDS,
  SNACK_CLIPS,
  PetBrain,
};
