import AppKit
import CoreAudio
import CoreGraphics
import Foundation
import IOKit.ps

// MARK: - Music & Audio Playback Monitor (CoreAudio Process List — zero permissions!)

struct AudioProcessSample: Equatable {
    let bundleID: String
    let isOutputRunning: Bool
    let isInputRunning: Bool
}

struct MusicState: Equatable {
    let isPlaying: Bool
    let appName: String?
}

struct MusicMonitor {
    private var playingSince: TimeInterval?
    private var silentSince: TimeInterval?
    private(set) var confirmedPlaying = false
    private(set) var currentAppName: String?

    private static let musicBundleNames: [(prefix: String, label: String)] = [
        ("com.apple.Music", "Apple Music"),
        ("com.spotify.client", "Spotify"),
        ("com.tencent.QQMusicMac", "QQ 音乐"),
        ("com.netease.163music", "网易云音乐"),
        ("com.kugou.mac", "酷狗音乐"),
        ("com.kuwo", "酷我音乐"),
        ("com.luna.music", "汽水音乐"),
        ("com.soda.music", "汽水音乐"),
        ("com.bytedance.music", "汽水音乐"),
        ("com.apple.podcasts", "播客"),
        ("com.apple.TV", "Apple TV"),
        ("com.colliderli.iina", "IINA"),
        ("org.videolan.vlc", "VLC"),
        ("com.r3playx", "YesPlayMusic"),
        ("com.yesplaymusic", "YesPlayMusic"),
        ("com.listen1", "Listen 1"),
        ("sh.cider", "Cider"),
        ("com.tidal.desktop", "TIDAL"),
        ("com.audirvana", "Audirvana"),
        ("com.roon.Roon", "Roon"),
        ("com.bilibili", "哔哩哔哩"),
        ("tv.danmaku", "哔哩哔哩"),
    ]

    private static let browserBundleNames: [(prefix: String, label: String)] = [
        ("com.google.Chrome", "Chrome"),
        ("com.apple.Safari", "Safari"),
        ("company.thebrowser.Browser", "Arc"),
        ("company.thebrowser.dia", "Dia"),
        ("com.microsoft.edgemac", "Edge"),
        ("org.mozilla.firefox", "Firefox"),
        ("com.brave.Browser", "Brave"),
        ("com.operasoftware.Opera", "Opera"),
        ("com.vivaldi.Vivaldi", "Vivaldi"),
        ("com.kagi.kagimacOS", "Orion"),
        ("app.zen-browser.zen", "Zen"),
        ("ai.perplexity.comet", "Comet"),
    ]

    private static let excludedBundleSubstrings: [String] = [
        "wework", "xinwechat", "wechat", "tencent.meeting", "wemeet",
        "zoom", "teams", "facetime", "lark", "feishu", "dingtalk",
        "slack", "discord", "skype", "webex", "pawpet",
        "systemsound", "loginwindow", "siri", "voicememos",
    ]

    static func classify(processes: [AudioProcessSample]) -> (active: Bool, appName: String?) {
        // If microphone input is active anywhere, user is likely on a call / meeting / dictating -> stay quiet!
        if processes.contains(where: { $0.isInputRunning }) {
            return (false, nil)
        }
        var browserMatch: String?
        for proc in processes where proc.isOutputRunning {
            let bid = proc.bundleID
            guard !bid.isEmpty else { continue }
            let lower = bid.lowercased()
            if excludedBundleSubstrings.contains(where: { lower.contains($0) }) { continue }

            if let hit = musicBundleNames.first(where: { lower.hasPrefix($0.prefix.lowercased()) }) {
                return (true, hit.label)
            }
            if browserMatch == nil,
               let hit = browserBundleNames.first(where: { lower.hasPrefix($0.prefix.lowercased()) }) {
                browserMatch = hit.label
            }
        }
        if let b = browserMatch {
            return (true, b)
        }
        return (false, nil)
    }

    static func sampleSystemProcesses() -> [AudioProcessSample] {
        var listAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &listAddr, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objects = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &listAddr, 0, nil, &size, &objects) == noErr else {
            return []
        }

