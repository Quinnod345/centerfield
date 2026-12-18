import AppKit
import SwiftUI
import CenterFieldCore

@main @MainActor
struct CenterFieldApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = CenterFieldDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class StudioWindow: NSWindow {
    weak var model: CenterFieldViewModel?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53, GripView.cancelActive() { return }
        if event.type == .keyDown, attachedSheet == nil, !(firstResponder is NSTextView),
           let model, model.editor == nil, event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            if model.roomOpen {
                // The desk's keys rest while the room is open. Escape steps back out of it.
                if event.keyCode == 53 { model.leaveRoom(); return }
            } else if model.handle(key: event.keyCode, characters: event.charactersIgnoringModifiers,
                                   reverse: event.modifierFlags.contains(.shift)) {
                return
            }
        }
        super.sendEvent(event)
    }
}

extension CenterFieldViewModel {
    func handle(key: UInt16, characters: String?, reverse: Bool) -> Bool {
        if key == 53 { cancel(); return true }
        if key == 48, !field.paths.isEmpty {
            let n = field.paths.count
            let current = field.paths.firstIndex { $0.id == selectedPath?.id } ?? (reverse ? 0 : -1)
            select(.path(field.paths[(current + (reverse ? n - 1 : 1)) % n].id))
            return true
        }
        if characters?.lowercased() == "l", let selection { toggleListening(selection.point); return true }
        guard let p = selectedPath else { return false }
        if key == 51 || key == 117 { remove(p.id); return true }
        if key == 126 || key == 125 {
            adjustSelectedPath(key == 126 ? 1 : -1)
            return true
        }
        if characters?.lowercased() == "m" { changePath(p.id) { $0.muted.toggle() }; return true }
        return false
    }
}

@MainActor final class CenterFieldDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: StudioWindow?
    private var menus: StudioMenus?
    /// The frame to give back when the room closes, and the one it was grown to.
    private var lent: (from: NSRect, to: NSRect)?
    static let smallest = NSSize(width: 920, height: 600)
    private var escapeMonitor: Any?
    private lazy var panels = StudioPanels(model: model)
    private lazy var model: CenterFieldViewModel = {
        #if STUDIO_QA
            if let root = ReviewRun.directory {
                let file = ConfigurationStore(url: root.appendingPathComponent("configuration.json"))
                do { try ReviewRun.prepare(file) }
                catch {
                    try? error.localizedDescription.write(to: root.appendingPathComponent("error.txt"), atomically: true, encoding: .utf8)
                    exit(2)
                }
                let testID = Bundle.main.object(forInfoDictionaryKey: "CFReviewSession") as? String ?? "scratch"
                let preferences = UserDefaults(suiteName: "dev.centerfield.review.\(testID).\(root.lastPathComponent)")
                if ReviewRun.testingPanels {
                    return CenterFieldViewModel(store: file, observeLifecycle: false, devices: ReviewRun.fixtureInventory,
                                                review: true, preferenceStore: preferences)
                }
                return CenterFieldViewModel(store: file, review: true, preferenceStore: preferences)
            }
        #endif
        return CenterFieldViewModel()
    }()

    #if STUDIO_QA
        private var reviewRun: ReviewRun?
    #endif
    func applicationDidFinishLaunching(_ note: Notification) {
        let review = model.isReview
        NSApp.setActivationPolicy(review ? .accessory : .regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let w = StudioWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 700),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
        w.model = model
        w.title = review ? "CenterField Review" : "CenterField"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.backgroundColor = NSColor(white: 0.095, alpha: 1)
        w.isReleasedWhenClosed = false
        w.minSize = Self.smallest
        w.delegate = self
        let view = NSHostingView(rootView: StudioView(model: model).environment(\.mixEditor, model))
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53, MainActor.assumeIsolated({ GripView.cancelActive() }) { return nil }
            return event
        }
        view.sizingOptions = []
        w.contentView = view
        w.center()
        if !review { w.setFrameAutosaveName("CenterField Desk") }
        window = w
        panels.desk = w
        model.present = { [weak self] panel in self?.panels.show(panel) }
        model.roomChanged = { [weak self] open in self?.fit(room: open) }
        let commands = StudioMenus(model: model, desk: w, panels: panels)
        menus = commands
        commands.install()
        if NSApp.isActive && !review { w.makeKeyAndOrderFront(nil) }
        else { w.orderBack(nil) }
        #if STUDIO_QA
            if review { reviewRun = ReviewRun(window: w, model: model, menus: commands) }
        #endif
    }

    /// The room needs more space than the smallest desk. Grow just enough
    /// while it is open, then hand the old frame back if nobody resized since.
    private func fit(room open: Bool) {
        guard let w = window else { return }
        let move = { (frame: NSRect) in
            if DeskMotion.still(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) || self.model.isReview {
                w.setFrame(frame, display: true)
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = DeskMotion.grow
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    w.animator().setFrame(frame, display: true)
                }
            }
        }
        if open {
            let need = RoomSpan.window
            w.minSize = need
            guard !w.styleMask.contains(.fullScreen), w.frame.width < need.width || w.frame.height < need.height else { return }
            let from = w.frame
            var to = from
            to.size = NSSize(width: max(from.width, need.width), height: max(from.height, need.height))
            // Keep the title bar where it is and grow down and to both sides.
            to.origin.x = from.midX - to.width / 2
            to.origin.y = from.maxY - to.height
            if let screen = (w.screen ?? NSScreen.main)?.visibleFrame {
                to.origin.x = min(max(to.origin.x, screen.minX), max(screen.minX, screen.maxX - to.width))
                to.origin.y = min(max(to.origin.y, screen.minY), max(screen.minY, screen.maxY - to.height))
            }
            lent = (from, to)
            move(to)
        } else {
            w.minSize = Self.smallest
            if let lent, !w.styleMask.contains(.fullScreen), w.frame.size == lent.to.size {
                var back = lent.from
                // Follow the window if it was moved while the room was open.
                back.origin.x += w.frame.midX - lent.to.midX
                back.origin.y += w.frame.maxY - lent.to.maxY
                move(back)
            }
            lent = nil
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window?.makeKeyAndOrderFront(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationDidResignActive(_ note: Notification) {
        GripView.cancelActive()
        model.pointer.clear()
    }

    func windowDidResignKey(_ notification: Notification) {
        model.pointer.clear()
    }

    func windowWillClose(_ notification: Notification) {
        GripView.cancelActive()
        model.pointer.clear()
        model.closeRoom()
        model.closeDesk()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        GripView.cancelActive()
        model.shutdown()
        menus?.uninstall()
    }
}
