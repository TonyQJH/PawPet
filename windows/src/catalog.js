'use strict';

const fs = require('fs');
const path = require('path');
const { pathToFileURL } = require('url');

// 1:1 Port of PetCatalog.swift:
// Supports DSH VP9 .webm packs (183 actions), Codex spritesheet.webp (8-col UV rows), and .pawskin files!

function seriesGroup(id, displayName) {
  const lower = `${id} ${displayName}`.toLowerCase();
  if (lower.includes('dafeiyu') || lower.includes('大肥鱼') || lower.includes('deepseek')) return '大肥鱼';
  if (lower.includes('chiikawa') || lower.includes('hachiware') || lower.includes('吉伊') || lower.includes('小八')) return '吉伊卡哇';
  if (lower.includes('phrolova') || lower.includes('nuonuo') || lower.includes('弗洛洛') || lower.includes('糯糯')) return '鸣潮';
  if (lower.includes('hunyuan') || lower.includes('混元')) return '混元娘';
  if (['chatgpt', 'gpt', '龙妈', 'claude', 'gemini', 'grok', 'mistral', 'meta', 'muse', 'llama'].some(k => lower.includes(k))) return '海外 AI 娘';
  if (['qwen', '千问', 'kimi', 'doubao', '豆包', 'glm', '智谱', 'ernie', '文心', 'minimax', 'mimo'].some(k => lower.includes(k))) return '国产 AI 娘';
  return '其他宠物';
}

function loadDSHPack(dir) {
  const manifestPath = path.join(dir, 'manifest.json');
  const coreDir = path.join(dir, 'core');
  if (!fs.existsSync(manifestPath) && !fs.existsSync(coreDir)) return null;

  const clips = [];
  const seen = new Set();
  if (fs.existsSync(manifestPath)) {
    try {
      const m = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
      for (const item of (m.actions || [])) {
        const fp = path.join(dir, item.file);
        if (!fs.existsSync(fp) || seen.has(item.id)) continue;
        seen.add(item.id);
        clips.push({
          id: item.id,
          category: item.category || '其他',
          url: pathToFileURL(fp).href,
          duration: Math.max(4, (item.durationMs || 10000) / 1000),
        });
      }
    } catch (_) {}
  }
  if (fs.existsSync(coreDir)) {
    for (const fname of fs.readdirSync(coreDir).sort()) {
      if (!fname.toLowerCase().endsWith('.webm')) continue;
      const id = fname.replace(/\.webm$/i, '');
      if (seen.has(id)) continue;
      seen.add(id);
      clips.push({
        id,
        category: '核心原版',
        url: pathToFileURL(path.join(coreDir, fname)).href,
        duration: 10.0,
      });
    }
  }
  if (!clips.length) return null;

  const id = path.basename(dir);
  const coverPath = path.join(dir, 'cover.webp');
  const coverURL = fs.existsSync(coverPath) ? pathToFileURL(coverPath).href : '';
  const displayName = id === 'dsh-dafeiyu' ? `大肥鱼 · 全套原版 (${clips.length}动作)` : id;
  return {
    id,
    displayName,
    kind: 'webmPack',
    seriesGroup: seriesGroup(id, displayName),
    coverURL,
    clips,
    hasRealWalk: clips.some(c => c.id === '走路'),
    hasSnackFeeding: true,
    isPixelArt: false,
  };
}

function loadCodexSpritesheet(dir) {
  const metaPath = path.join(dir, 'pet.json');
  if (!fs.existsSync(metaPath)) return null;
  try {
    const meta = JSON.parse(fs.readFileSync(metaPath, 'utf8'));
    const sheetName = (meta.spritesheetPath || '').trim() || 'spritesheet.webp';
    const sheetPath = path.join(dir, sheetName);
    if (!fs.existsSync(sheetPath)) return null;
    const id = (meta.id || '').trim() || path.basename(dir);
    const displayName = (meta.displayName || '').trim() || id;
    return {
      id,
      displayName,
      kind: 'spritesheet',
      seriesGroup: seriesGroup(id, displayName),
      sheetURL: pathToFileURL(sheetPath).href,
      coverURL: '',
      clips: [],
      hasRealWalk: true,
      hasSnackFeeding: false,
      isPixelArt: Boolean(meta.pixelArt || id.toLowerCase().startsWith('pixel-')),
    };
  } catch (_) {
    return null;
  }
}