        var out = [AudioProcessSample]()
        out.reserveCapacity(count)
        for obj in objects {
            var outRun: UInt32 = 0
            var inRun: UInt32 = 0
            var u32Size = UInt32(MemoryLayout<UInt32>.size)
            var outAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var inAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningInput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectGetPropertyData(obj, &outAddr, 0, nil, &u32Size, &outRun)
            u32Size = UInt32(MemoryLayout<UInt32>.size)
            AudioObjectGetPropertyData(obj, &inAddr, 0, nil, &u32Size, &inRun)
            guard outRun != 0 || inRun != 0 else { continue }

            var cfStr: Unmanaged<CFString>?
            var strSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var bidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let st = AudioObjectGetPropertyData(obj, &bidAddr, 0, nil, &strSize, &cfStr)
            let bid = (st == noErr) ? ((cfStr?.takeRetainedValue() as String?) ?? "") : ""
            out.append(AudioProcessSample(bundleID: bid, isOutputRunning: outRun != 0, isInputRunning: inRun != 0))
        }
        return out
    }

    mutating func update(processes: [AudioProcessSample], now: TimeInterval) -> MusicState {
        let result = Self.classify(processes: processes)
        if result.active {
            silentSince = nil
            currentAppName = result.appName
            if playingSince == nil { playingSince = now }
            if !confirmedPlaying, let start = playingSince, now - start >= 2.0 {
                confirmedPlaying = true
            }
        } else {
            playingSince = nil
            if confirmedPlaying {
                if silentSince == nil { silentSince = now }
                if let start = silentSince, now - start >= 3.0 {
                    confirmedPlaying = false
                    currentAppName = nil
                    silentSince = nil
                }
            }
        }
        return MusicState(isPlaying: confirmedPlaying, appName: confirmedPlaying ? currentAppName : nil)
    }

    mutating func poll(now: TimeInterval) -> MusicState {
        update(processes: Self.sampleSystemProcesses(), now: now)
    }
}

// MARK: - Mac Status & Sedentary Monitor (Battery, CPU, Continuous Work Time)

enum MacStatusEvent: Equatable {
    case pluggedIn(percent: Int)
    case lowBattery(percent: Int)
    case highCPU(percent: Int)
    case sedentaryBreak(minutes: Int)
}

struct MacStatusSample: Equatable {
    let batteryPercent: Int?
    let isOnAC: Bool?
    let cpuPercent: Double
    let hidIdleSeconds: TimeInterval
}

struct MacStatusMonitor {
    private var prevCPUTicks: (user: UInt64, sys: UInt64, idle: UInt64, nice: UInt64)?
    private var lastSampleTime: TimeInterval?

    private var prevOnAC: Bool?
    private var warnedLowBattery = false
    private var highCPUSince: TimeInterval?
    private var lastHighCPUEvent: TimeInterval = -9999

    private(set) var activeWorkSeconds: TimeInterval = 0
    private(set) var lastHIDIdleSeconds: TimeInterval = 0
    private var nextSedentaryThreshold: TimeInterval = 45 * 60

    mutating func poll(now: TimeInterval) -> [MacStatusEvent] {
        let bat = Self.readBattery()
        let sample = MacStatusSample(
            batteryPercent: bat.percent,
            isOnAC: bat.onAC,
            cpuPercent: readCPUPercent(),
            hidIdleSeconds: Self.readHIDIdleSeconds()
        )
        return update(sample: sample, now: now)
    }

