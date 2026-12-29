'use strict';

const os = require('os');
const { spawn } = require('child_process');

// MARK: - Music & Media Playback Monitor (2s/3s debounce, excludes IM/meeting apps)

const MUSIC_APP_MATCHERS = [
  { key: 'spotify', label: 'Spotify' },
  { key: 'applemusic', label: 'Apple Music' },
  { key: 'apple.music', label: 'Apple Music' },
  { key: 'qqmusic', label: 'QQ 音乐' },
  { key: 'cloudmusic', label: '网易云音乐' },
  { key: 'netease', label: '网易云音乐' },
  { key: 'kugou', label: '酷狗音乐' },
  { key: 'kuwo', label: '酷我音乐' },
  { key: 'soda', label: '汽水音乐' },
  { key: 'qishui', label: '汽水音乐' },
  { key: 'yesplaymusic', label: 'YesPlayMusic' },
  { key: 'foobar', label: 'foobar2000' },
  { key: 'potplayer', label: 'PotPlayer' },
  { key: 'vlc', label: 'VLC' },
  { key: 'mpv', label: 'mpv' },
  { key: 'bilibili', label: '哔哩哔哩' },
  { key: 'musicbee', label: 'MusicBee' },
  { key: 'aimp', label: 'AIMP' },
  { key: 'lx-music', label: '落雪音乐' },
  { key: 'tidal', label: 'TIDAL' },
];

const BROWSER_APP_MATCHERS = [
  { key: 'chrome', label: 'Chrome' },
  { key: 'msedge', label: 'Edge' },
  { key: 'firefox', label: 'Firefox' },
  { key: 'brave', label: 'Brave' },
  { key: 'arc', label: 'Arc' },
  { key: 'opera', label: 'Opera' },
  { key: 'vivaldi', label: 'Vivaldi' },
  { key: 'zen', label: 'Zen' },
];

const EXCLUDED_AUDIO_SUBSTRINGS = [
  'wxwork', 'wework', 'wechat', 'weixin', 'wemeet', 'tencentmeeting',
  'zoom', 'teams', 'msteams', 'lark', 'feishu', 'dingtalk',
  'slack', 'discord', 'skype', 'webex', 'pawpet', 'voicemeeter',
];

class MusicMonitor {
  constructor() {
    this.playingSince = null;
    this.silentSince = null;
    this.confirmedPlaying = false;
    this.currentAppName = null;
  }

  static classify(sessions) {
    if (!Array.isArray(sessions) || !sessions.length) return { active: false, appName: null };
    if (sessions.some(s => s && s.isMicActive)) return { active: false, appName: null };

    let browserMatch = null;
    for (const s of sessions) {
      if (!s || !s.isPlaying) continue;
      const raw = String(s.appId || s.name || '').toLowerCase();
      if (!raw) continue;
      if (EXCLUDED_AUDIO_SUBSTRINGS.some(ex => raw.includes(ex))) continue;

      const hit = MUSIC_APP_MATCHERS.find(m => raw.includes(m.key));
      if (hit) return { active: true, appName: hit.label };
      if (!browserMatch) {
        const b = BROWSER_APP_MATCHERS.find(m => raw.includes(m.key));
        if (b) browserMatch = b.label;
      }
    }
    if (browserMatch) return { active: true, appName: browserMatch };
    return { active: false, appName: null };
  }

  update(sessions, now) {
    const res = MusicMonitor.classify(sessions);
    if (res.active) {
      this.silentSince = null;
      this.currentAppName = res.appName;
      if (this.playingSince === null) this.playingSince = now;
      if (!this.confirmedPlaying && now - this.playingSince >= 2.0) {
        this.confirmedPlaying = true;
      }
    } else {
      this.playingSince = null;
      if (this.confirmedPlaying) {
        if (this.silentSince === null) this.silentSince = now;
        if (now - this.silentSince >= 3.0) {
          this.confirmedPlaying = false;
          this.currentAppName = null;
          this.silentSince = null;
        }
      }
    }
    return {
      isPlaying: this.confirmedPlaying,
      appName: this.confirmedPlaying ? this.currentAppName : null,
    };
  }
}

// MARK: - System Status Monitor (Battery, CPU via os.cpus(), 45-min Sedentary Reminder)

class SystemStatusMonitor {
  constructor() {
    this.prevCPU = null;
    this.lastSampleTime = null;
    this.prevOnAC = null;
    this.warnedLowBattery = false;
    this.highCPUSince = null;
    this.lastHighCPUEvent = -9999;
    this.activeWorkSeconds = 0;
    this.lastIdleSeconds = 0;
    this.nextSedentaryThreshold = 45 * 60;
  }

