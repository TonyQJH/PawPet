import AppKit
import AVFoundation
import CoreGraphics
import CoreVideo
import QuartzCore
import VideoToolbox

@MainActor
final class PetView: NSView {
    struct Heart {
        var x: CGFloat
        var y: CGFloat
        var vx: CGFloat
        var vy: CGFloat
        var born: TimeInterval
        var scale: CGFloat
    }

    var onPat: ((PetZone, Bool) -> Void)?
    var onDragStart: (() -> Void)?
    var onDragMove: ((CGPoint, CGPoint, TimeInterval) -> Void)?
    var onDragEnd: ((_ cancelled: Bool) -> Void)?
    var onFileDrop: ((DroppedItemInfo) -> Void)?
    var onContextMenu: (() -> NSMenu)?
    private let menuRecovery = PetMenuRecovery()
    private var contextAnchor: NSPoint?

    // Keep one alpha-backed layer for both still and video frames, including
    // during transitions. Window hit testing and menu presentation are separate.
    private let shadowLayer = CAShapeLayer()
    private let spriteLayer = CALayer()
    private let fxView: FXOverlayView

    private let player = AVPlayer()
    private var videoOutput: AVPlayerItemVideoOutput?
    private var activeVideoURL: URL?
    private var videoLoopStart: Double = 0
    private var videoLoopEnd: Double?
    private var isSeekingVideo = false
    private var hasDisplayedCurrentVideo = false
    private var loopObserver: Any?
    private var endObserver: NSObjectProtocol?

    private var showingVideoFrame = false
    private var lastLayoutPixelW = 412
    private var lastLayoutPixelH = 344
    private(set) var characterHitRect: CGRect = .zero
    private var spriteBoxRect: CGRect = .zero

    private static let fullUV = CGRect(x: 0, y: 0, width: 1, height: 1)

    var isVideoPlaying: Bool {
        activeVideoURL != nil && !isSeekingVideo && hasDisplayedCurrentVideo && player.rate > 0
    }

    var currentFrame: PetFrame? {
        didSet {
            guard let frame = currentFrame else { return }
            let sameImage = (oldValue?.image === frame.image)
            let sameRect = (oldValue?.contentsRect == frame.contentsRect)
            let modeChanged = showingVideoFrame
            let sizeChanged = (lastLayoutPixelW != frame.pixelWidth || lastLayoutPixelH != frame.pixelHeight)
            guard !sameImage || !sameRect || modeChanged else { return }
            showingVideoFrame = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            spriteLayer.contents = frame.image
            spriteLayer.contentsRect = frame.contentsRect
            if modeChanged || sizeChanged {
                layoutSpriteBox(pixelW: frame.pixelWidth, pixelH: frame.pixelHeight, isVideo: false)
            }
            CATransaction.commit()
        }
    }

    private(set) var isDragging = false {
        didSet {
            guard isDragging != oldValue else { return }
            updateShadowVisibility()
        }
    }

    var isAirborne = false {
        didSet {
            guard isAirborne != oldValue else { return }
            updateShadowVisibility()
        }
    }

    var peekEdge: ScreenEdge? = nil {
        didSet {
            guard peekEdge != oldValue else { return }
            updateShadowVisibility()
            updateTransforms(angle: dragTilt, shiftX: 0)
        }
    }