    mutating func update(sample: MacStatusSample, now: TimeInterval) -> [MacStatusEvent] {
        var events = [MacStatusEvent]()
        lastHIDIdleSeconds = sample.hidIdleSeconds
        let dt = lastSampleTime.map { max(0, min(15, now - $0)) } ?? 0
        lastSampleTime = now

        // 1) Battery plug-in & low battery
        if let onAC = sample.isOnAC, let pct = sample.batteryPercent {
            if let wasAC = prevOnAC, !wasAC && onAC {
                events.append(.pluggedIn(percent: pct))
                warnedLowBattery = false
            }
            if onAC || pct > 25 {
                warnedLowBattery = false
            } else if !onAC && pct <= 20 && !warnedLowBattery {
                warnedLowBattery = true
                events.append(.lowBattery(percent: pct))
            }
            prevOnAC = onAC
        }

        // 2) Sustained high CPU (>= 78% for >= 10s, 5-min cooldown)
        if sample.cpuPercent >= 78.0 {
            if highCPUSince == nil { highCPUSince = now }
            if let start = highCPUSince, now - start >= 10.0, now - lastHighCPUEvent >= 300.0 {
                lastHighCPUEvent = now
                highCPUSince = nil
                events.append(.highCPU(percent: Int(sample.cpuPercent.rounded())))
            }
        } else {
            highCPUSince = nil
        }

        // 3) Sedentary continuous work tracker (reset after 5 min idle, remind every 45 min active)
        if sample.hidIdleSeconds >= 300 {
            activeWorkSeconds = 0
            nextSedentaryThreshold = 45 * 60
        } else if sample.hidIdleSeconds < 120 {
            activeWorkSeconds += dt
            if activeWorkSeconds >= nextSedentaryThreshold {
                let mins = Int(round(activeWorkSeconds / 60.0))
                nextSedentaryThreshold += 45 * 60
                events.append(.sedentaryBreak(minutes: mins))
            }
        }

        return events
    }

    private mutating func readCPUPercent() -> Double {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let cur = (
            user: UInt64(info.cpu_ticks.0),
            sys: UInt64(info.cpu_ticks.1),
            idle: UInt64(info.cpu_ticks.2),
            nice: UInt64(info.cpu_ticks.3)
        )
        defer { prevCPUTicks = cur }
        guard let prev = prevCPUTicks else { return 0 }
        let du = cur.user &- prev.user
        let ds = cur.sys &- prev.sys
        let di = cur.idle &- prev.idle
        let dn = cur.nice &- prev.nice
        let total = du + ds + di + dn
        guard total > 0 else { return 0 }
        return Double(du + ds + dn) / Double(total) * 100.0
    }

    private static func readBattery() -> (percent: Int?, onAC: Bool?) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              let first = list.first,
              let desc = IOPSGetPowerSourceDescription(info, first)?.takeUnretainedValue() as? [String: Any],
              let cur = desc[kIOPSCurrentCapacityKey] as? Int else {
            return (nil, nil)
        }
        let maxCap = max(1, (desc[kIOPSMaxCapacityKey] as? Int) ?? 100)
        let pct = min(100, max(0, Int(round(Double(cur) / Double(maxCap) * 100.0))))
        let state = (desc[kIOPSPowerSourceStateKey] as? String) ?? ""
        let onAC = (state == (kIOPSACPowerValue as String)) || ((desc[kIOPSIsChargingKey] as? Bool) ?? false)
        return (pct, onAC)
    }

    private static func readHIDIdleSeconds() -> TimeInterval {
        guard let anyEvent = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEvent)
    }
}

// MARK: - Window Top-Bar Docking Monitor (Multi-Monitor Safe, Zero Permissions!)

struct DockedWindow: Equatable {
    let windowNumber: CGWindowID
    let ownerName: String
    let frame: CGRect // AppKit bottom-left coordinates
}

enum WindowDockMonitor {
    static let footInsetFraction: CGFloat = 0.072

    private static let ignoredOwners: Set<String> = [
        "Dock", "Window Server", "WindowServer", "Control Center", "ControlCenter",
        "Notification Center", "NotificationCenter", "SystemUIServer", "Spotlight",
        "PawPet", "PawPatch", "Wallpaper", "ScreenSaverEngine",
    ]

