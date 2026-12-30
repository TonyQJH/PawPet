import AppKit
import CoreGraphics
import ImageIO

enum PetAction: String, CaseIterable {
    case idle
    case walkRight
    case walkLeft
    case wave        // head_pat / wave
    case jump        // poke / jump
    case fail        // error / sad
    case wait        // waiting / sleepy
    case work        // working (keyboard + tools)
    case review      // working_command (notes/files)

    // Original DSH 大肥鱼 expressive actions
    case thinking    // 思考冒泡（问号 + 彩色泡泡）
    case eatToken    // 吃 Token
    case bubbles     // 吹泡泡 (tail)
    case celebrate   // 雀跃庆祝 (success)
    case stretch     // 超大伸懒腰 (idle_stretch)
    case yawn        // 哈欠连天 (idle_yawn)

    var codexRow: Int? {
        switch self {
        case .idle: return 0
        case .walkRight: return 1
        case .walkLeft: return 2
        case .wave: return 3
        case .jump: return 4
        case .fail: return 5
        case .wait: return 6
        case .work: return 7
        case .review: return 8
        default: return nil
        }
    }

    var codexFallback: PetAction {
        switch self {
        case .idle, .walkRight, .walkLeft, .wave, .jump, .fail, .wait, .work, .review:
            return self
        case .thinking: return .work
        case .eatToken, .bubbles, .celebrate, .stretch: return .jump
        case .yawn: return .wait
        }
    }

    var dshClipID: String {
        switch self {
        case .idle: return "idle"
        case .walkRight, .walkLeft: return "idle"
        case .wave: return "head_pat"
        case .jump: return "poke"
        case .fail: return "error"
        case .wait: return "waiting"
        case .work: return "working"
        case .review: return "working_command"
        case .thinking: return "thinking"
        case .eatToken: return "eat_token"
        case .bubbles: return "tail"
        case .celebrate: return "success"
        case .stretch: return "idle_stretch"
        case .yawn: return "idle_yawn"
        }
    }

    var maxCodexFrames: Int {
        switch self {
        case .idle, .wait, .work, .review: return 6
        case .walkRight, .walkLeft, .fail: return 8
        case .wave: return 4
        case .jump: return 5
        default: return 6
        }
    }

    var defaultFPS: Double {
        switch self {
        case .idle: return 6.0
        case .walkRight, .walkLeft: return 9.0
        case .wave: return 7.5
        case .jump: return 9.0
        case .fail: return 6.5
        case .wait: return 4.5
        case .work: return 6.0
        case .review: return 6.0
        default: return 24.0
        }
    }
}

struct PetFrame: @unchecked Sendable {
    let image: CGImage
    let contentsRect: CGRect
    let pixelWidth: Int
    let pixelHeight: Int
}

struct PetClip: @unchecked Sendable {
    let frames: [PetFrame]
    let durations: [TimeInterval]

    var isEmpty: Bool { frames.isEmpty }
}

struct PlusClip: Equatable, Sendable {
    let id: String
    let category: String
    let url: URL
    let duration: TimeInterval
}

struct PetEntry: Equatable {
    enum Kind: Equatable {
        case frameSequence(URL)      // DSH original 412×344 @ 24fps + optional 167 HEVC-with-Alpha .mov plus pack
        case spritesheet(URL, version: Int)
        case pawskin(URL)
    }

    let id: String
    let displayName: String
    let description: String
    let kind: Kind
    var isPixelArt: Bool = false

    var isFrameSequence: Bool {
        if case .frameSequence = kind { return true }
        return false
    }