    private func updateShadowVisibility() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer.opacity = (isDragging || isAirborne || peekEdge != nil) ? 0 : 1
        CATransaction.commit()
    }

    var isDizzy = false {
        didSet {
            if isDizzy != oldValue {
                fxView.isDizzy = isDizzy
                fxView.needsDisplay = true
                if !isDizzy { updateTransforms(angle: 0, shiftX: 0) }
            }
        }
    }

    var isSleeping = false {
        didSet {
            if isSleeping != oldValue {
                fxView.isSleeping = isSleeping
                fxView.needsDisplay = true
            }
        }
    }

    var isGrooving = false {
        didSet {
            if isGrooving != oldValue {
                fxView.isGrooving = isGrooving
                fxView.needsDisplay = true
            }
        }
    }

    var flippedX = false {
        didSet {
            if flippedX != oldValue {
                updateTransforms(angle: dragTilt, shiftX: 0)
            }
        }
    }

    var isPixelArt = false {
        didSet {
            guard isPixelArt != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let filter: CALayerContentsFilter = isPixelArt ? .nearest : .trilinear
            spriteLayer.magnificationFilter = filter
            spriteLayer.minificationFilter = filter
            CATransaction.commit()
            updateTransforms(angle: dragTilt, shiftX: 0)
        }
    }

    private var mouseDownScreen: CGPoint?
    private var windowStartOrigin: CGPoint?
    private var releasedSince: TimeInterval?
    private var dragTilt: CGFloat = 0

    private var fileHovering = false
    private var squashStart: TimeInterval = -10
    private var squashScaleX: CGFloat = 1
    private var squashScaleY: CGFloat = 1

    override init(frame frameRect: NSRect) {
        fxView = FXOverlayView(frame: NSRect(origin: .zero, size: frameRect.size))
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        shadowLayer.fillColor = NSColor.black.withAlphaComponent(0.14).cgColor
        layer?.addSublayer(shadowLayer)

        spriteLayer.contentsGravity = .resize
        spriteLayer.magnificationFilter = .trilinear
        spriteLayer.minificationFilter = .trilinear
        spriteLayer.anchorPoint = CGPoint(x: 0.5, y: 0.15)
        layer?.addSublayer(spriteLayer)

        player.isMuted = true
        player.actionAtItemEnd = .none

        fxView.wantsLayer = true
        fxView.layer?.backgroundColor = NSColor.clear.cgColor
        fxView.autoresizingMask = [.width, .height]
        addSubview(fxView)

        registerForDraggedTypes([.fileURL, .string])
        layoutLayers()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        layoutLayers()
    }

    // Hardware-decoded HEVC-with-Alpha .mov -> BGRA CVPixelBuffer -> CGImage in spriteLayer!
    // Never hides or clears spriteLayer while switching; holds last frame until new frame arrives (0ms flash!).
    func playVideo(url: URL, loopStart: Double = 0, loopEnd: Double? = nil) {
        if activeVideoURL == url && videoLoopStart == loopStart && videoLoopEnd == loopEnd {
            if !isSeekingVideo && player.rate == 0 { player.play() }
            return
        }
        clearVideoObservers()
        activeVideoURL = url
        videoLoopStart = loopStart
        videoLoopEnd = loopEnd
        isSeekingVideo = (loopStart > 0)
        hasDisplayedCurrentVideo = false

        let item = AVPlayerItem(url: url)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        item.add(output)
        videoOutput = output

        player.pause()
        player.replaceCurrentItem(with: item)

        if let endSec = loopEnd {
            let boundary = NSValue(time: CMTime(seconds: endSec, preferredTimescale: 600))
            loopObserver = player.addBoundaryTimeObserver(forTimes: [boundary], queue: .main) { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.activeVideoURL == url else { return }
                    self.player.seek(to: CMTime(seconds: self.videoLoopStart, preferredTimescale: 600),
                                     toleranceBefore: .zero, toleranceAfter: .zero)
                    self.player.play()
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeVideoURL == url else { return }
                self.player.seek(to: CMTime(seconds: self.videoLoopStart, preferredTimescale: 600),
                                 toleranceBefore: .zero, toleranceAfter: .zero)
                self.player.play()
            }
        }

        if loopStart > 0 {
            player.seek(to: CMTime(seconds: loopStart, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.activeVideoURL == url else { return }
                    self.isSeekingVideo = false
                    self.player.play()
                }
            }
        } else {
            player.play()
        }
    }

    func stopVideo() {
        guard activeVideoURL != nil else { return }
        clearVideoObservers()
        activeVideoURL = nil
        videoOutput = nil
        isSeekingVideo = false
        hasDisplayedCurrentVideo = false
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func pumpVideoFrame() {
        guard activeVideoURL != nil, !isSeekingVideo, let output = videoOutput else { return }
        let itemTime = output.itemTime(forHostTime: CACurrentMediaTime())
        guard itemTime.isValid, output.hasNewPixelBuffer(forItemTime: itemTime),
              let pb = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) else { return }

        var cgImg: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(pb, options: nil, imageOut: &cgImg) == noErr,
              let cg = cgImg else { return }

        let modeChanged = !showingVideoFrame
        let sizeChanged = (lastLayoutPixelW != cg.width || lastLayoutPixelH != cg.height)
        showingVideoFrame = true
        hasDisplayedCurrentVideo = true

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spriteLayer.contents = cg
        spriteLayer.contentsRect = Self.fullUV
        if modeChanged || sizeChanged {
            layoutSpriteBox(pixelW: cg.width, pixelH: cg.height, isVideo: true)
        }
        CATransaction.commit()
    }

    private func clearVideoObservers() {
        if let obs = loopObserver {
            player.removeTimeObserver(obs)
            loopObserver = nil
        }
        if let end = endObserver {
            NotificationCenter.default.removeObserver(end)
            endObserver = nil
        }
    }

    private func baseCharacterBox(aspect: CGFloat) -> (drawW: CGFloat, drawH: CGFloat, padBottom: CGFloat) {
        let padTop = bounds.height * 0.12
        let padBottom = bounds.height * 0.04
        let maxW = bounds.width * 0.94
        let maxH = bounds.height - padTop - padBottom
        var drawW = maxW
        var drawH = drawW / aspect
        if drawH > maxH {
            drawH = maxH
            drawW = drawH * aspect
        }
        return (drawW, drawH, padBottom)
    }

    private func layoutSpriteBox(pixelW: Int, pixelH: Int, isVideo: Bool) {
        lastLayoutPixelW = pixelW
        lastLayoutPixelH = pixelH

        // Base character height stays identical between 412×344 WebP and 640×360 MOV!
        let refAspect: CGFloat = isVideo ? (412.0 / 344.0) : (CGFloat(pixelW) / max(1, CGFloat(pixelH)))
        let base = baseCharacterBox(aspect: refAspect)
        spriteBoxRect = CGRect(x: bounds.midX - base.drawW / 2, y: base.padBottom, width: base.drawW, height: base.drawH)

        let hitW = base.drawW * 0.78
        let hitH = base.drawH * 0.90
        characterHitRect = CGRect(x: bounds.midX - hitW / 2, y: base.padBottom, width: hitW, height: hitH)

        if isVideo {
            let vidAspect = CGFloat(pixelW) / max(1, CGFloat(pixelH))
            let vidH = base.drawH
            let vidW = min(bounds.width, vidH * vidAspect)
            let footShift = base.drawH * 0.084
            spriteLayer.bounds = CGRect(origin: .zero, size: CGSize(width: vidW, height: vidH))
            spriteLayer.position = CGPoint(x: bounds.midX, y: base.padBottom - footShift + vidH * 0.15)
        } else {
            spriteLayer.bounds = CGRect(origin: .zero, size: CGSize(width: base.drawW, height: base.drawH))
            spriteLayer.position = CGPoint(x: bounds.midX, y: base.padBottom + base.drawH * 0.15)
        }
    }

    private func layoutLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutSpriteBox(pixelW: lastLayoutPixelW, pixelH: lastLayoutPixelH, isVideo: showingVideoFrame)
        let padTop = bounds.height * 0.12
        let padBottom = bounds.height * 0.04
        let maxH = bounds.height - padTop - padBottom
        let shadowW = maxH * 0.48
        let shadowH = max(5, maxH * 0.065)
        let shadowRect = CGRect(
            x: bounds.midX - shadowW / 2,
            y: padBottom - 1,
            width: shadowW,
            height: shadowH
        )
        shadowLayer.path = CGPath(ellipseIn: shadowRect, transform: nil)
        fxView.frame = bounds
        CATransaction.commit()
    }

    private func updateTransforms(angle: CGFloat, shiftX: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var t = CATransform3DIdentity
        if shiftX != 0 { t = CATransform3DTranslate(t, shiftX, 0, 0) }
        let peekAngle: CGFloat = {
            switch peekEdge {
            case .left:  return -0.22
            case .right: return 0.22
            case nil:    return 0
            }
        }()
        let totalAngle = angle + peekAngle
        if totalAngle != 0 { t = CATransform3DRotate(t, totalAngle, 0, 0, 1) }
        let hoverScale: CGFloat = fileHovering ? 1.07 : 1.0
        let pixelBoost: CGFloat = (isPixelArt && !showingVideoFrame) ? 1.24 : 1.0
        let sx = (flippedX ? -1.0 : 1.0) * squashScaleX * hoverScale * pixelBoost
        let sy = squashScaleY * hoverScale * pixelBoost
        if sx != 1 || sy != 1 { t = CATransform3DScale(t, sx, sy, 1) }
        spriteLayer.transform = t
        CATransaction.commit()
    }

    func triggerSquashBounce(now: TimeInterval) {
        squashStart = now
    }

    func spawnHearts(count: Int, at point: CGPoint? = nil, now: TimeInterval) {
        fxView.spawnHearts(count: count, at: point, now: now)
    }

    func classifyZone(at localPoint: CGPoint) -> PetZone {
        let box = spriteBoxRect.isEmpty ? bounds : spriteBoxRect
        guard box.width > 1, box.height > 1 else { return .head }
        var nx = (localPoint.x - box.minX) / box.width
        let ny = (localPoint.y - box.minY) / box.height
        if flippedX { nx = 1.0 - nx }

        if ny >= 0.56 { return .head }
        if ny >= 0.36 && nx >= 0.30 && nx <= 0.70 { return .face }
        if ny < 0.36 && nx >= 0.58 { return .tail }
        return .body
    }

    func isScreenPointOverCharacter(_ screenPoint: CGPoint) -> Bool {
        guard let win = window else { return false }
        let local = CGPoint(x: screenPoint.x - win.frame.minX, y: screenPoint.y - win.frame.minY)
        let rect = characterHitRect.isEmpty ? bounds : characterHitRect
        return rect.contains(local)
    }

    func stepEffects(dt: TimeInterval, now: TimeInterval) {
        pumpVideoFrame()

        // Older macOS versions may lose mouseUp when the active Space changes.
        // Give a queued normal release time to arrive before cancelling.
        if isDragging && NSEvent.pressedMouseButtons & 1 == 0 {
            if let releasedSince {
                if now - releasedSince > 0.12 { cancelPointer() }
            } else {
                releasedSince = now
            }
        } else {
            releasedSince = nil
        }

        // Elastic Q-bounce squash-and-stretch
        let sqAge = now - squashStart
        var transformDirty = false
        if sqAge >= 0 && sqAge < 0.34 {
            let p = sqAge / 0.34
            let env = exp(-p * 5.2) * sin(p * .pi * 2.5)
            squashScaleX = 1.0 + CGFloat(env * 0.22)
            squashScaleY = 1.0 - CGFloat(env * 0.20)
            transformDirty = true
        } else if squashScaleX != 1 || squashScaleY != 1 {
            squashScaleX = 1
            squashScaleY = 1
            transformDirty = true
        }

        if isDizzy {
            let angle = dragTilt + CGFloat(sin(now * 8.5)) * 0.12
            let shiftX = CGFloat(sin(now * 8.5)) * 2.5
            updateTransforms(angle: angle, shiftX: shiftX)
        } else if !isDragging && abs(dragTilt) > 0.004 {
            dragTilt *= 0.80
            updateTransforms(angle: dragTilt, shiftX: 0)
        } else if !isDragging && (dragTilt != 0 || transformDirty) {
            dragTilt = 0
            updateTransforms(angle: 0, shiftX: 0)
        } else if transformDirty {
            updateTransforms(angle: dragTilt, shiftX: 0)
        }
        fxView.step(dt: dt, now: now)
    }

    // MARK: - Mouse & Context Menu

    // NSView routes secondary clicks to the native contextual menu. Capture
    // the original click here: willOpenMenu can receive a different NSEvent.
    override func menu(for event: NSEvent) -> NSMenu? {
        contextAnchor = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
        return onContextMenu?()
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        cancelPointer()
        guard let contextAnchor else { return }
        menuRecovery.opened(menu, at: contextAnchor)
    }

    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        contextAnchor = nil
        menuRecovery.closed(menu, owner: window)
    }

    override func mouseDown(with event: NSEvent) {
        cancelPointer()
        if event.modifierFlags.contains(.control) {
            // Some input devices deliver Control-click as a plain left down.
            if let menu = menu(for: event) {
                NSMenu.popUpContextMenu(menu, with: event, for: self)
            }
            return
        }
        mouseDownScreen = window?.convertPoint(toScreen: event.locationInWindow)
        windowStartOrigin = window?.frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startMouse = mouseDownScreen, let startOrigin = windowStartOrigin, let win = window else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let current = win.convertPoint(toScreen: event.locationInWindow)
        let dx = current.x - startMouse.x
        let dy = current.y - startMouse.y
        if !isDragging && hypot(dx, dy) > 4 {
            isDragging = true
            onDragStart?()
        }
        guard isDragging else { return }
        let prevOrigin = win.frame.origin
        let newOrigin = CGPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
        win.setFrameOrigin(newOrigin)
        let stepX = newOrigin.x - prevOrigin.x
        let stepY = newOrigin.y - prevOrigin.y

        let targetTilt = max(-0.14, min(0.14, -stepX * 0.009))
        dragTilt = dragTilt * 0.65 + targetTilt * 0.35
        if !isDizzy { updateTransforms(angle: dragTilt, shiftX: 0) }
        onDragMove?(CGPoint(x: dx, y: dy), CGPoint(x: stepX, y: stepY), now)
    }

    func cancelPointer() { finishPointer(release: nil) }

    #if compiler(>=6.2)
    @available(macOS 26.0, *)
    override func mouseCancelled(with event: NSEvent) { cancelPointer() }
    #endif

    override func mouseUp(with event: NSEvent) { finishPointer(release: event) }

    private func finishPointer(release event: NSEvent?) {
        guard mouseDownScreen != nil else { return }
        mouseDownScreen = nil
        windowStartOrigin = nil
        releasedSince = nil
        if isDragging {
            isDragging = false
            onDragEnd?(event == nil)
        } else if let event, !event.modifierFlags.contains(.control) {
            let local = convert(event.locationInWindow, from: nil)
            let zone = classifyZone(at: local)
            onPat?(zone, event.clickCount >= 2)
        }
    }

    // MARK: - File Drag & Drop (Read-only playful reaction!)

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileHovering = true
        updateTransforms(angle: dragTilt, shiftX: 0)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        fileHovering = false
        updateTransforms(angle: dragTilt, shiftX: 0)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        fileHovering = false
        updateTransforms(angle: dragTilt, shiftX: 0)

        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let first = urls.first {
            let info = DroppedItemInfo.inspect(url: first)
            onFileDrop?(info)
            return true
        }
        if let text = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            let snippet = text.count > 16 ? String(text.prefix(16)) + "…" : text
            let info = DroppedItemInfo(displayName: snippet, kind: .other, sizeBytes: Int64(text.utf8.count))
            onFileDrop?(info)
            return true
        }
        return false
    }
}