    // Convert CG top-left coordinates to AppKit bottom-left coordinates across multi-monitor setups.
    static func cgToAppKit(_ cgRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: cgRect.origin.x,
            y: primaryScreenHeight - (cgRect.origin.y + cgRect.size.height),
            width: cgRect.size.width,
            height: cgRect.size.height
        )
    }

    static func perchOriginY(for windowFrame: CGRect, petHeight: CGFloat) -> CGFloat {
        windowFrame.maxY - petHeight * footInsetFraction
    }

    static func hasHeadroom(for windowFrame: CGRect, petHeight: CGFloat, screenFrames: [CGRect]) -> Bool {
        let perchY = perchOriginY(for: windowFrame, petHeight: petHeight)
        let probe = CGPoint(x: windowFrame.midX, y: windowFrame.maxY - 4)
        let screen = screenFrames.first(where: { $0.contains(probe) })
            ?? screenFrames.max(by: {
                $0.intersection(windowFrame).width * $0.intersection(windowFrame).height
                    < $1.intersection(windowFrame).width * $1.intersection(windowFrame).height
            })
        guard let area = screen else { return false }
        // Require at least 72% of the pet body to stay below the top edge of that display's visible area!
        return perchY + petHeight * 0.72 <= area.maxY
    }

    static func visibleNormalWindows() -> [DockedWindow] {
        let primaryH = NSScreen.screens.first?.frame.height ?? 900
        let selfPID = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        var out = [DockedWindow]()
        for raw in list {
            guard let layer = raw[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = raw[kCGWindowOwnerPID as String] as? Int32, pid != selfPID,
                  let num = raw[kCGWindowNumber as String] as? UInt32,
                  let bDict = raw[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: bDict as CFDictionary) else { continue }
            if let alpha = raw[kCGWindowAlpha as String] as? Double, alpha < 0.05 { continue }
            let owner = (raw[kCGWindowOwnerName as String] as? String) ?? "窗口"
            if ignoredOwners.contains(owner) { continue }
            guard cgRect.width >= 220, cgRect.height >= 120 else { continue }
            let appKit = cgToAppKit(cgRect, primaryScreenHeight: primaryH)
            out.append(DockedWindow(windowNumber: CGWindowID(num), ownerName: owner, frame: appKit))
        }
        return out
    }

    static func findSnapCandidate(
        petFrame: CGRect,
        windows: [DockedWindow],
        screenVisibleFrames: [CGRect],
        snapTolerance: CGFloat = 42
    ) -> DockedWindow? {
        let petFootY = petFrame.minY + petFrame.height * footInsetFraction
        let petMidX = petFrame.midX

        // Windows are ordered front-to-back in CGWindowListCopyWindowInfo!
        for (idx, win) in windows.enumerated() {
            guard petMidX >= win.frame.minX - 18 && petMidX <= win.frame.maxX + 18 else { continue }
            guard abs(petFootY - win.frame.maxY) <= snapTolerance else { continue }
            guard hasHeadroom(for: win.frame, petHeight: petFrame.height, screenFrames: screenVisibleFrames) else { continue }

            // Check that no higher-Z window covers the title-bar point we want to sit on
            let perchPoint = CGPoint(x: max(win.frame.minX + 12, min(win.frame.maxX - 12, petMidX)),
                                     y: win.frame.maxY - 6)
            let occluded = windows[0..<idx].contains(where: { $0.frame.contains(perchPoint) })
            if occluded { continue }
            return win
        }
        return nil
    }

    static func findFrontmostDockable(
        petSize: CGSize,
        windows: [DockedWindow],
        screenVisibleFrames: [CGRect]
    ) -> DockedWindow? {
        for (idx, win) in windows.enumerated() {
            guard win.frame.width >= petSize.width * 0.95 else { continue }
            guard hasHeadroom(for: win.frame, petHeight: petSize.height, screenFrames: screenVisibleFrames) else { continue }
            let probe = CGPoint(x: win.frame.midX, y: win.frame.maxY - 6)
            let occluded = windows[0..<idx].contains(where: { $0.frame.contains(probe) })
            if !occluded { return win }
        }
        return nil
    }

    static func refresh(
        windowNumber: CGWindowID,
        petFrame: CGRect,
        windows: [DockedWindow],
        screenVisibleFrames: [CGRect]
    ) -> DockedWindow? {
        guard let idx = windows.firstIndex(where: { $0.windowNumber == windowNumber }) else { return nil }
        let win = windows[idx]
        guard hasHeadroom(for: win.frame, petHeight: petFrame.height, screenFrames: screenVisibleFrames) else { return nil }
        let perchPoint = CGPoint(x: max(win.frame.minX + 12, min(win.frame.maxX - 12, petFrame.midX)),
                                 y: win.frame.maxY - 6)
        let occluded = windows[0..<idx].contains(where: { $0.frame.contains(perchPoint) })
        return occluded ? nil : win
    }
}

