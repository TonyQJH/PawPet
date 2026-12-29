import AppKit
import CoreGraphics

private final class PassiveToyPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class TeaserToyView: NSView {
    var phase: TimeInterval = 0

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        let sway = CGFloat(sin(phase * 5.2)) * 5.0
        let bob = CGFloat(cos(phase * 4.4)) * 2.5

        // Curved string from cursor hook (top-left) down to dangling golden fish snack
        let hook = CGPoint(x: 10, y: bounds.height - 6)
        let fishCenter = CGPoint(x: bounds.midX + sway, y: 20 + bob)

        ctx.saveGState()
        ctx.setStrokeColor(NSColor(srgbRed: 0.98, green: 0.80, blue: 0.36, alpha: 0.9).cgColor)
        ctx.setLineWidth(1.6)
        ctx.move(to: hook)
        ctx.addQuadCurve(to: CGPoint(x: fishCenter.x, y: fishCenter.y + 8),
                         control: CGPoint(x: hook.x + 8, y: (hook.y + fishCenter.y) * 0.5))
        ctx.strokePath()

        // Little golden fish snack!
        ctx.translateBy(x: fishCenter.x, y: fishCenter.y)
        ctx.rotate(by: CGFloat(sin(phase * 5.2)) * 0.24)

        // Tail fin
        let tail = CGMutablePath()
        tail.move(to: CGPoint(x: 8, y: 0))
        tail.addLine(to: CGPoint(x: 17, y: 6.5))
        tail.addLine(to: CGPoint(x: 14.5, y: 0))
        tail.addLine(to: CGPoint(x: 17, y: -6.5))
        tail.closeSubpath()
        ctx.addPath(tail)
        ctx.setFillColor(NSColor(srgbRed: 1.0, green: 0.68, blue: 0.22, alpha: 0.96).cgColor)
        ctx.fillPath()

        // Fish body
        let body = CGRect(x: -13, y: -7.5, width: 23, height: 15)
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 4,
                      color: NSColor(srgbRed: 0.85, green: 0.45, blue: 0.05, alpha: 0.35).cgColor)
        ctx.setFillColor(NSColor(srgbRed: 1.0, green: 0.78, blue: 0.30, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: body)
        ctx.setStrokeColor(NSColor(srgbRed: 0.66, green: 0.36, blue: 0.08, alpha: 0.92).cgColor)
        ctx.setLineWidth(1.3)
        ctx.strokeEllipse(in: body)

        // Cute eye
        ctx.setFillColor(NSColor(srgbRed: 0.16, green: 0.12, blue: 0.10, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: CGRect(x: -8.5, y: 0.5, width: 3.0, height: 3.0))
        ctx.restoreGState()

        // Tiny sparkle star
        let spAlpha = CGFloat(0.45 + 0.55 * abs(sin(phase * 3.8)))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .bold),
            .foregroundColor: NSColor(srgbRed: 1.0, green: 0.88, blue: 0.32, alpha: spAlpha),
        ]
        NSString(string: "✦").draw(at: NSPoint(x: fishCenter.x + 11, y: fishCenter.y + 8), withAttributes: attrs)
    }
}

@MainActor
final class TeaserToyWindow {
    private let panel: NSPanel
    private let view = TeaserToyView(frame: NSRect(x: 0, y: 0, width: 64, height: 54))
    private(set) var isVisible = false

    init() {
        panel = PassiveToyPanel(
            contentRect: NSRect(x: 0, y: 0, width: 64, height: 54),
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
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = view
    }

    func show() {
        guard !isVisible else { return }
        isVisible = true
        update(mouseScreenPoint: NSEvent.mouseLocation, now: ProcessInfo.processInfo.systemUptime)
        panel.orderFrontRegardless()
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        panel.orderOut(nil)
    }

    func update(mouseScreenPoint: CGPoint, now: TimeInterval) {
        guard isVisible else { return }
        let origin = CGPoint(x: round(mouseScreenPoint.x + 4), y: round(mouseScreenPoint.y - 46))
        panel.setFrameOrigin(origin)
        view.phase = now
        view.needsDisplay = true
    }
}