@MainActor
private final class FXOverlayView: NSView {
    var isDizzy = false
    var isSleeping = false
    var isGrooving = false
    private var hearts: [PetView.Heart] = []
    private var phase: TimeInterval = 0

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func spawnHearts(count: Int, at point: CGPoint?, now: TimeInterval) {
        let cx = point?.x ?? bounds.midX
        let cy = point?.y ?? (bounds.height * 0.68)
        for i in 0..<count {
            let spread = CGFloat(i) - CGFloat(count - 1) / 2.0
            hearts.append(PetView.Heart(
                x: cx + spread * 14 + CGFloat.random(in: -6...6),
                y: cy + CGFloat.random(in: -4...8),
                vx: spread * 14 + CGFloat.random(in: -8...8),
                vy: CGFloat.random(in: 36...54),
                born: now + Double(i) * 0.06,
                scale: CGFloat.random(in: 0.85...1.15)
            ))
        }
        needsDisplay = true
    }

    func step(dt: TimeInterval, now: TimeInterval) {
        phase = now
        var dirty = isDizzy || isSleeping || isGrooving
        if !hearts.isEmpty {
            dirty = true
            hearts = hearts.compactMap { h in
                let age = now - h.born
                if age > 1.15 { return nil }
                var next = h
                if age >= 0 {
                    next.x += next.vx * dt
                    next.y += next.vy * dt
                    next.vx *= 0.96
                }
                return next
            }
        }
        if dirty { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        guard isDizzy || isSleeping || isGrooving || !hearts.isEmpty else { return }

        if isDizzy {
            let topY = bounds.height - bounds.height * 0.10
            let cx = bounds.midX
            let rx = bounds.height * 0.24
            let ry = max(6, bounds.height * 0.05)
            ctx.saveGState()
            ctx.translateBy(x: cx, y: topY)
            ctx.rotate(by: 0.10)
            ctx.setStrokeColor(NSColor(srgbRed: 1.0, green: 0.94, blue: 0.68, alpha: 0.85).cgColor)
            ctx.setLineWidth(1.6)
            ctx.strokeEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
            for i in 0..<3 {
                let theta = phase * 4.2 + Double(i) * (2.0 * .pi / 3.0)
                let sx = rx * CGFloat(cos(theta))
                let sy = ry * CGFloat(sin(theta))
                let depth = 0.82 + 0.28 * CGFloat((1.0 - sin(theta)) * 0.5)
                let r = max(6.5, bounds.height * 0.062) * depth
                drawStar(ctx: ctx, center: CGPoint(x: sx, y: sy), radius: r, spin: CGFloat(theta * 1.4))
            }
            ctx.restoreGState()
        }

        if isSleeping && !isDizzy {
            let cycle = phase.truncatingRemainder(dividingBy: 2.6) / 2.6
            for i in 0..<2 {
                let p = (cycle + Double(i) * 0.5).truncatingRemainder(dividingBy: 1.0)
                let alpha = sin(p * .pi)
                let size = max(11, bounds.height * (0.095 + 0.03 * CGFloat(p)))
                let x = bounds.midX + bounds.height * 0.22 + CGFloat(p) * 14
                let y = bounds.height * 0.72 + CGFloat(p) * 20
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: size, weight: .bold),
                    .foregroundColor: NSColor(srgbRed: 0.46, green: 0.42, blue: 0.88, alpha: CGFloat(alpha)),
                    .strokeColor: NSColor.white.withAlphaComponent(CGFloat(alpha) * 0.95),
                    .strokeWidth: -4.0
                ]
                NSString(string: i == 0 ? "z" : "Z").draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
            }
        }