// MARK: - Live Local Weather Monitor (wttr.in, zero API key, async)

enum WeatherKind: String, Equatable, Sendable {
    case clear
    case cloudy
    case rain
    case snow
    case wind
    case storm

    var label: String {
        switch self {
        case .clear:  return "晴"
        case .cloudy: return "多云"
        case .rain:   return "雨"
        case .snow:   return "雪"
        case .wind:   return "大风"
        case .storm:  return "雷雨"
        }
    }

    func plusClipIDs(isNight: Bool) -> [String] {
        switch self {
        case .snow:   return ["堆雪人", "打雪仗", "滑雪"]
        case .storm:  return ["被雨淋", "看恐怖片捂眼"]
        case .rain:   return ["被雨淋"]
        case .wind:   return ["被风吹跑帽子"]
        case .clear:  return isNight ? ["观星指认", "点许愿灯"] : ["被阳光晃眼", "放风筝", "吹泡泡"]
        case .cloudy: return isNight ? ["观星指认", "点许愿灯"] : ["放风筝", "吹泡泡"]
        }
    }
}

struct WeatherSnapshot: Equatable, Sendable {
    let city: String
    let tempC: Int
    let windKmph: Int
    let kind: WeatherKind
    let description: String

    var summaryLabel: String {
        "\(city) · \(kind.label) \(tempC)°C"
    }

    func bubbleText(isNight: Bool) -> String {
        switch kind {
        case .rain:   return "\(city) 正在下雨 (\(tempC)°C)，出门记得带伞呀~"
        case .storm:  return "\(city) 外面雷雨大作 (\(tempC)°C)，乖乖待在室内哦！"
        case .snow:   return "\(city) 下雪啦 (\(tempC)°C)！一起堆雪人打雪仗吧~"
        case .wind:   return "\(city) 外面风好大 (\(windKmph) km/h)，帽子都要吹跑啦~"
        case .clear:  return isNight ? "\(city) 今晚夜空晴朗 (\(tempC)°C)，一起看星星吧~"
                                     : "\(city) 今天大晴天 (\(tempC)°C)，阳光好晃眼呀~"
        case .cloudy: return "\(city) 今日多云 (\(tempC)°C)，挺适合窝着干活~"
        }
    }
}

enum WeatherMonitor {
    private static let snowCodes: Set<Int> = [179, 227, 230, 323, 326, 329, 332, 335, 338, 368, 371, 392, 395]
    private static let stormCodes: Set<Int> = [200, 386, 389]
    private static let rainCodes: Set<Int> = [176, 263, 266, 281, 284, 293, 296, 299, 302, 305, 308, 311, 314, 353, 356, 359, 362, 365]
    private static let clearCodes: Set<Int> = [113]

    static func classify(wwoCode: Int, windKmph: Int) -> WeatherKind {
        if snowCodes.contains(wwoCode) { return .snow }
        if stormCodes.contains(wwoCode) { return .storm }
        if rainCodes.contains(wwoCode) { return .rain }
        if windKmph >= 28 { return .wind }
        if clearCodes.contains(wwoCode) { return .clear }
        return .cloudy
    }

    static func parseWttrJSON(_ data: Data, fallbackCity: String = "") -> WeatherSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let curList = root["current_condition"] as? [[String: Any]],
              let cur = curList.first else { return nil }
        let code = Int((cur["weatherCode"] as? String) ?? "") ?? 116
        let tempC = Int((cur["temp_C"] as? String) ?? "") ?? 20
        let wind = Int((cur["windspeedKmph"] as? String) ?? "") ?? 0
        let desc = ((cur["weatherDesc"] as? [[String: Any]])?.first?["value"] as? String) ?? ""