  sampleCPUPercent() {
    const cpus = os.cpus();
    let active = 0, total = 0;
    for (const c of cpus) {
      const t = c.times;
      const sum = t.user + t.nice + t.sys + t.idle + t.irq;
      active += (sum - t.idle);
      total += sum;
    }
    const prev = this.prevCPU;
    this.prevCPU = { active, total };
    if (!prev || total <= prev.total) return 0;
    return ((active - prev.active) / (total - prev.total)) * 100;
  }

  update(sample, now) {
    const events = [];
    const idleSec = Number.isFinite(sample.idleSeconds) ? sample.idleSeconds : 0;
    this.lastIdleSeconds = idleSec;
    const dt = this.lastSampleTime !== null ? Math.max(0, Math.min(15, now - this.lastSampleTime)) : 0;
    this.lastSampleTime = now;

    // 1) Battery plug-in & low battery
    if (typeof sample.isOnAC === 'boolean' && typeof sample.batteryPercent === 'number') {
      const pct = sample.batteryPercent;
      const onAC = sample.isOnAC;
      if (this.prevOnAC !== null && !this.prevOnAC && onAC) {
        events.push({ type: 'pluggedIn', percent: pct });
        this.warnedLowBattery = false;
      }
      if (onAC || pct > 25) {
        this.warnedLowBattery = false;
      } else if (!onAC && pct <= 20 && !this.warnedLowBattery) {
        this.warnedLowBattery = true;
        events.push({ type: 'lowBattery', percent: pct });
      }
      this.prevOnAC = onAC;
    }

    // 2) Sustained high CPU (>= 78% for >= 10s, 5-min cooldown)
    if (sample.cpuPercent >= 78) {
      if (this.highCPUSince === null) this.highCPUSince = now;
      if (now - this.highCPUSince >= 10 && now - this.lastHighCPUEvent >= 300) {
        this.lastHighCPUEvent = now;
        this.highCPUSince = null;
        events.push({ type: 'highCPU', percent: Math.round(sample.cpuPercent) });
      }
    } else {
      this.highCPUSince = null;
    }

    // 3) Sedentary continuous work tracker (5 min idle resets, remind every 45 min)
    if (idleSec >= 300) {
      this.activeWorkSeconds = 0;
      this.nextSedentaryThreshold = 45 * 60;
    } else if (idleSec < 120) {
      this.activeWorkSeconds += dt;
      if (this.activeWorkSeconds >= this.nextSedentaryThreshold) {
        const mins = Math.round(this.activeWorkSeconds / 60);
        this.nextSedentaryThreshold += 45 * 60;
        events.push({ type: 'sedentaryBreak', minutes: mins });
      }
    }

    return events;
  }
}

// MARK: - Window Top-Bar Docking Math (Windows Top-Left Coordinate System!)

const WindowDockMonitor = {
  // Pet window includes 52px bubble headroom at top; feet sit near bottom minus ~8% of body height
  footOffsetFromBottom(petHeight) {
    const bodyH = Math.max(80, petHeight - 52);
    return Math.round(bodyH * 0.075);
  },

  // Top-left Y of pet window so her shoes kiss win.y (top bar of the window)
  perchOriginY(winBounds, petHeight) {
    return Math.round(winBounds.y - petHeight + this.footOffsetFromBottom(petHeight));
  },

  hasHeadroom(winBounds, petHeight, workAreas) {
    const bodyH = Math.max(80, petHeight - 52);
    const perchY = this.perchOriginY(winBounds, petHeight);
    const bodyTopY = perchY + 52;
    const probeX = winBounds.x + winBounds.width / 2;
    const probeY = winBounds.y + 6;
    const area = workAreas.find(a =>
      probeX >= a.x && probeX <= a.x + a.width && probeY >= a.y && probeY <= a.y + a.height
    ) || workAreas[0];
    if (!area) return false;
    // Require at least 72% of pet body below top edge of display workArea
    return (bodyTopY + bodyH * 0.28) >= area.y;
  },

  findSnapCandidate(petBounds, windows, workAreas, snapTolerance = 44) {
    const petFootY = petBounds.y + petBounds.height - this.footOffsetFromBottom(petBounds.height);
    const petMidX = petBounds.x + petBounds.width / 2;

    for (let i = 0; i < windows.length; i++) {
      const w = windows[i];
      if (petMidX < w.x - 18 || petMidX > w.x + w.width + 18) continue;
      if (Math.abs(petFootY - w.y) > snapTolerance) continue;
      if (!this.hasHeadroom(w, petBounds.height, workAreas)) continue;

      const px = Math.max(w.x + 12, Math.min(w.x + w.width - 12, petMidX));
      const py = w.y + 8;
      const occluded = windows.slice(0, i).some(above =>
        px >= above.x && px <= above.x + above.width && py >= above.y && py <= above.y + above.height
      );
      if (occluded) continue;
      return w;
    }
    return null;
  },

  findFrontmostDockable(petSize, windows, workAreas) {
    for (let i = 0; i < windows.length; i++) {
      const w = windows[i];
      if (w.width < petSize.width * 0.92) continue;
      if (!this.hasHeadroom(w, petSize.height, workAreas)) continue;
      const px = w.x + w.width / 2;
      const py = w.y + 8;
      const occluded = windows.slice(0, i).some(above =>
        px >= above.x && px <= above.x + above.width && py >= above.y && py <= above.y + above.height
      );
      if (!occluded) return w;
    }
    return null;
  },

  refresh(hwnd, petBounds, windows, workAreas) {
    const idx = windows.findIndex(w => w.hwnd === hwnd);
    if (idx < 0) return null;
    const w = windows[idx];
    if (!this.hasHeadroom(w, petBounds.height, workAreas)) return null;
    const px = Math.max(w.x + 12, Math.min(w.x + w.width - 12, petBounds.x + petBounds.width / 2));
    const py = w.y + 8;
    const occluded = windows.slice(0, idx).some(above =>
      px >= above.x && px <= above.x + above.width && py >= above.y && py <= above.y + above.height
    );
    return occluded ? null : w;
  },
};