    var seriesGroup: String {
        let lower = (id + " " + displayName).lowercased()
        if lower.contains("dafeiyu") || lower.contains("大肥鱼") || lower.contains("deepseek") { return "大肥鱼" }
        if lower.contains("chiikawa") || lower.contains("hachiware") || lower.contains("吉伊") || lower.contains("小八") { return "吉伊卡哇" }
        if lower.contains("phrolova") || lower.contains("nuonuo") || lower.contains("弗洛洛") || lower.contains("糯糯") { return "鸣潮" }
        if lower.contains("hunyuan") || lower.contains("混元") { return "混元娘" }
        if ["chatgpt", "gpt", "龙妈", "claude", "gemini", "grok", "mistral", "meta", "muse", "llama"]
            .contains(where: { lower.contains($0) }) { return "海外 AI 娘" }
        if ["qwen", "千问", "kimi", "doubao", "豆包", "glm", "智谱", "ernie", "文心", "minimax", "mimo"]
            .contains(where: { lower.contains($0) }) { return "国产 AI 娘" }
        return "其他宠物"
    }
}

private struct DSHManifest: Decodable, Sendable {
    struct ClipMeta: Decodable, Sendable {
        let frames: [String]
        let loop: Bool?
        let fps: Double?
    }
    let characterId: String?
    let clips: [String: ClipMeta]
}

private struct PlusManifest: Decodable, Sendable {
    struct ActionMeta: Decodable, Sendable {
        let id: String
        let category: String?
        let file: String
        let durationMs: Int?
    }
    let actions: [ActionMeta]
}

// Unified player data: streaming 8-frame ring buffer for HD WebP sequences +
// native HEVC-with-Alpha .mov plus clips (167 actions incl. 走路.mov) + Codex UV spritesheets.
final class PetSheet: @unchecked Sendable {
    let entry: PetEntry
    let plusClips: [PlusClip]
    let plusByID: [String: PlusClip]
    let walkMovURL: URL?

    private var staticClips: [PetAction: PetClip]
    private let seqPetDir: URL?
    private let seqClips: [String: [URL]]
    private let lock = NSLock()
    private var activeSeqClipID: String?
    private var frameRing: [Int: PetFrame] = [:]
    private var inFlightIndices = Set<Int>()
    private let prefetchAhead = 8
    private static let decodeQueue = DispatchQueue(label: "io.github.jinhuqi.pawpet.stream",
                                                   qos: .userInitiated, attributes: .concurrent)
    private static let fullUV = CGRect(x: 0, y: 0, width: 1, height: 1)

    // True only when the pet actually has a distinct walking animation (never slide a static pose!)
    var hasRealWalkAnimation: Bool {
        if walkMovURL != nil { return true }
        if case .spritesheet = entry.kind { return true }
        return false
    }

    var hasSnackFeeding: Bool {
        entry.isFrameSequence || !plusClips.isEmpty
    }

    init(entry: PetEntry, clips: [PetAction: PetClip]) {
        self.entry = entry
        self.staticClips = clips
        self.seqPetDir = nil
        self.seqClips = [:]
        self.plusClips = []
        self.plusByID = [:]
        self.walkMovURL = nil
    }

    fileprivate init(entry: PetEntry, seqPetDir: URL, seqClips: [String: [URL]], plusClips: [PlusClip]) {
        self.entry = entry
        self.staticClips = [:]
        self.seqPetDir = seqPetDir
        self.seqClips = seqClips
        self.plusClips = plusClips
        var map = [String: PlusClip]()
        for c in plusClips { map[c.id] = c }
        self.plusByID = map
        self.walkMovURL = map["走路"]?.url
    }

    func frameCount(for action: PetAction) -> Int {
        if seqPetDir != nil {
            return seqClips[action.dshClipID]?.count ?? seqClips["idle"]?.count ?? 0
        }
        return staticClip(for: action).frames.count
    }

    func frameDuration(for action: PetAction, index: Int) -> TimeInterval {
        if seqPetDir != nil { return 1.0 / 24.0 }
        let clip = staticClip(for: action)
        guard !clip.isEmpty else { return 1.0 / 12.0 }
        return clip.durations[index % clip.durations.count]
    }

    func prepareAction(_ action: PetAction) {
        guard seqPetDir != nil else { return }
        let clipID = seqClips[action.dshClipID] != nil ? action.dshClipID : "idle"
        guard let urls = seqClips[clipID], !urls.isEmpty else { return }
        lock.lock()
        if activeSeqClipID != clipID {
            activeSeqClipID = clipID
            frameRing.removeAll(keepingCapacity: true)
            inFlightIndices.removeAll(keepingCapacity: true)
        }
        lock.unlock()
        prefetchWindow(clipID: clipID, urls: urls, from: 0)
    }