        var city = fallbackCity.trimmingCharacters(in: .whitespacesAndNewlines)
        if city.isEmpty,
           let areaList = root["nearest_area"] as? [[String: Any]],
           let area = areaList.first,
           let names = area["areaName"] as? [[String: Any]],
           let val = names.first?["value"] as? String, !val.isEmpty {
            city = val
        }
        if city.isEmpty { city = "当前城市" }
        return WeatherSnapshot(
            city: city, tempC: tempC, windKmph: wind,
            kind: classify(wwoCode: code, windKmph: wind), description: desc
        )
    }

    static func requestURL(for city: String) -> URL? {
        let trimmed = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        guard !encoded.isEmpty else { return nil }
        return URL(string: "https://wttr.in/\(encoded)?format=j1")
    }

    static func fetch(city: String, completion: @escaping @Sendable (WeatherSnapshot?) -> Void) {
        let trimmed = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = requestURL(for: trimmed) else { completion(nil); return }

        var req = URLRequest(url: url, timeoutInterval: 8.0)
        req.setValue("curl/8.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data else { completion(nil); return }
            completion(parseWttrJSON(data, fallbackCity: trimmed))
        }.resume()
    }
}

// MARK: - Dropped File Classifier (Read-only playful reaction, never modifies files!)

enum DroppedItemKind: Equatable {
    case code
    case image
    case media
    case bigOrDoc
    case other
}

struct DroppedItemInfo: Equatable {
    let displayName: String
    let kind: DroppedItemKind
    let sizeBytes: Int64

    static func inspect(url: URL) -> DroppedItemInfo {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        let bytes = Int64(vals?.fileSize ?? 0)
        let kind = classify(ext: ext, sizeBytes: bytes)
        return DroppedItemInfo(displayName: name, kind: kind, sizeBytes: bytes)
    }

    static func classify(ext: String, sizeBytes: Int64) -> DroppedItemKind {
        let codeExts: Set<String> = [
            "swift", "py", "ts", "tsx", "js", "jsx", "rs", "go", "c", "cpp", "cc", "h", "hpp",
            "java", "kt", "rb", "sh", "zsh", "sql", "json", "yaml", "yml", "toml", "md", "html", "css", "vue"
        ]
        let imgExts: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "heic", "svg", "bmp", "tiff", "psd", "fig"]
        let mediaExts: Set<String> = ["mp3", "wav", "flac", "m4a", "aac", "ogg", "mp4", "mov", "mkv", "webm", "avi"]
        let docExts: Set<String> = ["pdf", "doc", "docx", "ppt", "pptx", "xls", "xlsx", "zip", "dmg", "tar", "gz", "7z", "rar"]

        if codeExts.contains(ext) { return .code }
        if imgExts.contains(ext) { return .image }
        if mediaExts.contains(ext) { return .media }
        if sizeBytes >= 20 * 1024 * 1024 || docExts.contains(ext) { return .bigOrDoc }
        return .other
    }

    var formattedSize: String {
        if sizeBytes >= 1024 * 1024 * 1024 {
            return String(format: "%.1f GB", Double(sizeBytes) / 1073741824.0)
        } else if sizeBytes >= 1024 * 1024 {
            return String(format: "%.1f MB", Double(sizeBytes) / 1048576.0)
        } else if sizeBytes >= 1024 {
            return String(format: "%.0f KB", Double(sizeBytes) / 1024.0)
        }
        return "\(max(0, sizeBytes)) B"
    }
}

// MARK: - Hourly & Half-Hourly Chime Monitor (:00 & :30)

struct ChimeEvent: Equatable {
    let hour: Int
    let minute: Int

    var isOnTheHour: Bool { minute == 0 }

    var formattedTime: String {
        String(format: "%02d:%02d", hour, minute)
    }

    var bubbleText: String {
        let t = formattedTime
        switch (hour, minute) {
        case (8, 0), (8, 30), (9, 0), (9, 30):
            return "🔔 叮当！\(t) 啦，早安打工人，今天也要元气满满~"
        case (12, 0):
            return "🔔 叮当！12:00 整点报时，干饭时间到啦~"
        case (12, 30):
            return "🔔 12:30 半点报时！吃饱喝足午休一会儿吧~"
        case (14, 0), (14, 30), (15, 0), (15, 30):
            return "🔔 \(t) 报时~ 喝口水提提神，下午继续加油！"
        case (18, 0):
            return "🔔 叮当！18:00 整点啦，准备下班干饭咯~"
        case (18, 30):
            return "🔔 18:30 半点报时！晚饭吃点好吃的吧~"
        case (22, 0), (22, 30):
            return "🔔 \(t) 啦，忙完早点洗漱放松哦~"
        case (23, _), (0...5, _):
            return "🔔 \(t) 啦，夜深了早点睡觉护肝哦…"
        default:
            return isOnTheHour ? "🔔 叮当！现在是 \(t) 整点报时~" : "🔔 叮当！现在是 \(t) 半点报时~"
        }
    }
}

