import AppKit
import UniformTypeIdentifiers

final class PetStagePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    convenience init(petView: PetView) {
        self.init(contentRect: NSRect(origin: .zero, size: PetPreferences.Size.medium.canvasSize),
                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        isMovable = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        contentView = petView
    }
}

@MainActor
final class PetApp: NSObject, NSApplicationDelegate {
    private let store = PreferencesStore.shared
    private var prefs = PetPreferences()
    private var catalog: [PetEntry] = []
    private var sheet: PetSheet?

    private var brain = PetBrain(now: ProcessInfo.processInfo.systemUptime)
    private var spin = SpinDetector()
    private let bubble = SpeechBubble()
    private let teaserToy = TeaserToyWindow()

    private var musicMonitor = MusicMonitor()
    private var macStatusMonitor = MacStatusMonitor()
    private var chimeMonitor = ChimeMonitor()
    private var lastSensorPoll: TimeInterval = 0
    private var lastWeatherDate: Date = .distantPast
    private var weatherInFlight = false

    private var dockedWindow: DockedWindow?
    private var lastDockPoll: TimeInterval = 0
    private var edgePeek: EdgePeekTarget?
    private var isHoveringPeek = false

    private let panel: NSPanel
    private let petView = PetView(frame: .zero)
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    private var tickTimer: Timer?
    private var lastTickTime: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var currentAction: PetAction = .idle
    private var currentPlusID: String?
    private var frameIndex = 0
    private var frameElapsed: TimeInterval = 0

    override init() {
        panel = PetStagePanel(petView: petView)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        prefs = store.load()
        syncBrainPrefs()
        reloadCatalog()

        let icon = NSImage(systemSymbolName: "fish.fill", accessibilityDescription: "PawPet")
            ?? NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "PawPet")
        statusItem.button?.image = icon
        statusItem.button?.toolTip = "PawPet · 桌面电子宠物"

        bindView()
        applyWindowConfig()
        placeInitialWindow()
        selectPet(id: prefs.selectedPetID, announce: true)
        rebuildStatusMenu()

        if prefs.visible {
            panel.orderFrontRegardless()
        }
        startLoop()