    func frame(for action: PetAction, index: Int) -> PetFrame? {
        if seqPetDir != nil {
            let clipID = seqClips[action.dshClipID] != nil ? action.dshClipID : "idle"
            guard let urls = seqClips[clipID], !urls.isEmpty else { return nil }
            let idx = ((index % urls.count) + urls.count) % urls.count

            lock.lock()
            if activeSeqClipID != clipID {
                activeSeqClipID = clipID
                frameRing.removeAll(keepingCapacity: true)
                inFlightIndices.removeAll(keepingCapacity: true)
            }
            let hit = frameRing[idx]
            let keep = Set((0...(prefetchAhead + 1)).map { (idx + $0) % urls.count })
            for key in frameRing.keys where !keep.contains(key) {
                frameRing.removeValue(forKey: key)
            }
            lock.unlock()

            prefetchWindow(clipID: clipID, urls: urls, from: idx)
            return hit
        }
        let clip = staticClip(for: action)
        guard !clip.isEmpty else { return nil }
        return clip.frames[index % clip.frames.count]
    }

    func firstFrameSync(for action: PetAction) -> PetFrame? {
        if seqPetDir != nil {
            let clipID = seqClips[action.dshClipID] != nil ? action.dshClipID : "idle"
            guard let url = seqClips[clipID]?.first else { return nil }
            return Self.decodeSingleWebP(url: url)
        }
        return staticClip(for: action).frames.first
    }

    private func prefetchWindow(clipID: String, urls: [URL], from start: Int) {
        let count = urls.count
        var toDecode = [(Int, URL)]()
        lock.lock()
        guard activeSeqClipID == clipID else { lock.unlock(); return }
        for offset in 0..<min(prefetchAhead, count) {
            let idx = (start + offset) % count
            if frameRing[idx] == nil && !inFlightIndices.contains(idx) {
                inFlightIndices.insert(idx)
                toDecode.append((idx, urls[idx]))
            }
        }
        lock.unlock()

        for (idx, url) in toDecode {
            Self.decodeQueue.async { [weak self] in
                let decoded = Self.decodeSingleWebP(url: url)
                guard let self else { return }
                self.lock.lock()
                if self.activeSeqClipID == clipID {
                    self.inFlightIndices.remove(idx)
                    if let decoded {
                        self.frameRing[idx] = decoded
                    }
                }
                self.lock.unlock()
            }
        }
    }

    private static func decodeSingleWebP(url: URL) -> PetFrame? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return PetFrame(image: img, contentsRect: fullUV, pixelWidth: img.width, pixelHeight: img.height)
    }

    private func staticClip(for action: PetAction) -> PetClip {
        if let direct = staticClips[action], !direct.isEmpty { return direct }
        let fb = action.codexFallback
        if let mapped = staticClips[fb], !mapped.isEmpty { return mapped }
        if action == .walkLeft, let right = staticClips[.walkRight], !right.isEmpty { return right }
        if action == .walkRight, let left = staticClips[.walkLeft], !left.isEmpty { return left }
        return staticClips[.idle] ?? PetClip(frames: [], durations: [])
    }
}

private struct CodexPetMeta: Decodable {
    let id: String?
    let displayName: String?
    let description: String?
    let spriteVersionNumber: Int?
    let spritesheetPath: String?
    let pixelArt: Bool?
}

private struct PawSkinFile: Decodable {
    let format: String
    let version: Int
    let name: String
    let assets: [String: String]
}