// MARK: - Persistent Native Windows PowerShell Sensor Worker (Zero C++ addons, Win10/11 built-in!)

const PS_WORKER_SCRIPT = `
$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

public class PawWin32 {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextLength(IntPtr hWnd);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out RECT pvAttribute, int cbAttribute);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out int pvAttribute, int cbAttribute);

    public static string ListWindowsJson(int selfPid) {
        var sb = new StringBuilder();
        sb.Append("[");
        bool first = true;
        EnumWindows((hWnd, lParam) => {
            if (!IsWindowVisible(hWnd) || IsIconic(hWnd)) return true;
            int cloaked = 0;
            try { DwmGetWindowAttribute(hWnd, 14, out cloaked, 4); } catch {}
            if (cloaked != 0) return true;

            int exStyle = GetWindowLong(hWnd, -20);
            if ((exStyle & 0x00000080) != 0) return true; // WS_EX_TOOLWINDOW
            if (GetWindowTextLength(hWnd) <= 0) return true;

            uint pid = 0;
            GetWindowThreadProcessId(hWnd, out pid);
            if (pid == 0 || (int)pid == selfPid) return true;

            RECT r;
            if (DwmGetWindowAttribute(hWnd, 9, out r, Marshal.SizeOf(typeof(RECT))) != 0) {
                if (!GetWindowRect(hWnd, out r)) return true;
            }
            int w = r.Right - r.Left;
            int h = r.Bottom - r.Top;
            if (w < 220 || h < 120) return true;

            string owner = "窗口";
            try {
                var proc = Process.GetProcessById((int)pid);
                if (!string.IsNullOrEmpty(proc.ProcessName)) owner = proc.ProcessName;
            } catch {}
            if (owner == "ApplicationFrameHost" || owner == "TextInputHost" || owner == "SearchHost" || owner == "ShellExperienceHost" || owner == "PawPet") return true;

            if (!first) sb.Append(",");
            first = false;
            string safeOwner = owner.Replace("\\\\", "\\\\\\\\").Replace("\\"", "\\\\\\"");
            sb.AppendFormat("{{\\"hwnd\\":\\"{0}\\",\\"owner\\":\\"{1}\\",\\"x\\":{2},\\"y\\":{3},\\"width\\":{4},\\"height\\":{5}}}",
                hWnd.ToInt64(), safeOwner, r.Left, r.Top, w, h);
            return true;
        }, IntPtr.Zero);
        sb.Append("]");
        return sb.ToString();
    }
}
"@

$mediaMgr = $null
try {
    [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime] | Out-Null
    $asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.IsGenericMethod })[0]
    $op = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()
    $task = $asTask.MakeGenericMethod([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]).Invoke($null, @($op))
    if ($task.Wait(2000)) { $mediaMgr = $task.Result }
} catch {}

while ($null -ne ($line = [Console]::ReadLine())) {
    $cmd = $line.Trim()
    if ($cmd -eq 'quit') { break }
    try {
        if ($cmd.StartsWith('windows ')) {
            $spid = [int]($cmd.Substring(8))
            [Console]::WriteLine([PawWin32]::ListWindowsJson($spid))
        } elseif ($cmd -eq 'battery') {
            $ps = [System.Windows.Forms.SystemInformation]::PowerStatus
            $hasBat = ($ps.BatteryChargeStatus -band [System.Windows.Forms.BatteryChargeStatus]::NoSystemBattery) -eq 0
            if ($hasBat -and $ps.BatteryLifePercent -le 1.0) {
                $pct = [int][Math]::Round($ps.BatteryLifePercent * 100)
                $ac = if ($ps.PowerLineStatus -eq [System.Windows.Forms.PowerLineStatus]::Online) { 'true' } else { 'false' }
                [Console]::WriteLine("{""percent"":$pct,""onAC"":$ac}")
            } else {
                [Console]::WriteLine("{""percent"":null,""onAC"":null}")
            }
        } elseif ($cmd -eq 'media') {
            if ($null -ne $mediaMgr) {
                $arr = @()
                foreach ($s in $mediaMgr.GetSessions()) {
                    $info = $s.GetPlaybackInfo()
                    $playing = ($null -ne $info -and $info.PlaybackStatus -eq [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus]::Playing)
                    $aid = ($s.SourceAppUserModelId -replace '\\\\', '\\\\\\\\' -replace '"', '\\"')
                    $pStr = if ($playing) { 'true' } else { 'false' }
                    $arr += "{""appId"":""$aid"",""isPlaying"":$pStr,""isMicActive"":false}"
                }
                [Console]::WriteLine("[" + ($arr -join ",") + "]")
            } else {
                [Console]::WriteLine("[]")
            }
        } else {
            [Console]::WriteLine("null")
        }
    } catch {
        [Console]::WriteLine("null")
    }
}
`;

