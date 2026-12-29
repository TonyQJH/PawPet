import AppKit

private final class PassiveBubblePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class BubbleContentView: NSView {
    let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = NSColor(srgbRed: 0.16, green: 0.16, blue: 0.25, alpha: 1.0)
        label.alignment = .center
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byWordWrapping
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        let tailH: CGFloat = 6
        let inset: CGFloat = 6
        let pill = CGRect(x: inset, y: inset + tailH, width: bounds.width - inset * 2,
                          height: bounds.height - inset * 2 - tailH)
        let path = NSBezierPath(roundedRect: pill, xRadius: 13, yRadius: 13)
        // Little pointer tail
        let midX = pill.midX
        path.move(to: NSPoint(x: midX - 5.5, y: pill.minY + 0.5))
        path.line(to: NSPoint(x: midX, y: pill.minY - tailH + 1))
        path.line(to: NSPoint(x: midX + 5.5, y: pill.minY + 0.5))
        path.close()

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 6,
                      color: NSColor(srgbRed: 0.18, green: 0.14, blue: 0.34, alpha: 0.16).cgColor)
        NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.95).setFill()
        path.fill()
        ctx.restoreGState()

        NSColor(srgbRed: 0.80, green: 0.83, blue: 0.95, alpha: 0.9).setStroke()
        path.lineWidth = 1.0
        path.stroke()
    }
}

@MainActor
final class SpeechBubble {
    private let panel: NSPanel
    private let content = BubbleContentView(frame: .zero)
    private var hideTimer: Timer?
    private var showToken: Int = 0

    init() {
        panel = PassiveBubblePanel(
            contentRect: NSRect(x: 0, y: 0, width: 160, height: 48),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = content
    }

    func show(_ text: String, above petFrame: CGRect, duration: TimeInterval = 3.6) {
        hideTimer?.invalidate()
        showToken &+= 1
        content.label.stringValue = text
        let maxTextW: CGFloat = 196
        let measured = content.label.sizeThatFits(NSSize(width: maxTextW, height: 44))
        let pillW = ceil(min(maxTextW, max(72, measured.width))) + 24
        let pillH = ceil(max(22, measured.height)) + 14
        let totalW = pillW + 12
        let totalH = pillH + 18

        content.frame = NSRect(x: 0, y: 0, width: totalW, height: totalH)
        content.label.frame = NSRect(
            x: 18,
            y: 12 + (pillH - measured.height) / 2,
            width: pillW - 24,
            height: ceil(measured.height)
        )
        content.needsDisplay = true

        position(above: petFrame, size: CGSize(width: totalW, height: totalH))
        let alreadyVisible = panel.isVisible && panel.alphaValue > 0.5
        if !alreadyVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = alreadyVisible ? 0.08 : 0.16
            panel.animator().alphaValue = 1
        }
        let token = showToken
        hideTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.showToken == token else { return }
                self.hide()
            }
        }
    }

    func follow(petFrame: CGRect) {
        guard panel.isVisible else { return }
        position(above: petFrame, size: panel.frame.size)
    }

    func hide() {
        hideTimer?.invalidate()
        hideTimer = nil
        guard panel.isVisible else { return }
        let token = showToken
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.showToken == token else { return }
                self.panel.orderOut(nil)
            }
        })
    }

    private func position(above petFrame: CGRect, size: CGSize) {
        let center = CGPoint(x: petFrame.midX, y: petFrame.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
            ?? NSScreen.screens.max(by: {
                let a = $0.frame.intersection(petFrame)
                let b = $1.frame.intersection(petFrame)
                return (a.isNull ? 0 : a.width * a.height) < (b.isNull ? 0 : b.width * b.height)
            })
            ?? NSScreen.main
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        var x = petFrame.midX - size.width / 2
        var y = petFrame.maxY - 6
        x = max(area.minX + 6, min(area.maxX - size.width - 6, x))
        if y + size.height > area.maxY - 4 {
            y = max(area.minY + 4, petFrame.minY - size.height + 4)
        }
        panel.setFrame(CGRect(x: round(x), y: round(y), width: size.width, height: size.height),
                       display: false, animate: false)
    }
}