enum PetCatalog {
    static var customPetsDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PawPet/pets", isDirectory: true)
    }

    static var codexPetsDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/pets", isDirectory: true)
    }

    static func discover() -> [PetEntry] {
        var found = [PetEntry]()
        var seen = Set<String>()

        func scanFolder(_ root: URL) {
            guard let items = try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            ) else { return }

            for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                if url.pathExtension.lowercased() == "pawskin" {
                    if let entry = loadPawSkinEntry(url), seen.insert(entry.id).inserted {
                        found.append(entry)
                    }
                    continue
                }
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isDir else { continue }
                if let entry = loadDSHEntry(url), seen.insert(entry.id).inserted {
                    found.append(entry)
                } else if let entry = loadSpritesheetEntry(url), seen.insert(entry.id).inserted {
                    found.append(entry)
                }
            }
        }

        scanFolder(customPetsDir)
        scanFolder(codexPetsDir)
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("pets", isDirectory: true) {
            scanFolder(bundled)
        }

        let order = ["大肥鱼", "吉伊卡哇", "鸣潮", "混元娘", "海外 AI 娘", "国产 AI 娘", "其他宠物"]
        return found.sorted { a, b in
            if a.id == "dsh-dafeiyu" { return true }
            if b.id == "dsh-dafeiyu" { return false }
            let ia = order.firstIndex(of: a.seriesGroup) ?? 99
            let ib = order.firstIndex(of: b.seriesGroup) ?? 99
            if ia != ib { return ia < ib }
            return a.displayName < b.displayName
        }
    }

    private static func loadDSHEntry(_ dir: URL) -> PetEntry? {
        let manifestURL = dir.appendingPathComponent("pet-manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(DSHManifest.self, from: data),
              !manifest.clips.isEmpty else { return nil }
        let id = dir.lastPathComponent
        let plusCount = loadPlusClips(in: dir).count
        let total = manifest.clips.count + plusCount
        let name = id == "dsh-dafeiyu" ? "大肥鱼 · 全套原版 (\(total)动作)" : (manifest.characterId ?? id)
        return PetEntry(id: id, displayName: name,
                        description: "源自 PC2005-cloud/dsh-pet + dsh1 原版高清动作库，共 \(total) 个动作含走路、思考冒泡、写代码、吃喝、才艺、节日等。",
                        kind: .frameSequence(dir))
    }

    private static func loadPlusClips(in dir: URL) -> [PlusClip] {
        let plusDir = dir.appendingPathComponent("plus", isDirectory: true)
        let manifestURL = plusDir.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(PlusManifest.self, from: data) else { return [] }
        var out = [PlusClip]()
        for item in manifest.actions {
            let url = plusDir.appendingPathComponent(item.file)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let dur = max(4.0, Double(item.durationMs ?? 10000) / 1000.0)
            out.append(PlusClip(id: item.id, category: item.category ?? "其他", url: url, duration: dur))
        }
        return out
    }

    private static func loadSpritesheetEntry(_ dir: URL) -> PetEntry? {
        let metaURL = dir.appendingPathComponent("pet.json")
        guard let data = try? Data(contentsOf: metaURL),
              let meta = try? JSONDecoder().decode(CodexPetMeta.self, from: data) else { return nil }
        let sheetName = meta.spritesheetPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sheetURL = dir.appendingPathComponent((sheetName?.isEmpty == false ? sheetName! : "spritesheet.webp"))
        guard FileManager.default.fileExists(atPath: sheetURL.path) else { return nil }
        let id = meta.id?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? dir.lastPathComponent
        let name = meta.displayName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? id
        let desc = meta.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isPix = meta.pixelArt ?? id.lowercased().hasPrefix("pixel-")
        return PetEntry(id: id, displayName: name, description: desc,
                        kind: .spritesheet(sheetURL, version: meta.spriteVersionNumber ?? 1),
                        isPixelArt: isPix)
    }

    private static func loadPawSkinEntry(_ file: URL) -> PetEntry? {
        guard let data = try? Data(contentsOf: file),
              let skin = try? JSONDecoder().decode(PawSkinFile.self, from: data),
              skin.format == "pawpatch", skin.version == 1,
              skin.assets["idle"] != nil else { return nil }
        let id = "pawskin-" + file.deletingPathExtension().lastPathComponent
        return PetEntry(id: id, displayName: skin.name, description: "导入的 .pawskin 皮肤", kind: .pawskin(file))
    }

    static func loadSheet(for entry: PetEntry) -> PetSheet? {
        switch entry.kind {
        case .frameSequence(let dir):
            return decodeFrameSequence(entry: entry, dir: dir)
        case .spritesheet(let url, _):
            return decodeSpritesheet(entry: entry, url: url)
        case .pawskin(let url):
            return decodePawSkin(entry: entry, url: url)
        }
    }

    private static func decodeFrameSequence(entry: PetEntry, dir: URL) -> PetSheet? {
        let manifestURL = dir.appendingPathComponent("pet-manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(DSHManifest.self, from: data) else { return nil }
        let petDir = dir.appendingPathComponent("pet", isDirectory: true)
        var clips = [String: [URL]]()
        for (name, meta) in manifest.clips {
            let urls = meta.frames.map { petDir.appendingPathComponent($0) }
            if let first = urls.first, FileManager.default.fileExists(atPath: first.path) {
                clips[name] = urls
            }
        }
        guard clips["idle"] != nil else { return nil }
        let plus = loadPlusClips(in: dir)
        return PetSheet(entry: entry, seqPetDir: petDir, seqClips: clips, plusClips: plus)
    }

    private static func decodeSpritesheet(entry: PetEntry, url: URL) -> PetSheet? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let cols = 8
        let cellW = sheet.width / cols
        let cellH = 208 * cellW / 192
        guard cellW > 0, cellH > 0 else { return nil }
        let rows = sheet.height / cellH
        let sheetW = CGFloat(sheet.width)
        let sheetH = CGFloat(sheet.height)

        var clips = [PetAction: PetClip]()
        for action in PetAction.allCases {
            guard let row = action.codexRow, row < rows else { continue }
            var frames = [PetFrame]()
            let y = row * cellH
            for col in 0..<min(cols, action.maxCodexFrames) {
                let x = col * cellW
                let rect = CGRect(x: x, y: y, width: cellW, height: cellH)
                if let probe = sheet.cropping(to: rect), hasVisiblePixels(probe) {
                    let uv = CGRect(
                        x: CGFloat(x) / sheetW,
                        y: CGFloat(sheet.height - y - cellH) / sheetH,
                        width: CGFloat(cellW) / sheetW,
                        height: CGFloat(cellH) / sheetH
                    )
                    frames.append(PetFrame(image: sheet, contentsRect: uv, pixelWidth: cellW, pixelHeight: cellH))
                }
            }
            if !frames.isEmpty {
                let dt = 1.0 / action.defaultFPS
                clips[action] = PetClip(frames: frames, durations: Array(repeating: dt, count: frames.count))
            }
        }
        guard let idle = clips[.idle], !idle.isEmpty else { return nil }
        return PetSheet(entry: entry, clips: clips)
    }

    private static func decodePawSkin(entry: PetEntry, url: URL) -> PetSheet? {
        guard let data = try? Data(contentsOf: url),
              let skin = try? JSONDecoder().decode(PawSkinFile.self, from: data) else { return nil }
        let fullUV = CGRect(x: 0, y: 0, width: 1, height: 1)
        func decodeAsset(_ key: String) -> PetClip? {
            guard let raw = skin.assets[key], let comma = raw.firstIndex(of: ","),
                  let bytes = Data(base64Encoded: String(raw[raw.index(after: comma)...])),
                  let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
            let count = CGImageSourceGetCount(source)
            guard count > 0 else { return nil }
            var frames = [PetFrame]()
            var durations = [TimeInterval]()
            for i in 0..<count {
                guard let img = CGImageSourceCreateImageAtIndex(source, i, nil) else { continue }
                frames.append(PetFrame(image: img, contentsRect: fullUV, pixelWidth: img.width, pixelHeight: img.height))
                durations.append(frameDelay(source, index: i))
            }
            return frames.isEmpty ? nil : PetClip(frames: frames, durations: durations)
        }
        guard let idle = decodeAsset("idle") else { return nil }
        var clips: [PetAction: PetClip] = [.idle: idle, .work: idle, .review: idle, .walkRight: idle, .walkLeft: idle]
        if let pat = decodeAsset("pat") { clips[.wave] = pat }
        if let drag = decodeAsset("drag") { clips[.jump] = drag }
        if let rest = decodeAsset("rest") { clips[.wait] = rest; clips[.fail] = rest }
        return PetSheet(entry: entry, clips: clips)
    }

    private static func frameDelay(_ source: CGImageSource, index: Int) -> TimeInterval {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }
        let dict = (props[kCGImagePropertyWebPDictionary] as? [CFString: Any])
            ?? (props[kCGImagePropertyGIFDictionary] as? [CFString: Any])
        let raw = (dict?["UnclampedDelayTime" as CFString] as? Double)
            ?? (dict?["DelayTime" as CFString] as? Double)
            ?? 0.1
        return max(0.04, raw)
    }

    private static func hasVisiblePixels(_ image: CGImage) -> Bool {
        let w = 8, h = 8
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(
            data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return true }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        for i in stride(from: 3, to: buf.count, by: 4) where buf[i] > 8 { return true }
        return false
    }

    static func importItem(from sourceURL: URL) throws -> PetEntry {
        try FileManager.default.createDirectory(at: customPetsDir, withIntermediateDirectories: true)
        let isDir = (try? sourceURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if isDir {
            let dest = customPetsDir.appendingPathComponent(sourceURL.lastPathComponent, isDirectory: true)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: sourceURL, to: dest)
            if let entry = loadDSHEntry(dest) ?? loadSpritesheetEntry(dest) {
                return entry
            }
            try? FileManager.default.removeItem(at: dest)
            throw NSError(domain: "PawPet", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "文件夹中未找到有效的 pet-manifest.json 或 pet.json。"
            ])
        } else if sourceURL.pathExtension.lowercased() == "pawskin" {
            let dest = customPetsDir.appendingPathComponent(sourceURL.lastPathComponent)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: sourceURL, to: dest)
            guard let entry = loadPawSkinEntry(dest) else {
                try? FileManager.default.removeItem(at: dest)
                throw NSError(domain: "PawPet", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "无法读取该 .pawskin 文件，请确认它包含自定义图片素材。"
                ])
            }
            return entry
        } else {
            throw NSError(domain: "PawPet", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "请选择宠物文件夹（含 pet.json / pet-manifest.json）或 .pawskin 文件。"
            ])
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