        if isGrooving && !isDizzy {
            let notes = ["♪", "♫", "♬"]
            let colors: [NSColor] = [
                NSColor(srgbRed: 0.34, green: 0.64, blue: 0.99, alpha: 1),
                NSColor(srgbRed: 0.96, green: 0.44, blue: 0.68, alpha: 1),
                NSColor(srgbRed: 0.56, green: 0.46, blue: 0.98, alpha: 1),
            ]
            let cycle = phase.truncatingRemainder(dividingBy: 2.4) / 2.4
            for i in 0..<3 {
                let p = (cycle + Double(i) * 0.333).truncatingRemainder(dividingBy: 1.0)
                let alpha = CGFloat(sin(p * .pi)) * 0.92
                let side: CGFloat = (i % 2 == 0) ? 1.0 : -1.0
                let sway = CGFloat(sin(p * .pi * 2.5 + Double(i))) * 7.0
                let x = bounds.midX + side * (bounds.height * 0.28) + sway
                let y = bounds.height * 0.58 + CGFloat(p) * (bounds.height * 0.32)
                let size = max(12, bounds.height * (0.095 + 0.025 * CGFloat(p)))
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: size, weight: .bold),
                    .foregroundColor: colors[i].withAlphaComponent(alpha),
                    .strokeColor: NSColor.white.withAlphaComponent(alpha * 0.95),
                    .strokeWidth: -3.5
                ]
                NSString(string: notes[i]).draw(at: NSPoint(x: x - size / 2, y: y), withAttributes: attrs)
            }
        }

        for h in hearts {
            let age = phase - h.born
            guard age >= 0 else { continue }
            let t = min(1.0, age / 1.15)
            let alpha = CGFloat(t < 0.2 ? t / 0.2 : max(0, 1.0 - (t - 0.2) / 0.8))
            let size = max(13, bounds.height * 0.115) * h.scale * CGFloat(0.75 + 0.35 * min(1, t * 2))
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size, weight: .bold),
                .foregroundColor: NSColor(srgbRed: 0.99, green: 0.40, blue: 0.54, alpha: alpha),
                .strokeColor: NSColor.white.withAlphaComponent(alpha * 0.9),
                .strokeWidth: -3.0
            ]
            NSString(string: "♥").draw(at: NSPoint(x: h.x - size / 2, y: h.y - size / 2), withAttributes: attrs)
        }
    }

    private func drawStar(ctx: CGContext, center: CGPoint, radius: CGFloat, spin: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: spin)
        let path = CGMutablePath()
        for i in 0..<10 {
            let a = CGFloat(i) * .pi / 5.0 - .pi / 2.0
            let r = (i % 2 == 0) ? radius : radius * 0.48
            let pt = CGPoint(x: cos(a) * r, y: sin(a) * r)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        ctx.addPath(path)
        ctx.setFillColor(NSColor(srgbRed: 1.0, green: 0.82, blue: 0.26, alpha: 1.0).cgColor)
        ctx.setStrokeColor(NSColor(srgbRed: 0.46, green: 0.27, blue: 0.14, alpha: 0.92).cgColor)
        ctx.setLineWidth(1.4)
        ctx.drawPath(using: .fillStroke)
        ctx.restoreGState()
    }
}
