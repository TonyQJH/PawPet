import AppKit

/// A tracking NSMenu is not necessarily on screen. In particular, the menu and
/// its visual backing can be separate windows, neither on the pet's desktop.
@MainActor
final class PetMenuRecovery: NSObject {
    private weak var tracking: NSMenu?
    private var anchor = NSPoint.zero
    private var probe: Timer?
    private var misses = 0
    private var fallback: PetCommandPanel?

    func opened(_ menu: NSMenu, at point: NSPoint) {
        guard menu.supermenu == nil else { return }
        fallback?.orderOut(nil)
        fallback = nil
        probe?.invalidate()
        tracking = menu
        anchor = point
        misses = 0
        // The default run-loop mode doesn't run during menu tracking.
        let timer = Timer(timeInterval: 0.16, target: self, selector: #selector(checkMenu(_:)),
                          userInfo: nil, repeats: true)
        probe = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func isReachable() -> Bool {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) else { return false }
        let windows = NSApp.windows.filter {
            $0.level == .popUpMenu && $0.isVisible && $0.alphaValue > 0 && $0.frame.intersects(screen.frame)
        }
        // Test actual mouse delivery, not just isVisible or occlusionState.
        // The window that receives clicks need not be the one drawing the menu.
        for window in windows {
            let rect = window.frame.intersection(screen.frame)
            for y in [rect.midY, rect.minY + rect.height * 0.75] {
                let hit = NSWindow.windowNumber(at: NSPoint(x: rect.midX, y: y), belowWindowWithWindowNumber: 0)
                if windows.contains(where: { $0.windowNumber == hit }) { return true }
            }
        }
        return false
    }

    @objc private func checkMenu(_ timer: Timer) {
        guard timer === probe, let tracking else { timer.invalidate(); return }
        misses = isReachable() ? 0 : misses + 1
        guard misses == 2 else { return } // allow time for the opening animation
        timer.invalidate()
        tracking.cancelTrackingWithoutAnimation()
    }

    func closed(_ menu: NSMenu, owner: NSWindow?) {
        guard tracking === menu else { return }
        probe?.invalidate()
        probe = nil
        // Never reopen a menu the user dismissed or made a selection in.
        guard misses == 2 else { tracking = nil; return }
        // Let native tracking unwind before updating the menu and presenting
        // the panel. A subsequent click supersedes this request.
        DispatchQueue.main.async { [weak self, weak owner] in
            guard let self, self.tracking === menu, self.probe == nil else { return }
            self.tracking = nil
            guard let owner, owner.isVisible else { return }
            NSLog("PawPet: native context menu unreachable; showing command panel")
            let panel = PetCommandPanel(menu: menu, anchor: self.anchor, screen: owner.screen)
            self.fallback = panel
            panel.present()
        }
    }
}

/// Independent of NSMenu's popup windows. Reuse the real menu tree, state and
/// targets, including nested action categories, instead of duplicating commands.
@MainActor
final class PetCommandPanel: NSPanel {
    private final class Rows: NSView {
        override var isFlipped: Bool { true }
    }

    private var path: [NSMenu]
    private let anchor: NSPoint
    private let area: NSRect
    private let scroll = NSScrollView()
    private var clickMonitors: [Any] = []

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(menu: NSMenu, anchor: NSPoint, screen: NSScreen?) {
        path = [menu]
        self.anchor = anchor
        let display = NSScreen.screens.first { $0.frame.contains(anchor) } ?? screen ?? NSScreen.main
        area = (display?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)).insetBy(dx: 6, dy: 6)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovable = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        animationBehavior = .none

        let background = NSVisualEffectView()
        background.material = .menu
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 10
        background.layer?.masksToBounds = true
        contentView = background
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        background.addSubview(scroll)
        reload()
    }

    func present() {
        guard !isVisible else { return }
        makeKeyAndOrderFront(nil)
        // A nonactivating panel can lose key status without any user input.
        // Dismiss on an actual outside click instead. Observe only mouse-down
        // while this panel is open, and never consume another app's event.
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            if event.window !== self { self?.orderOut(nil) }
            return event
        }) {
            clickMonitors.append(local)
        }
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            self?.orderOut(nil)
        }) {
            clickMonitors.append(outside)
        }
    }

    override func orderOut(_ sender: Any?) {
        clickMonitors.forEach { NSEvent.removeMonitor($0) }
        clickMonitors.removeAll()
        super.orderOut(sender)
    }

    private func reload() {
        guard let menu = path.last else { return }
        menu.update()
        let width = min(area.width, max(260, min(460, menu.size.width + 30)))
        let rows = Rows()
        var y: CGFloat = 6
        func button(_ title: String, tag: Int, enabled: Bool = true, hasSubmenu: Bool = false) {
            let row = NSButton(title: title, target: self, action: #selector(choose(_:)))
            row.tag = tag
            row.bezelStyle = .recessed
            row.showsBorderOnlyWhileMouseInside = true
            row.attributedTitle = NSAttributedString(string: title, attributes: [
                .font: NSFont.menuFont(ofSize: 14), .foregroundColor: NSColor.labelColor,
            ])
            if hasSubmenu {
                row.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "子菜单")
                row.imagePosition = .imageTrailing
                row.imageHugsTitle = false
            }
            row.alignment = .left
            row.lineBreakMode = .byTruncatingTail
            row.isEnabled = enabled
            row.frame = NSRect(x: 6, y: y, width: width - 16, height: 26)
            rows.addSubview(row)
            y += 26
        }
        if path.count > 1 { button("‹  返回", tag: -1) }
        for (index, item) in menu.items.enumerated() where !item.isHidden {
            if item.isSeparatorItem {
                let separator = NSBox(frame: NSRect(x: 12, y: y + 4, width: width - 24, height: 1))
                separator.boxType = .separator
                rows.addSubview(separator)
                y += 9
                continue
            }
            let mark = item.state == .on ? "✓  " : ""
            button(mark + item.title, tag: index, enabled: item.isEnabled, hasSubmenu: item.submenu != nil)
        }
        let height = min(area.height, y + 6)
        let x = anchor.x + width <= area.maxX ? anchor.x : anchor.x - width
        let frame = NSRect(x: min(max(x, area.minX), area.maxX - width),
                           y: min(max(anchor.y - height, area.minY), area.maxY - height),
                           width: width, height: height)
        setFrame(frame, display: true)
        scroll.frame = NSRect(origin: .zero, size: frame.size)
        rows.frame = NSRect(x: 0, y: 0, width: width, height: y + 6)
        scroll.documentView = rows
        rows.scroll(.zero)
    }

    @objc private func choose(_ sender: NSButton) {
        if sender.tag == -1 {
            path.removeLast()
            reload()
            return
        }
        guard let menu = path.last, let item = menu.item(at: sender.tag), item.isEnabled else { return }
        if let submenu = item.submenu {
            path.append(submenu)
            reload()
        } else {
            orderOut(nil)
            menu.performActionForItem(at: sender.tag)
        }
    }

    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}