struct PetPreferences: Codable, Equatable {
    enum Size: String, Codable, CaseIterable {
        case small, medium, large, xlarge

        var label: String {
            switch self {
            case .small: return "小 (130px)"
            case .medium: return "中 (170px)"
            case .large: return "大 (215px)"
            case .xlarge: return "超大 (260px)"
            }
        }

        // Wide enough for 16:9 props (piano, bubbles, fishing rod, kung fu) without clipping!
        var canvasSize: CGSize {
            switch self {
            case .small: return CGSize(width: 192, height: 130)
            case .medium: return CGSize(width: 252, height: 170)
            case .large: return CGSize(width: 318, height: 215)
            case .xlarge: return CGSize(width: 384, height: 260)
            }
        }
    }

    enum Mode: String, Codable {
        case wander, stay
    }

    var selectedPetID: String = "dsh-dafeiyu"
    var size: Size = .medium
    var mode: Mode = .wander
    var bubblesEnabled: Bool = true
    var alwaysOnTop: Bool = true
    var visible: Bool = true
    var bioClockEnabled: Bool = true
    var musicReactionEnabled: Bool = true
    var windowDockingEnabled: Bool = true
    var sedentaryReminderEnabled: Bool = true
    var weatherReactionEnabled: Bool = true
    var weatherCity: String = ""
    var chimeEnabled: Bool = true
    var edgePeekEnabled: Bool = true
    var originX: Double? = nil
    var originY: Double? = nil
    var firstMetTimestamp: TimeInterval = Date().timeIntervalSince1970
    var totalPats: Int = 0
    var totalFeeds: Int = 0
    var patsToday: Int = 0
    var patsDayKey: String = Self.todayKey()