class WindowsSensorBridge {
  constructor() {
    this.proc = null;
    this.queue = [];
    this.buf = '';
    this.ready = false;
  }

  start() {
    if (process.platform !== 'win32' || this.proc) return;
    try {
      this.proc = spawn('powershell.exe', [
        '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', PS_WORKER_SCRIPT,
      ], { windowsHide: true, stdio: ['pipe', 'pipe', 'ignore'] });

      this.ready = true;
      this.proc.stdout.setEncoding('utf8');
      this.proc.stdout.on('data', (chunk) => {
        this.buf += chunk;
        let nl;
        while ((nl = this.buf.indexOf('\n')) >= 0) {
          const line = this.buf.slice(0, nl).trim();
          this.buf = this.buf.slice(nl + 1);
          const pending = this.queue.shift();
          if (pending) {
            clearTimeout(pending.timer);
            try { pending.resolve(JSON.parse(line)); } catch (_) { pending.resolve(null); }
          }
        }
      });
      this.proc.on('exit', () => {
        this.ready = false;
        this.proc = null;
        while (this.queue.length) {
          const p = this.queue.shift();
          clearTimeout(p.timer);
          p.resolve(null);
        }
      });
    } catch (_) {
      this.ready = false;
      this.proc = null;
    }
  }

  request(cmd, timeoutMs = 1500) {
    if (!this.ready || !this.proc || !this.proc.stdin.writable) return Promise.resolve(null);
    return new Promise((resolve) => {
      const entry = { resolve, timer: null };
      entry.timer = setTimeout(() => {
        const idx = this.queue.indexOf(entry);
        if (idx >= 0) this.queue.splice(idx, 1);
        resolve(null);
      }, timeoutMs);
      this.queue.push(entry);
      try {
        this.proc.stdin.write(cmd + '\n');
      } catch (_) {
        clearTimeout(entry.timer);
        const idx = this.queue.indexOf(entry);
        if (idx >= 0) this.queue.splice(idx, 1);
        resolve(null);
      }
    });
  }

  async listWindows(selfPid) {
    const res = await this.request(`windows ${selfPid}`, 1200);
    return Array.isArray(res) ? res : [];
  }

  async readBattery() {
    const res = await this.request('battery', 1200);
    return (res && typeof res === 'object') ? res : { percent: null, onAC: null };
  }

  async readMediaSessions() {
    const res = await this.request('media', 1200);
    return Array.isArray(res) ? res : [];
  }

  stop() {
    if (!this.proc) return;
    try { this.proc.stdin.write('quit\n'); } catch (_) {}
    try { this.proc.kill(); } catch (_) {}
    this.proc = null;
    this.ready = false;
  }
}

module.exports = {
  MusicMonitor,
  SystemStatusMonitor,
  WindowDockMonitor,
  WindowsSensorBridge,
};
