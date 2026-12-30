import AppKit

// Run in a logged-in Mac session. Events are sent only to this process's
// test panel; no global event injection, accessibility access or real prefs.
@main
@MainActor
final class PetMenuTests: NSObject {
    private let pet = PetView(frame: .zero)
    private lazy var stage = PetStagePanel(petView: pet)
    private var commands: [String] = []
    private var pats = 0

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        DispatchQueue.main.async { PetMenuTests().run() }
        app.run()
    }

    @discardableResult
    private func after(_ delay: TimeInterval, _ block: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in
            MainActor.assumeIsolated { block() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    @objc private func selectCommand(_ sender: NSMenuItem) {
        commands.append(sender.representedObject as! String)
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        menu.minimumWidth = 409
        menu.addItem(withTitle: "PawPet · 右键菜单测试", action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())
        let parent = menu.addItem(withTitle: "动作库", action: nil, keyEquivalent: "")
        let library = NSMenu()
        parent.submenu = library
        let command = library.addItem(withTitle: "思考冒泡", action: #selector(selectCommand(_:)), keyEquivalent: "")
        command.target = self
        command.representedObject = "thinking"
        command.state = .on
        return menu
    }

    private func event(_ type: NSEvent.EventType, control: Bool = false, dx: CGFloat = 0) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: pet.bounds.midX + dx, y: pet.bounds.midY),
                           modifierFlags: control ? [.control] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: stage.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    }

    private func click(on screen: NSScreen, control: Bool, loseMenu: Bool = false) {
        let area = screen.visibleFrame
        let size = PetPreferences.Size.xlarge.canvasSize
        stage.setFrame(NSRect(x: area.maxX - size.width - 4, y: area.midY - size.height / 2,
                              width: size.width, height: size.height), display: true)
        stage.orderFrontRegardless()
        let root = menu()
        pet.onContextMenu = { root }
        let down = event(control ? .leftMouseDown : .rightMouseDown, control: control)
        let anchor = stage.convertPoint(toScreen: down.locationInWindow)
        var reachedMenu = false
        var observations: [String] = []
        let probe = after(0.15) {
            let windows = NSApp.windows.filter { $0.isVisible && $0.level == .popUpMenu }
            precondition(!windows.contains { $0 is PetCommandPanel }, "Healthy menu was replaced")
            for window in windows {
                let point = NSPoint(x: window.frame.midX, y: window.frame.midY)
                let hit = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
                observations.append("#\(window.windowNumber) \(window.frame) hit=\(hit)")
                if area.contains(point) && windows.contains(where: { $0.windowNumber == hit }) {
                    reachedMenu = true
                }
            }
            if loseMenu {
                // Reproduce a menu that is still in AppKit's tracking loop but
                // no longer receives clicks. Do not cancel it from the test.
                for window in windows { window.ignoresMouseEvents = true }
            }
        }
        var cancelledByTest = false
        let deadline = after(loseMenu ? 2 : 0.48) {
            cancelledByTest = true
            root.cancelTrackingWithoutAnimation()
        }
        stage.sendEvent(down)
        deadline.invalidate()
        probe.invalidate()
        let context = "Control=\(control), anchor=\(anchor), windows=\(observations)"
        precondition(reachedMenu, "No clickable menu: \(context)")
        precondition(cancelledByTest != loseMenu, "Unexpected end of menu tracking: \(context)")
        if control { pet.mouseUp(with: event(.leftMouseUp)) }
        precondition(pats == 0 && commands.isEmpty, "Context click triggered an extra action")
    }

    private func checkRecovery(on screen: NSScreen) {
        let visible = NSApp.windows.compactMap { $0 as? PetCommandPanel }.filter(\.isVisible)
        precondition(visible.count == 1, "Expected one independent recovery panel")
        let panel = visible[0]
        precondition(screen.visibleFrame.contains(panel.frame))
        let point = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        precondition(NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == panel.windowNumber)
        panel.resignKey()
        precondition(panel.isVisible, "Losing key status alone must not dismiss the panel")
        func button(_ tag: Int) -> NSButton {
            let scroll = panel.contentView!.subviews.compactMap { $0 as? NSScrollView }.first!
            return scroll.documentView!.subviews.compactMap { $0 as? NSButton }.first { $0.tag == tag }!
        }
        precondition(!button(0).isEnabled)
        button(2).performClick(nil)
        precondition(button(0).title.contains("✓"))
        button(-1).performClick(nil)
        button(2).performClick(nil)
        button(0).performClick(nil)
        precondition(commands == ["thinking"] && !panel.isVisible)
        panel.present()
        panel.cancelOperation(nil)
        precondition(!panel.isVisible)
        panel.present()
        NSApp.sendEvent(event(.leftMouseDown))
        NSApp.sendEvent(event(.leftMouseUp))
        precondition(!panel.isVisible && pats == 1 && !pet.isDragging, "Outside click was lost")
        checkDragCancellation()
        stage.orderOut(nil)
        print("PASS: invisible menu recovery, focus loss, nested selection, cancellation and outside pat")
        exit(0)
    }

    private func checkDragCancellation() {
        var endings: [Bool] = []
        pet.onDragEnd = { endings.append($0) }
        pet.mouseDown(with: event(.leftMouseDown))
        pet.mouseDragged(with: event(.leftMouseDragged, dx: -12))
        precondition(pet.isDragging)
        pet.cancelPointer()
        pet.mouseUp(with: event(.leftMouseUp))
        precondition(endings == [true] && !pet.isDragging && pats == 1)
        pet.mouseDown(with: event(.leftMouseDown))
        pet.mouseDragged(with: event(.leftMouseDragged, dx: 12))
        pet.mouseUp(with: event(.leftMouseUp))
        precondition(endings == [true, false] && !pet.isDragging && pats == 1)
        print("PASS: cancelled drag, delayed mouse-up and subsequent normal drag")
    }

    private func run() {
        let screens = NSScreen.screens
        precondition(!screens.isEmpty, "Requires a logged-in desktop")
        pet.onPat = { [weak self] _, _ in self?.pats += 1 }
        for screen in screens {
            click(on: screen, control: false)
            click(on: screen, control: true)
            print("PASS: secondary click and Control-click on \(screen.frame)")
        }
        let screen = screens.max(by: { $0.frame.midY < $1.frame.midY })!
        click(on: screen, control: false, loseMenu: true)
        after(0.12) { self.checkRecovery(on: screen) }
    }
}