function loadPawSkin(filePath) {
  try {
    const skin = JSON.parse(fs.readFileSync(filePath, 'utf8'));
    if (skin.format !== 'pawpatch' || skin.version !== 1 || !skin.assets || !skin.assets.idle) return null;
    const base = path.basename(filePath, path.extname(filePath));
    const id = `pawskin-${base}`;
    const displayName = skin.name || base;
    return {
      id,
      displayName,
      kind: 'pawskin',
      seriesGroup: seriesGroup(id, displayName),
      assets: skin.assets,
      coverURL: skin.assets.idle,
      clips: [],
      hasRealWalk: false,
    };
  } catch (_) {
    return null;
  }
}

function discoverPets(roots) {
  const found = [];
  const seen = new Set();

  for (const root of roots) {
    if (!root || !fs.existsSync(root)) continue;
    let items = [];
    try { items = fs.readdirSync(root).sort(); } catch (_) { continue; }
    for (const name of items) {
      if (name.startsWith('.')) continue;
      const full = path.join(root, name);
      let stat;
      try { stat = fs.statSync(full); } catch (_) { continue; }
      if (stat.isFile() && name.toLowerCase().endsWith('.pawskin')) {
        const entry = loadPawSkin(full);
        if (entry && !seen.has(entry.id)) { seen.add(entry.id); found.push(entry); }
      } else if (stat.isDirectory()) {
        const entry = loadDSHPack(full) || loadCodexSpritesheet(full);
        if (entry && !seen.has(entry.id)) { seen.add(entry.id); found.push(entry); }
      }
    }
  }

  const order = ['大肥鱼', '吉伊卡哇', '鸣潮', '混元娘', '海外 AI 娘', '国产 AI 娘', '其他宠物'];
  return found.sort((a, b) => {
    if (a.id === 'dsh-dafeiyu') return -1;
    if (b.id === 'dsh-dafeiyu') return 1;
    const ia = order.indexOf(a.seriesGroup);
    const ib = order.indexOf(b.seriesGroup);
    if (ia !== ib) return (ia < 0 ? 99 : ia) - (ib < 0 ? 99 : ib);
    return a.displayName.localeCompare(b.displayName, 'zh');
  });
}

function copyRecursiveSync(src, dest) {
  const stat = fs.statSync(src);
  if (stat.isDirectory()) {
    fs.mkdirSync(dest, { recursive: true });
    for (const entry of fs.readdirSync(src)) {
      copyRecursiveSync(path.join(src, entry), path.join(dest, entry));
    }
  } else {
    fs.copyFileSync(src, dest);
  }
}

function importPetItem(sourcePath, customPetsDir) {
  fs.mkdirSync(customPetsDir, { recursive: true });
  const stat = fs.statSync(sourcePath);
  const dest = path.join(customPetsDir, path.basename(sourcePath));
  if (fs.existsSync(dest)) fs.rmSync(dest, { recursive: true, force: true });

  if (stat.isDirectory()) {
    copyRecursiveSync(sourcePath, dest);
    const entry = loadDSHPack(dest) || loadCodexSpritesheet(dest);
    if (entry) return entry;
    fs.rmSync(dest, { recursive: true, force: true });
    throw new Error('文件夹中未找到有效的 manifest.json、core/*.webm 或 pet.json。');
  } else if (sourcePath.toLowerCase().endsWith('.pawskin')) {
    fs.copyFileSync(sourcePath, dest);
    const entry = loadPawSkin(dest);
    if (entry) return entry;
    fs.rmSync(dest, { force: true });
    throw new Error('无法读取该 .pawskin 文件，请确认格式正确。');
  } else {
    throw new Error('请选择宠物文件夹（含 manifest.json / pet.json）或 .pawskin 文件。');
  }
}

module.exports = {
  seriesGroup,
  loadDSHPack,
  loadCodexSpritesheet,
  loadPawSkin,
  discoverPets,
  importPetItem,
};