        if prefs.weatherReactionEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                self?.refreshWeather(announce: false)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        teaserToy.hide()
        saveWindowOrigin()
        store.save(prefs)
    }

    private func syncBrainPrefs() {
        brain.mode = prefs.mode
        brain.bioClockEnabled = prefs.bioClockEnabled
        brain.musicReactionEnabled = prefs.musicReactionEnabled
        brain.sedentaryReminderEnabled = prefs.sedentaryReminderEnabled
        brain.weatherReactionEnabled = prefs.weatherReactionEnabled
    }

    private func reloadCatalog() {
        catalog = PetCatalog.discover()
    }

    private func bindView() {
        petView.onPat = { [weak self] zone, isDouble in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if self.edgePeek != nil && !isDouble {
                self.popOutFromEdge(now: now)
                return
            }
            if self.edgePeek != nil {
                self.popOutFromEdge(now: now)
            }
            if isDouble && self.brain.teaserActive { self.stopTeaserSilently(now: now) }
            let result = self.brain.onPat(petID: self.prefs.selectedPetID, now: now, zone: zone, doubleClick: isDouble)
            if result.isFeed {
                self.prefs.recordFeed()
            } else {
                self.prefs.recordPat()
            }
            self.store.save(self.prefs)
            self.petView.spawnHearts(count: result.hearts, now: now)
            self.rebuildStatusMenu()
        }
        petView.onDragStart = { [weak self] in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            self.petView.isAirborne = false
            if self.edgePeek != nil {
                self.edgePeek = nil
                self.isHoveringPeek = false
                self.petView.peekEdge = nil
                self.rebuildStatusMenu()
            }
            if self.dockedWindow != nil {
                self.dockedWindow = nil
                self.brain.isDocked = false
                self.rebuildStatusMenu()
            }
            self.spin.reset()
            self.bubble.hide()
            self.brain.onDragStart(now: now)
        }
        petView.onDragMove = { [weak self] rel, delta, now in
            guard let self else { return }
            self.brain.onDragVelocity(dx: delta.x, dy: delta.y, now: now)
            if self.spin.push(x: Double(rel.x), y: Double(rel.y), time: now) {
                self.brain.onDizzy(petID: self.prefs.selectedPetID, now: now)
            }
        }
        petView.onDragEnd = { [weak self] cancelled in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            self.spin.reset()
            self.brain.onDragEnd(now: now, petID: self.prefs.selectedPetID)

            if cancelled {
                self.clampToNearestScreen()
            } else if self.trySnapToWindowTopBar(now: now) {
                self.petView.triggerSquashBounce(now: now)
            } else if self.trySnapToScreenEdge(now: now) {
                // Smoothly tucked into outer screen edge!
            } else {
                self.clampToNearestScreen()
            }
            self.saveWindowOrigin()
            self.store.save(self.prefs)
            self.rebuildStatusMenu()
        }
        petView.onFileDrop = { [weak self] info in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if self.brain.teaserActive { self.stopTeaserSilently(now: now) }
            self.brain.onFileDropped(info, petID: self.prefs.selectedPetID, now: now)
            self.petView.spawnHearts(count: 4, now: now)
            self.petView.triggerSquashBounce(now: now)
        }
        petView.onContextMenu = { [weak self] in
            self?.buildMenu() ?? NSMenu()
        }
    }

    private func trySnapToWindowTopBar(now: TimeInterval) -> Bool {
        guard prefs.windowDockingEnabled else { return false }
        let windows = WindowDockMonitor.visibleNormalWindows()
        let screens = NSScreen.screens.map(\.visibleFrame)
        guard let candidate = WindowDockMonitor.findSnapCandidate(
            petFrame: panel.frame, windows: windows, screenVisibleFrames: screens
        ) else { return false }
        dockOnto(window: candidate, keepCurrentX: true, now: now)
        return true
    }

    private func dockOnto(window: DockedWindow, keepCurrentX: Bool, now: TimeInterval) {
        let size = panel.frame.size
        let perchY = WindowDockMonitor.perchOriginY(for: window.frame, petHeight: size.height)
        let minX = window.frame.minX + 6
        let maxX = max(minX, window.frame.maxX - size.width - 6)
        let desiredX = keepCurrentX ? panel.frame.minX : (window.frame.midX - size.width / 2)
        let clampedX = max(minX, min(maxX, desiredX))

        panel.setFrameOrigin(CGPoint(x: round(clampedX), y: round(perchY)))
        dockedWindow = window
        lastDockPoll = now
        brain.onDocked(ownerName: window.ownerName, now: now)
        bubble.follow(petFrame: panel.frame)
    }

    private func stopTeaserSilently(now: TimeInterval) {
        guard brain.teaserActive else { return }
        brain.setTeaserActive(false, now: now)
        teaserToy.hide()
    }

    private func screenFor(rect: CGRect) -> NSScreen? {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        if let hit = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return hit
        }
        return NSScreen.screens.max(by: {
            $0.visibleFrame.intersection(rect).area < $1.visibleFrame.intersection(rect).area
        }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func trySnapToScreenEdge(now: TimeInterval) -> Bool {
        guard prefs.edgePeekEnabled else { return false }
        let fulls = NSScreen.screens.map(\.frame)
        let visibles = NSScreen.screens.map(\.visibleFrame)
        guard let target = ScreenEdgeDock.detectCandidate(
            petFrame: panel.frame, screenFrames: fulls, visibleFrames: visibles
        ) else { return false }

        edgePeek = target
        isHoveringPeek = false
        petView.peekEdge = target.edge

        let y = max(target.visibleArea.minY + 10,
                    min(target.visibleArea.maxY - panel.frame.height - 10, panel.frame.minY))
        let x = ScreenEdgeDock.peekingOriginX(
            for: target.edge, area: target.visibleArea, petWidth: panel.frame.width, hovered: false
        )
        let dest = CGRect(x: x, y: round(y), width: panel.frame.width, height: panel.frame.height)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().setFrame(dest, display: true)
        }
        brain.onEdgePeek(target.edge, now: now)
        bubble.follow(petFrame: dest)
        return true
    }

    private func popOutFromEdge(now: TimeInterval) {
        guard let target = edgePeek else { return }
        edgePeek = nil
        isHoveringPeek = false
        petView.peekEdge = nil

        let x = ScreenEdgeDock.popOutOriginX(
            for: target.edge, area: target.visibleArea, petWidth: panel.frame.width
        )
        let y = max(target.visibleArea.minY + 10,
                    min(target.visibleArea.maxY - panel.frame.height - 10, panel.frame.minY))
        let dest = CGRect(x: x, y: round(y), width: panel.frame.width, height: panel.frame.height)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            panel.animator().setFrame(dest, display: true)
        }
        brain.onEdgePopOut(now: now)
        petView.spawnHearts(count: 4, now: now)
        petView.triggerSquashBounce(now: now)
        bubble.follow(petFrame: dest)
        saveWindowOrigin()
        store.save(prefs)
        rebuildStatusMenu()
    }

    private func applyWindowConfig() {
        panel.level = prefs.alwaysOnTop ? .floating : .normal
        let targetSize = prefs.size.canvasSize
        if panel.frame.size != targetSize {
            let old = panel.frame
            let newOrigin = CGPoint(x: old.midX - targetSize.width / 2, y: old.minY)
            panel.setFrame(CGRect(origin: newOrigin, size: targetSize), display: true)
            petView.frame = NSRect(origin: .zero, size: targetSize)
            if let target = edgePeek {
                let x = ScreenEdgeDock.peekingOriginX(
                    for: target.edge, area: target.visibleArea, petWidth: targetSize.width, hovered: isHoveringPeek
                )
                let y = max(target.visibleArea.minY + 10,
                            min(target.visibleArea.maxY - targetSize.height - 10, panel.frame.minY))
                panel.setFrameOrigin(CGPoint(x: x, y: round(y)))
            } else if let win = dockedWindow {
                let screens = NSScreen.screens.map(\.visibleFrame)
                if WindowDockMonitor.hasHeadroom(for: win.frame, petHeight: targetSize.height, screenFrames: screens) {
                    let y = WindowDockMonitor.perchOriginY(for: win.frame, petHeight: targetSize.height)
                    let minX = win.frame.minX + 6
                    let maxX = max(minX, win.frame.maxX - targetSize.width - 6)
                    let x = max(minX, min(maxX, panel.frame.minX))
                    panel.setFrameOrigin(CGPoint(x: round(x), y: round(y)))
                } else {
                    dockedWindow = nil
                    brain.isDocked = false
                    clampToNearestScreen()
                }
            } else {
                clampToNearestScreen()
            }
        }
    }

    private func placeInitialWindow() {
        let size = prefs.size.canvasSize
        if let x = prefs.originX, let y = prefs.originY {
            let saved = CGRect(x: x, y: y, width: size.width, height: size.height)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(saved) }) {
                panel.setFrame(saved, display: false)
                petView.frame = NSRect(origin: .zero, size: size)
                clampToNearestScreen()
                return
            }
        }
        let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = CGPoint(x: area.maxX - size.width - 60, y: area.minY + 12)
        panel.setFrame(CGRect(origin: origin, size: size), display: false)
        petView.frame = NSRect(origin: .zero, size: size)
    }

    private func clampToNearestScreen() {
        let frame = panel.frame
        guard let area = screenFor(rect: frame)?.visibleFrame else { return }
        let x = max(area.minX, min(area.maxX - frame.width, frame.minX))
        let y = max(area.minY, min(area.maxY - frame.height, frame.minY))
        if x != frame.minX || y != frame.minY {
            panel.setFrameOrigin(CGPoint(x: x, y: y))
        }
    }

    private func saveWindowOrigin() {
        prefs.originX = Double(panel.frame.minX)
        prefs.originY = Double(panel.frame.minY)
    }

    private func selectPet(id: String, announce: Bool) {
        guard let entry = catalog.first(where: { $0.id == id }) ?? catalog.first else { return }
        guard let loaded = PetCatalog.loadSheet(for: entry) else { return }
        petView.cancelPointer()
        stopTeaserSilently(now: ProcessInfo.processInfo.systemUptime)
        sheet = loaded
        prefs.selectedPetID = entry.id
        store.save(prefs)
        brain.hasRealWalk = loaded.hasRealWalkAnimation
        brain.plusClips = loaded.plusClips
        petView.isPixelArt = entry.isPixelArt
        currentAction = .idle
        currentPlusID = nil
        frameIndex = 0
        frameElapsed = 0
        petView.stopVideo()
        loaded.prepareAction(.idle)
        petView.currentFrame = loaded.firstFrameSync(for: .idle)
        if announce {
            brain.onLaunch(petID: entry.id, now: ProcessInfo.processInfo.systemUptime)
        }
        rebuildStatusMenu()
    }

    private func refreshWeather(announce: Bool) {
        guard prefs.weatherReactionEnabled, !weatherInFlight else { return }
        let city = prefs.weatherCity.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !city.isEmpty else { return }
        weatherInFlight = true
        lastWeatherDate = Date()
        WeatherMonitor.fetch(city: city) { [weak self] snapshot in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.weatherInFlight = false
                guard let snapshot else { return }
                let period = BioPeriod.current()
                let isNight = (period == .nightRelax || period == .lateNight)
                self.brain.onWeatherUpdated(snapshot, isNight: isNight, announce: announce,
                                            now: ProcessInfo.processInfo.systemUptime)
                self.rebuildStatusMenu()
            }
        }
    }

    private func startLoop() {
        lastTickTime = ProcessInfo.processInfo.systemUptime
        lastSensorPoll = lastTickTime
        let timer = Timer(timeInterval: 1.0 / 60.0, target: self, selector: #selector(stepFrame),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func pollSensorsIfNeeded(now: TimeInterval) {
        if prefs.weatherReactionEnabled,
           !prefs.weatherCity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           Date().timeIntervalSince(lastWeatherDate) >= 1800 {
            refreshWeather(announce: false)
        }
        guard now - lastSensorPoll >= 2.0 else { return }
        lastSensorPoll = now

        if prefs.musicReactionEnabled {
            let music = musicMonitor.poll(now: now)
            brain.onMusicStateChanged(playing: music.isPlaying, appName: music.appName,
                                      petID: prefs.selectedPetID, now: now)
        } else if brain.musicActive {
            brain.onMusicStateChanged(playing: false, appName: nil,
                                      petID: prefs.selectedPetID, now: now)
        }

        let events = macStatusMonitor.poll(now: now)
        if prefs.bioClockEnabled || prefs.sedentaryReminderEnabled {
            for ev in events {
                brain.onMacStatusEvent(ev, petID: prefs.selectedPetID, now: now)
            }
        }

        if prefs.chimeEnabled, let chime = chimeMonitor.poll() {
            brain.onChime(chime, petID: prefs.selectedPetID, now: now)
        }
    }

    private func updateDockedWindowTracking(now: TimeInterval) {
        guard let prev = dockedWindow, !petView.isDragging else { return }
        guard now - lastDockPoll >= (1.0 / 15.0) else { return }
        lastDockPoll = now

        let windows = WindowDockMonitor.visibleNormalWindows()
        let screens = NSScreen.screens.map(\.visibleFrame)
        guard let updated = WindowDockMonitor.refresh(
            windowNumber: prev.windowNumber, petFrame: panel.frame,
            windows: windows, screenVisibleFrames: screens
        ) else {
            dockedWindow = nil
            brain.isDocked = false
            clampToNearestScreen()
            rebuildStatusMenu()
            return
        }

        if updated.frame != prev.frame {
            let dx = updated.frame.minX - prev.frame.minX
            let newY = WindowDockMonitor.perchOriginY(for: updated.frame, petHeight: panel.frame.height)
            let minX = updated.frame.minX + 6
            let maxX = max(minX, updated.frame.maxX - panel.frame.width - 6)
            let newX = max(minX, min(maxX, panel.frame.minX + dx))
            panel.setFrameOrigin(CGPoint(x: round(newX), y: round(newY)))
            bubble.follow(petFrame: panel.frame)
        }
        dockedWindow = updated
    }

    private func updateEdgePeekHover() {
        guard let target = edgePeek, !petView.isDragging else { return }
        let overChar = petView.isScreenPointOverCharacter(NSEvent.mouseLocation)
        guard isHoveringPeek != overChar else { return }
        isHoveringPeek = overChar
        let nextX = ScreenEdgeDock.peekingOriginX(
            for: target.edge, area: target.visibleArea,
            petWidth: panel.frame.width, hovered: overChar
        )
        let dest = CGRect(x: nextX, y: panel.frame.minY,
                          width: panel.frame.width, height: panel.frame.height)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            panel.animator().setFrame(dest, display: true)
        }
    }

    @objc private func stepFrame() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.05, max(0.001, now - lastTickTime))
        lastTickTime = now
        guard prefs.visible, let sheet else { return }

        updateEdgePeekHover()
        pollSensorsIfNeeded(now: now)
        updateDockedWindowTracking(now: now)

        if brain.teaserActive {
            let mouse = NSEvent.mouseLocation
            teaserToy.update(mouseScreenPoint: mouse, now: now)
            if !petView.isDragging {
                let targetX = mouse.x + 36
                let targetY = mouse.y - 26
                let dx = targetX - panel.frame.midX
                let dy = targetY - panel.frame.midY
                if brain.stepTeaser(dxToCursor: dx, dyToCursor: dy, now: now) {
                    teaserToy.hide()
                    petView.isAirborne = false
                    petView.spawnHearts(count: 5, now: now)
                    petView.triggerSquashBounce(now: now)
                    prefs.recordFeed()
                    clampToNearestScreen()
                    saveWindowOrigin()
                    store.save(prefs)
                    rebuildStatusMenu()
                }
            }
        }

        let state = brain.tick(now: now, petID: prefs.selectedPetID,
                               userIdleSeconds: macStatusMonitor.lastHIDIdleSeconds)
        let actionChanged = (state.action != currentAction || state.plusClipID != currentPlusID)
        if actionChanged {
            currentAction = state.action
            currentPlusID = state.plusClipID
            frameIndex = 0
            frameElapsed = 0
        }

        // Route playback:
        // 1) Named plus .mov clip (166 original HD actions!) -> hardware AVPlayerLayer
        // 2) Real walking on DSH -> hardware AVPlayerLayer playing 走路.mov (mid-stride loop 2s..8s!)
        // 3) Core DSH WebP sequence or Codex UV spritesheet -> GPU CALayer
        if let plusID = currentPlusID, let plus = sheet.plusByID[plusID] {
            // 滑雪.mov natively faces down-left -> mirror when gliding down-right!
            petView.flippedX = (plusID == "滑雪" && !state.facingLeft)
            let isMoving = (state.velocityX != 0 || state.velocityY != 0)
            if isMoving && plusID == "开合跳" {
                petView.playVideo(url: plus.url, loopStart: 1.4, loopEnd: 12.2)
            } else if isMoving && plusID == "滑雪" {
                petView.playVideo(url: plus.url, loopStart: 2.5, loopEnd: 12.2)
            } else {
                petView.playVideo(url: plus.url, loopStart: 0, loopEnd: nil)
            }
        } else if (currentAction == .walkLeft || currentAction == .walkRight), let walkURL = sheet.walkMovURL {
            // 走路.mov natively walks LEFT (pure full-stride loop 2.6s..7.6s, skipping standing intro/outro!)
            petView.flippedX = (currentAction == .walkRight)
            petView.playVideo(url: walkURL, loopStart: 2.6, loopEnd: 7.6)
        } else {
            petView.stopVideo()
            petView.flippedX = false
            if actionChanged { sheet.prepareAction(currentAction) }
            let count = sheet.frameCount(for: currentAction)
            if count > 0 {
                frameIndex = frameIndex % count
                frameElapsed += dt
                let delay = sheet.frameDuration(for: currentAction, index: frameIndex)
                if frameElapsed >= delay {
                    frameElapsed = frameElapsed.truncatingRemainder(dividingBy: delay)
                    frameIndex = (frameIndex + 1) % count
                }
                if let nextFrame = sheet.frame(for: currentAction, index: frameIndex)
                    ?? (actionChanged ? sheet.firstFrameSync(for: currentAction) : nil) {
                    petView.currentFrame = nextFrame
                }
            }
        }

        // Locomotion: 2D multi-monitor chasing in teaser mode, or horizontal walking along desktop/window top bar!
        // For video-backed locomotion (走路.mov / 开合跳.mov / 滑雪.mov), wait until seek & playback actually started so she NEVER slides while standing!
        let usesVideoLocomotion = (currentPlusID != nil) || ((currentAction == .walkLeft || currentAction == .walkRight) && sheet.walkMovURL != nil)
        let motionVisualReady = !usesVideoLocomotion || petView.isVideoPlaying
        if (state.velocityX != 0 || state.velocityY != 0) && motionVisualReady && !petView.isDragging {
            let frame = panel.frame
            if brain.teaserActive {
                var nextX = frame.minX + state.velocityX * dt
                var nextY = frame.minY + state.velocityY * dt
                let nextCenter = CGPoint(x: nextX + frame.width / 2, y: nextY + frame.height / 2)
                // Use full screen.frame (zero gap across menu bars/docks!) so she glides seamlessly between stacked/side displays!
                if !NSScreen.screens.contains(where: { $0.frame.contains(nextCenter) }) {
                    let curCenter = CGPoint(x: frame.midX, y: frame.midY)
                    let nearest = NSScreen.screens.min(by: {
                        hypot(curCenter.x - max($0.frame.minX, min($0.frame.maxX, curCenter.x)),
                              curCenter.y - max($0.frame.minY, min($0.frame.maxY, curCenter.y)))
                        < hypot(curCenter.x - max($1.frame.minX, min($1.frame.maxX, curCenter.x)),
                                curCenter.y - max($1.frame.minY, min($1.frame.maxY, curCenter.y)))
                    }) ?? NSScreen.main
                    if let area = nearest?.frame {
                        nextX = max(area.minX - frame.width * 0.25, min(area.maxX - frame.width * 0.75, nextX))
                        nextY = max(area.minY - frame.height * 0.15, min(area.maxY - frame.height * 0.85, nextY))
                    }
                }
                panel.setFrameOrigin(CGPoint(x: nextX, y: nextY))
                bubble.follow(petFrame: panel.frame)
            } else if let win = dockedWindow {
                let minX = win.frame.minX + 6
                let maxX = win.frame.maxX - frame.width - 6
                if maxX > minX + 12 {
                    var nextX = frame.minX + state.velocityX * dt
                    if nextX <= minX {
                        nextX = minX
                        brain.hitWall(leftEdge: true, now: now)
                    } else if nextX >= maxX {
                        nextX = maxX
                        brain.hitWall(leftEdge: false, now: now)
                    }
                    panel.setFrameOrigin(CGPoint(x: nextX, y: frame.minY))
                    bubble.follow(petFrame: panel.frame)
                }
            } else {
                if let area = screenFor(rect: frame)?.visibleFrame {
                    var nextX = frame.minX + state.velocityX * dt
                    var nextY = frame.minY + state.velocityY * dt
                    if nextX <= area.minX + 4 {
                        nextX = area.minX + 4
                        brain.hitWall(leftEdge: true, now: now)
                    } else if nextX + frame.width >= area.maxX - 4 {
                        nextX = area.maxX - frame.width - 4
                        brain.hitWall(leftEdge: false, now: now)
                    }
                    if nextY <= area.minY + 4 {
                        nextY = area.minY + 4
                        brain.hitVerticalWall(topEdge: false, now: now)
                    } else if nextY + frame.height >= area.maxY - 4 {
                        nextY = area.maxY - frame.height - 4
                        brain.hitVerticalWall(topEdge: true, now: now)
                    }
                    panel.setFrameOrigin(CGPoint(x: nextX, y: nextY))
                    bubble.follow(petFrame: panel.frame)
                }
            }
        }

        petView.isAirborne = (dockedWindow == nil && abs(state.velocityY) > 25)
        petView.isDizzy = state.isDizzy
        petView.isSleeping = state.isSleeping
        petView.isGrooving = state.isGrooving
        petView.stepEffects(dt: dt, now: now)

        if let text = state.bubble, prefs.bubblesEnabled {
            let duration: TimeInterval = text.hasPrefix("🔔") ? 5.2 : 3.6
            bubble.show(text, above: panel.frame, duration: duration)
        }
    }

    // MARK: - Menus

    private func rebuildStatusMenu() {
        statusItem.menu = buildMenu()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let name = sheet?.entry.displayName ?? "未加载宠物"
        let hasFeed = sheet?.hasSnackFeeding ?? false
        let statSuffix = hasFeed ? "摸 \(prefs.totalPats) · 喂 \(prefs.totalFeeds)" : "摸摸 \(prefs.totalPats) 次"
        let header = NSMenuItem(
            title: "\(name) · 第 \(prefs.companionDays) 天 · \(statSuffix)",
            action: nil, keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)

        let teaserTitle = brain.teaserActive ? "🛑 退出逗鱼模式" : "🎣 逗宠物玩（追鼠标小鱼干）"
        let teaserItem = NSMenuItem(title: teaserTitle, action: #selector(toggleTeaserMode), keyEquivalent: "")
        teaserItem.target = self
        teaserItem.state = brain.teaserActive ? .on : .off
        menu.addItem(teaserItem)

        if hasFeed {
            let feedItem = NSMenuItem(title: "🍰 投喂一份小零食（也可双击桌宠）", action: #selector(feedSnack), keyEquivalent: "")
            feedItem.target = self
            menu.addItem(feedItem)
        }

        if let win = dockedWindow {
            let undockItem = NSMenuItem(title: "⬇️ 从「\(win.ownerName)」顶栏下来", action: #selector(undockFromWindow), keyEquivalent: "")
            undockItem.target = self
            menu.addItem(undockItem)
        } else if edgePeek != nil {
            let popItem = NSMenuItem(title: "👀 从屏幕边边叫出来", action: #selector(popOutFromEdgeMenu), keyEquivalent: "")
            popItem.target = self
            menu.addItem(popItem)
        } else {
            let dockItem = NSMenuItem(title: "📌 爬到当前窗口顶栏上", action: #selector(dockToFrontWindow), keyEquivalent: "")
            dockItem.target = self
            menu.addItem(dockItem)
        }

        menu.addItem(.separator())

        // Character switcher grouped by series
        let switchItem = NSMenuItem(title: "切换宠物 (\(catalog.count))", action: nil, keyEquivalent: "")
        let switchMenu = NSMenu()
        var order = [String]()
        var groups = [String: [PetEntry]]()
        for entry in catalog {
            if groups[entry.seriesGroup] == nil { order.append(entry.seriesGroup) }
            groups[entry.seriesGroup, default: []].append(entry)
        }
        for group in order {
            let items = groups[group] ?? []
            let sub = NSMenu()
            for entry in items {
                let item = NSMenuItem(title: entry.displayName, action: #selector(pickPet(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry.id
                item.state = (entry.id == prefs.selectedPetID) ? .on : .off
                sub.addItem(item)
            }
            let groupItem = NSMenuItem(title: "\(group) (\(items.count))", action: nil, keyEquivalent: "")
            groupItem.state = items.contains(where: { $0.id == prefs.selectedPetID }) ? .on : .off
            groupItem.submenu = sub
            switchMenu.addItem(groupItem)
        }
        switchItem.submenu = switchMenu
        menu.addItem(switchItem)

        // Core quick actions + full categorized 167-action library!
        let nonWalkPlusCount = sheet?.plusClips.filter { $0.id != "走路" }.count ?? 0
        let plusCount = sheet?.plusClips.count ?? 0
        let actionTitle = plusCount > 0 ? "动作库 (\(12 + nonWalkPlusCount) 个动作)" : "互动一下"
        let actionItem = NSMenuItem(title: actionTitle, action: nil, keyEquivalent: "")
        let actionMenu = NSMenu()

        if plusCount > 0 {
            let randomItem = NSMenuItem(title: "🎲 随机表演一个动作", action: #selector(runRandomPlus), keyEquivalent: "")
            randomItem.target = self
            actionMenu.addItem(randomItem)
            actionMenu.addItem(.separator())
        }

        let coreSub = NSMenu()
        let selectedID = prefs.selectedPetID.lowercased()
        let quickActions: [(String, PetAction)]
        if plusCount > 0 {
            quickActions = [
                ("思考冒泡", .thinking),
                ("忙碌写代码", .work),
                ("吃 Token", .eatToken),
                ("吹泡泡", .bubbles),
                ("雀跃庆祝", .celebrate),
                ("伸大懒腰", .stretch),
                ("揉眼打哈欠", .yawn),
                ("摸摸头", .wave),
                ("举手欢呼", .jump),
                ("沙漏等待", .wait),
                ("翻笔记归档", .review),
            ]
        } else if selectedID.contains("phrolova-violin") {
            quickActions = [
                ("🎻 拉小提琴演奏", .review),
                ("👋 优雅挥手", .wave),
                ("✨ 轻盈跃动", .jump),
                ("🌺 彼岸花指挥", .work),
                ("💧 落泪委屈", .fail),
                ("🥀 静默守候", .wait),
            ]
        } else if selectedID.contains("phrolova") || selectedID.contains("nuonuo") {
            quickActions = [
                ("💻 抱电脑敲代码", .work),
                ("👋 开心打招呼", .wave),
                ("😳 害羞脸红", .jump),
                ("😭 捂嘴哭哭", .fail),
                ("🔍 认真检查思考", .review),
                ("🎀 安静等待", .wait),
            ]
        } else {
            quickActions = [
                ("👋 元气挥手", .wave),
                ("✨ 开心蹦跳", .jump),
                ("😭 委屈 / 惊吓", .fail),
                ("💭 认真思考", .review),
                ("💻 努力干活", .work),
                ("💤 乖乖等待", .wait),
            ]
        }
        for (title, act) in quickActions {
            let item = NSMenuItem(title: title, action: #selector(runAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = act.rawValue
            coreSub.addItem(item)
        }
        let dizzyItem = NSMenuItem(title: "试试转晕星星", action: #selector(triggerDizzy), keyEquivalent: "")
        dizzyItem.target = self
        coreSub.addItem(.separator())
        coreSub.addItem(dizzyItem)

        if plusCount > 0, let plusClips = sheet?.plusClips {
            let coreHeader = NSMenuItem(title: "核心原版 (\(quickActions.count + 1))", action: nil, keyEquivalent: "")
            coreHeader.submenu = coreSub
            actionMenu.addItem(coreHeader)

            var catOrder = [String]()
            var byCat = [String: [PlusClip]]()
            for clip in plusClips where clip.id != "走路" {
                if byCat[clip.category] == nil { catOrder.append(clip.category) }
                byCat[clip.category, default: []].append(clip)
            }
            for cat in catOrder {
                let list = byCat[cat] ?? []
                let sub = NSMenu()
                for clip in list {
                    let mi = NSMenuItem(title: clip.id, action: #selector(runPlusClip(_:)), keyEquivalent: "")
                    mi.target = self
                    mi.representedObject = clip.id
                    mi.state = (currentPlusID == clip.id) ? .on : .off
                    sub.addItem(mi)
                }
                let catItem = NSMenuItem(title: "\(cat) (\(list.count))", action: nil, keyEquivalent: "")
                catItem.submenu = sub
                actionMenu.addItem(catItem)
            }
            actionItem.submenu = actionMenu
        } else {
            actionItem.submenu = coreSub
        }
        menu.addItem(actionItem)

        // Smart companionship submenu
        let smartItem = NSMenuItem(title: "智能陪伴", action: nil, keyEquivalent: "")
        let smartMenu = NSMenu()

        let periodInfo = NSMenuItem(title: "当前作息：\(BioPeriod.current().label)", action: nil, keyEquivalent: "")
        periodInfo.isEnabled = false
        smartMenu.addItem(periodInfo)

        let weatherSummary = brain.currentWeather?.summaryLabel ?? (prefs.weatherCity.isEmpty ? "请先设置城市" : prefs.weatherCity)
        let weatherInfo = NSMenuItem(title: "当前天气：\(weatherSummary)", action: nil, keyEquivalent: "")
        weatherInfo.isEnabled = false
        smartMenu.addItem(weatherInfo)
        smartMenu.addItem(.separator())

        let bioItem = NSMenuItem(title: "生物钟作息 & 电脑状态彩蛋", action: #selector(toggleBioClock), keyEquivalent: "")
        bioItem.target = self
        bioItem.state = prefs.bioClockEnabled ? .on : .off
        smartMenu.addItem(bioItem)

        let sedItem = NSMenuItem(title: "久坐 45 分钟伸懒腰提醒", action: #selector(toggleSedentary), keyEquivalent: "")
        sedItem.target = self
        sedItem.state = prefs.sedentaryReminderEnabled ? .on : .off
        smartMenu.addItem(sedItem)

        let chimeItem = NSMenuItem(title: "整点 & 半点报时（:00 / :30）", action: #selector(toggleChime), keyEquivalent: "")
        chimeItem.target = self
        chimeItem.state = prefs.chimeEnabled ? .on : .off
        smartMenu.addItem(chimeItem)

        let musicItem = NSMenuItem(title: "听歌自动蹦迪 / 演奏", action: #selector(toggleMusicReaction), keyEquivalent: "")
        musicItem.target = self
        musicItem.state = prefs.musicReactionEnabled ? .on : .off
        smartMenu.addItem(musicItem)

        let weatherItem = NSMenuItem(title: "实时本地天气联动", action: #selector(toggleWeatherReaction), keyEquivalent: "")
        weatherItem.target = self
        weatherItem.state = prefs.weatherReactionEnabled ? .on : .off
        smartMenu.addItem(weatherItem)

        let cityItem = NSMenuItem(title: "设置天气城市…", action: #selector(configureWeatherCity), keyEquivalent: "")
        cityItem.target = self
        smartMenu.addItem(cityItem)

        let dockToggle = NSMenuItem(title: "允许拖拽吸附到窗口顶栏", action: #selector(toggleWindowDocking), keyEquivalent: "")
        dockToggle.target = self
        dockToggle.state = prefs.windowDockingEnabled ? .on : .off
        smartMenu.addItem(dockToggle)

        let edgeToggle = NSMenuItem(title: "拖到屏幕边边自动靠边偷看", action: #selector(toggleEdgePeek), keyEquivalent: "")
        edgeToggle.target = self
        edgeToggle.state = prefs.edgePeekEnabled ? .on : .off
        smartMenu.addItem(edgeToggle)

        smartItem.submenu = smartMenu
        menu.addItem(smartItem)

        menu.addItem(.separator())

        let modeItem = NSMenuItem(title: "行为模式", action: nil, keyEquivalent: "")
        let modeMenu = NSMenu()
        for (label, mode) in [("自由散步", PetPreferences.Mode.wander), ("原地陪伴", PetPreferences.Mode.stay)] {
            let item = NSMenuItem(title: label, action: #selector(setMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (prefs.mode == mode) ? .on : .off
            modeMenu.addItem(item)
        }
        modeItem.submenu = modeMenu
        menu.addItem(modeItem)

        let sizeItem = NSMenuItem(title: "宠物大小", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        for sz in PetPreferences.Size.allCases {
            let item = NSMenuItem(title: sz.label, action: #selector(setSize(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = sz.rawValue
            item.state = (prefs.size == sz) ? .on : .off
            sizeMenu.addItem(item)
        }
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        let bubbleItem = NSMenuItem(title: "显示台词气泡", action: #selector(toggleBubbles), keyEquivalent: "")
        bubbleItem.target = self
        bubbleItem.state = prefs.bubblesEnabled ? .on : .off
        menu.addItem(bubbleItem)

        let topItem = NSMenuItem(title: "窗口置顶", action: #selector(toggleAlwaysOnTop), keyEquivalent: "")
        topItem.target = self
        topItem.state = prefs.alwaysOnTop ? .on : .off
        menu.addItem(topItem)

        let visItem = NSMenuItem(title: prefs.visible ? "暂时隐藏桌宠" : "显示桌宠", action: #selector(toggleVisible), keyEquivalent: "h")
        visItem.target = self
        menu.addItem(visItem)

        menu.addItem(.separator())

        let importItem = NSMenuItem(title: "导入新宠物 / .pawskin…", action: #selector(importPet), keyEquivalent: "i")
        importItem.target = self
        menu.addItem(importItem)

        let reloadItem = NSMenuItem(title: "重新扫描宠物目录", action: #selector(rescanPets), keyEquivalent: "r")
        reloadItem.target = self
        menu.addItem(reloadItem)

        let folderItem = NSMenuItem(title: "打开宠物文件夹", action: #selector(openPetsFolder), keyEquivalent: "")
        folderItem.target = self
        menu.addItem(folderItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 PawPet", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    @objc private func toggleTeaserMode() {
        if !prefs.visible { toggleVisible() }
        let next = !brain.teaserActive
        if next {
            if edgePeek != nil {
                edgePeek = nil
                isHoveringPeek = false
                petView.peekEdge = nil
                brain.dockedEdge = nil
                clampToNearestScreen()
            }
            dockedWindow = nil
            brain.isDocked = false
            petView.isAirborne = false
        }
        brain.setTeaserActive(next, now: ProcessInfo.processInfo.systemUptime)
        if next {
            teaserToy.show()
        } else {
            teaserToy.hide()
            clampToNearestScreen()
            saveWindowOrigin()
            store.save(prefs)
        }
        rebuildStatusMenu()
    }

    @objc private func feedSnack() {
        if !prefs.visible { toggleVisible() }
        let now = ProcessInfo.processInfo.systemUptime
        stopTeaserSilently(now: now)
        let result = brain.onPat(petID: prefs.selectedPetID, now: now, zone: .head, doubleClick: true)
        prefs.recordFeed()
        store.save(prefs)
        petView.spawnHearts(count: result.hearts, now: now)
        rebuildStatusMenu()
    }

    @objc private func dockToFrontWindow() {
        if !prefs.visible { toggleVisible() }
        let now = ProcessInfo.processInfo.systemUptime
        if edgePeek != nil {
            edgePeek = nil
            isHoveringPeek = false
            petView.peekEdge = nil
            brain.dockedEdge = nil
        }
        let windows = WindowDockMonitor.visibleNormalWindows()
        let screens = NSScreen.screens.map(\.visibleFrame)
        if let target = WindowDockMonitor.findFrontmostDockable(
            petSize: panel.frame.size, windows: windows, screenVisibleFrames: screens
        ) {
            dockOnto(window: target, keepCurrentX: false, now: now)
            petView.triggerSquashBounce(now: now)
            saveWindowOrigin()
            store.save(prefs)
            rebuildStatusMenu()
        } else if prefs.bubblesEnabled {
            bubble.show("当前窗口顶到屏幕最上方啦，稍微往下拖一点窗口就能趴上去哦~", above: panel.frame)
        }
    }

    @objc private func undockFromWindow() {
        dockedWindow = nil
        let now = ProcessInfo.processInfo.systemUptime
        if let area = screenFor(rect: panel.frame)?.visibleFrame {
            let x = max(area.minX + 12, min(area.maxX - panel.frame.width - 12, panel.frame.minX))
            panel.setFrameOrigin(CGPoint(x: round(x), y: round(area.minY + 12)))
        }
        brain.onUndocked(manual: true, now: now)
        petView.triggerSquashBounce(now: now)
        saveWindowOrigin()
        store.save(prefs)
        rebuildStatusMenu()
    }

    @objc private func toggleBioClock() {
        prefs.bioClockEnabled.toggle()
        syncBrainPrefs()
        store.save(prefs)
        rebuildStatusMenu()
    }

    @objc private func toggleSedentary() {
        prefs.sedentaryReminderEnabled.toggle()
        syncBrainPrefs()
        store.save(prefs)
        rebuildStatusMenu()
    }

    @objc private func toggleChime() {
        prefs.chimeEnabled.toggle()
        store.save(prefs)
        rebuildStatusMenu()
    }

    @objc private func toggleMusicReaction() {
        prefs.musicReactionEnabled.toggle()
        syncBrainPrefs()
        if !prefs.musicReactionEnabled && brain.musicActive {
            brain.onMusicStateChanged(playing: false, appName: nil,
                                      petID: prefs.selectedPetID, now: ProcessInfo.processInfo.systemUptime)
        }
        store.save(prefs)
        rebuildStatusMenu()
    }

    @objc private func toggleWeatherReaction() {
        prefs.weatherReactionEnabled.toggle()
        syncBrainPrefs()
        store.save(prefs)
        if prefs.weatherReactionEnabled {
            refreshWeather(announce: true)
        }
        rebuildStatusMenu()
    }

    @objc private func configureWeatherCity() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "设置天气城市"
        alert.informativeText = "输入城市名（如 深圳、北京、Shanghai）。天气会按这个城市向公开接口查询，不会自动定位。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = prefs.weatherCity
        field.placeholderString = "例如 深圳"
        alert.accessoryView = field
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let city = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !city.isEmpty else {
            let tip = NSAlert()
            tip.messageText = "请输入城市名"
            tip.informativeText = "例如：深圳、北京、Shanghai"
            tip.addButton(withTitle: "好")
            tip.runModal()
            return
        }
        prefs.weatherCity = city
        store.save(prefs)
        refreshWeather(announce: true)
        rebuildStatusMenu()
    }

    @objc private func popOutFromEdgeMenu() {
        if !prefs.visible { toggleVisible() }
        popOutFromEdge(now: ProcessInfo.processInfo.systemUptime)
    }

    @objc private func toggleEdgePeek() {
        prefs.edgePeekEnabled.toggle()
        if !prefs.edgePeekEnabled && edgePeek != nil {
            popOutFromEdge(now: ProcessInfo.processInfo.systemUptime)
        }
        store.save(prefs)
        rebuildStatusMenu()
    }

    @objc private func toggleWindowDocking() {
        prefs.windowDockingEnabled.toggle()
        if !prefs.windowDockingEnabled { dockedWindow = nil; brain.isDocked = false }
        store.save(prefs)
        rebuildStatusMenu()
    }

    @objc private func pickPet(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        if !prefs.visible { toggleVisible() }
        selectPet(id: id, announce: true)
    }

    @objc private func runAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let act = PetAction(rawValue: raw) else { return }
        if !prefs.visible { toggleVisible() }
        if brain.teaserActive { toggleTeaserMode() }
        brain.triggerManual(act, petID: prefs.selectedPetID, now: ProcessInfo.processInfo.systemUptime)
    }

    @objc private func runPlusClip(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let clip = sheet?.plusByID[id] else { return }
        if !prefs.visible { toggleVisible() }
        if brain.teaserActive { toggleTeaserMode() }
        brain.triggerPlusClip(clip, now: ProcessInfo.processInfo.systemUptime)
    }

    @objc private func runRandomPlus() {
        let choices = sheet?.plusClips.filter { $0.id != "走路" } ?? []
        guard let clip = choices.randomElement() else { return }
        if !prefs.visible { toggleVisible() }
        if brain.teaserActive { toggleTeaserMode() }
        brain.triggerPlusClip(clip, now: ProcessInfo.processInfo.systemUptime)
    }

    @objc private func triggerDizzy() {
        if !prefs.visible { toggleVisible() }
        brain.onDizzy(petID: prefs.selectedPetID, now: ProcessInfo.processInfo.systemUptime)
    }

    @objc private func setMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = PetPreferences.Mode(rawValue: raw) else { return }
        prefs.mode = mode
        brain.mode = mode
        if mode == .stay { brain.velocityX = 0; brain.velocityY = 0; brain.action = .idle }
        store.save(prefs)
        rebuildStatusMenu()
    }

    @objc private func setSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let size = PetPreferences.Size(rawValue: raw) else { return }
        prefs.size = size
        applyWindowConfig()
        saveWindowOrigin()
        store.save(prefs)
        rebuildStatusMenu()
    }

    @objc private func toggleBubbles() {
        prefs.bubblesEnabled.toggle()
        if !prefs.bubblesEnabled { bubble.hide() }
        store.save(prefs)
        rebuildStatusMenu()
    }

    @objc private func toggleAlwaysOnTop() {
        prefs.alwaysOnTop.toggle()
        applyWindowConfig()
        store.save(prefs)
        rebuildStatusMenu()
    }

    @objc private func toggleVisible() {
        prefs.visible.toggle()
        if prefs.visible {
            panel.orderFrontRegardless()
        } else {
            petView.cancelPointer()
            if brain.teaserActive {
                brain.setTeaserActive(false, now: ProcessInfo.processInfo.systemUptime)
                teaserToy.hide()
            }
            bubble.hide()
            panel.orderOut(nil)
        }
        store.save(prefs)
        rebuildStatusMenu()
    }

    @objc private func importPet() {
        NSApp.activate(ignoringOtherApps: true)
        let picker = NSOpenPanel()
        picker.message = "选择宠物文件夹（含 pet.json / pet-manifest.json）或 .pawskin 文件"
        picker.canChooseDirectories = true
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = false
        picker.allowedContentTypes = [UTType.folder, UTType(filenameExtension: "pawskin") ?? .json]
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            let entry = try PetCatalog.importItem(from: url)
            reloadCatalog()
            selectPet(id: entry.id, announce: true)
            if !prefs.visible { toggleVisible() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "导入失败"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func rescanPets() {
        reloadCatalog()
        rebuildStatusMenu()
        if prefs.bubblesEnabled && prefs.visible {
            bubble.show("已刷新，共找到 \(catalog.count) 位桌宠~", above: panel.frame)
        }
    }

    @objc private func openPetsFolder() {
        let target = PetCatalog.customPetsDir
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        NSWorkspace.shared.open(target)
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