    init() {}

    enum CodingKeys: String, CodingKey {
        case selectedPetID, size, mode, bubblesEnabled, alwaysOnTop, visible
        case bioClockEnabled, musicReactionEnabled, windowDockingEnabled, sedentaryReminderEnabled
        case weatherReactionEnabled, weatherCity, chimeEnabled, edgePeekEnabled
        case originX, originY, firstMetTimestamp, totalPats, totalFeeds, patsToday, patsDayKey
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PetPreferences()
        selectedPetID = try c.decodeIfPresent(String.self, forKey: .selectedPetID) ?? d.selectedPetID
        size = try c.decodeIfPresent(Size.self, forKey: .size) ?? d.size
        mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? d.mode
        bubblesEnabled = try c.decodeIfPresent(Bool.self, forKey: .bubblesEnabled) ?? d.bubblesEnabled
        alwaysOnTop = try c.decodeIfPresent(Bool.self, forKey: .alwaysOnTop) ?? d.alwaysOnTop
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? d.visible
        bioClockEnabled = try c.decodeIfPresent(Bool.self, forKey: .bioClockEnabled) ?? d.bioClockEnabled
        musicReactionEnabled = try c.decodeIfPresent(Bool.self, forKey: .musicReactionEnabled) ?? d.musicReactionEnabled
        windowDockingEnabled = try c.decodeIfPresent(Bool.self, forKey: .windowDockingEnabled) ?? d.windowDockingEnabled
        sedentaryReminderEnabled = try c.decodeIfPresent(Bool.self, forKey: .sedentaryReminderEnabled) ?? d.sedentaryReminderEnabled
        weatherReactionEnabled = try c.decodeIfPresent(Bool.self, forKey: .weatherReactionEnabled) ?? d.weatherReactionEnabled
        weatherCity = try c.decodeIfPresent(String.self, forKey: .weatherCity) ?? d.weatherCity
        chimeEnabled = try c.decodeIfPresent(Bool.self, forKey: .chimeEnabled) ?? d.chimeEnabled
        edgePeekEnabled = try c.decodeIfPresent(Bool.self, forKey: .edgePeekEnabled) ?? d.edgePeekEnabled
        originX = try c.decodeIfPresent(Double.self, forKey: .originX)
        originY = try c.decodeIfPresent(Double.self, forKey: .originY)
        firstMetTimestamp = try c.decodeIfPresent(TimeInterval.self, forKey: .firstMetTimestamp) ?? d.firstMetTimestamp
        totalPats = try c.decodeIfPresent(Int.self, forKey: .totalPats) ?? d.totalPats
        totalFeeds = try c.decodeIfPresent(Int.self, forKey: .totalFeeds) ?? d.totalFeeds
        patsToday = try c.decodeIfPresent(Int.self, forKey: .patsToday) ?? d.patsToday
        patsDayKey = try c.decodeIfPresent(String.self, forKey: .patsDayKey) ?? d.patsDayKey
    }

    static func todayKey() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    var companionDays: Int {
        max(1, Int(Date().timeIntervalSince1970 - firstMetTimestamp) / 86400 + 1)
    }

    mutating func recordPat() {
        let key = Self.todayKey()
        if patsDayKey != key {
            patsDayKey = key
            patsToday = 0
        }
        patsToday += 1
        totalPats += 1
    }

    mutating func recordFeed() {
        totalFeeds += 1
    }
}

struct PreferencesStore {
    let url: URL

    static var shared: PreferencesStore {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PawPet", isDirectory: true)
        return PreferencesStore(url: dir.appendingPathComponent("state.json"))
    }

    func load() -> PetPreferences {
        guard let data = try? Data(contentsOf: url),
              var prefs = try? JSONDecoder().decode(PetPreferences.self, from: data) else {
            return PetPreferences()
        }
        if prefs.patsDayKey != PetPreferences.todayKey() {
            prefs.patsDayKey = PetPreferences.todayKey()
            prefs.patsToday = 0
        }
        return prefs
    }

    func save(_ prefs: PetPreferences) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(prefs) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