struct ChimeMonitor {
    private var lastSlotKey: String?

    init(now: Date = Date(), calendar: Calendar = .current) {
        // Avoid firing an immediate chime if launched in the first 15s of :00 or :30
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        if let m = c.minute, m == 0 || m == 30 {
            lastSlotKey = Self.slotKey(c)
        }
    }

    mutating func poll(now: Date = Date(), calendar: Calendar = .current) -> ChimeEvent? {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        guard let hour = c.hour, let minute = c.minute, let second = c.second else { return nil }
        guard (minute == 0 || minute == 30) && second <= 15 else { return nil }
        let key = Self.slotKey(c)
        guard key != lastSlotKey else { return nil }
        lastSlotKey = key
        return ChimeEvent(hour: hour, minute: minute)
    }

    private static func slotKey(_ c: DateComponents) -> String {
        "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0) \(c.hour ?? 0):\(c.minute ?? 0)"
    }
}

// MARK: - Screen-Edge Peeking Dock (Multi-Monitor Outer-Edge Aware!)

enum ScreenEdge: String, Equatable {
    case left
    case right
}

struct EdgePeekTarget: Equatable {
    let edge: ScreenEdge
    let visibleArea: CGRect
}

enum ScreenEdgeDock {
    static func detectCandidate(
        petFrame: CGRect,
        screenFrames: [CGRect],
        visibleFrames: [CGRect],
        tolerance: CGFloat = 28
    ) -> EdgePeekTarget? {
        guard screenFrames.count == visibleFrames.count, !screenFrames.isEmpty else { return nil }
        let center = CGPoint(x: petFrame.midX, y: petFrame.midY)
        let idx = screenFrames.firstIndex(where: { $0.contains(center) })
            ?? visibleFrames.indices.max(by: {
                let a = visibleFrames[$0].intersection(petFrame)
                let b = visibleFrames[$1].intersection(petFrame)
                return (a.isNull ? 0 : a.width * a.height) < (b.isNull ? 0 : b.width * b.height)
            })
        guard let i = idx else { return nil }
        let full = screenFrames[i]
        let vis = visibleFrames[i]

        // Only allow peeking on OUTER screen edges (no neighboring display directly across that seam!)
        let leftIsOuter = !screenFrames.enumerated().contains(where: {
            $0.offset != i && $0.element.contains(CGPoint(x: full.minX - 10, y: center.y))
        })
        let rightIsOuter = !screenFrames.enumerated().contains(where: {
            $0.offset != i && $0.element.contains(CGPoint(x: full.maxX + 10, y: center.y))
        })

        // Trigger when dragged so the character's side reaches the screen edge
        let bodyMargin = petFrame.width * 0.16
        if leftIsOuter && (petFrame.minX + bodyMargin) <= vis.minX + tolerance {
            return EdgePeekTarget(edge: .left, visibleArea: vis)
        }
        if rightIsOuter && (petFrame.maxX - bodyMargin) >= vis.maxX - tolerance {
            return EdgePeekTarget(edge: .right, visibleArea: vis)
        }
        return nil
    }

    static func peekingOriginX(for edge: ScreenEdge, area: CGRect, petWidth: CGFloat, hovered: Bool) -> CGFloat {
        // Tuck ~46% of canvas off-edge so half her face & eyes peek out; slide out +13% on mouse hover!
        let hoverShift = hovered ? petWidth * 0.13 : 0
        switch edge {
        case .left:
            return round(area.minX - petWidth * 0.45 + hoverShift)
        case .right:
            return round(area.maxX - petWidth * 0.55 - hoverShift)
        }
    }

    static func popOutOriginX(for edge: ScreenEdge, area: CGRect, petWidth: CGFloat) -> CGFloat {
        switch edge {
        case .left:  return round(area.minX + 18)
        case .right: return round(area.maxX - petWidth - 18)
        }
    }
}

