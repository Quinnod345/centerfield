import AppKit
import SwiftUI

extension EnvironmentValues {
    @Entry var mixEditor: CenterFieldViewModel?
}

struct Contact {
    let local: CGPoint
    let window: CGPoint
    let translation: CGSize
    let modifiers: NSEvent.ModifierFlags
    let clicks: Int
}

/// A patch jack must retain the entire pointer sequence when the cursor leaves
/// its bounds, including the first click in an inactive window. Cocoa's mouse
/// tracking supplies the original view with the drag and release events.
struct Grip: NSViewRepresentable {
    var cursor: NSCursor = .pointingHand
    var threshold: CGFloat = 4
    var identifier: String?
    var editsMix = false
    var cancelled: (() -> Void)?
    var click: ((Contact) -> Void)?
    var move: (Contact) -> Void
    var end: (Contact) -> Void

    func makeNSView(context: Context) -> GripView {
        let view = GripView(grip: self)
        view.model = context.environment.mixEditor
        view.interactive = context.environment.isEnabled
        return view
    }
    func updateNSView(_ v: GripView, context: Context) {
        v.model = context.environment.mixEditor
        v.interactive = context.environment.isEnabled
        v.handlers = self
    }
}

final class GripView: NSView {
    private static weak var active: GripView?
    weak var model: CenterFieldViewModel?
    var interactive = true {
        didSet {
            guard oldValue != interactive else { return }
            if !interactive && Self.active === self { Self.cancelActive() }
            window?.invalidateCursorRects(for: self)
        }
    }
    var handlers: Grip
    @discardableResult static func cancelActive() -> Bool {
        guard let view = active, view.start != nil else { return false }
        view.start = nil
        active = nil
        if view.handlers.editsMix { view.model?.finishPointerEdit(cancelled: true) }
        view.handlers.cancelled?()
        return true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil && Self.active === self { Self.cancelActive() }
        super.viewWillMove(toWindow: newWindow)
    }

    private var start: CGPoint?
    private var moved = false
    init(grip: Grip) {
        handlers = grip
        super.init(frame: .zero)
        identifier = grip.identifier.map(NSUserInterfaceItemIdentifier.init(rawValue:))
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { if interactive { addCursorRect(bounds, cursor: handlers.cursor) } }
    override func hitTest(_ point: NSPoint) -> NSView? { interactive ? super.hitTest(point) : nil }
    private func contact(_ event: NSEvent) -> Contact {
        let p = event.locationInWindow
        let top = CGPoint(x: p.x, y: (window?.contentView?.bounds.height ?? 0) - p.y)
        return Contact(local: convert(p, from: nil), window: top,
                       translation: CGSize(width: p.x - (start?.x ?? p.x), height: (start?.y ?? p.y) - p.y),
                       modifiers: event.modifierFlags, clicks: event.clickCount)
    }

    override func mouseDown(with event: NSEvent) {
        Self.cancelActive()
        Self.active = self
        model?.pointer.clear()
        if handlers.editsMix { model?.beginPointerEdit() }
        start = event.locationInWindow
        moved = handlers.threshold == 0
        if moved { handlers.move(contact(event)) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard start != nil else { return }
        let c = contact(event)
        if hypot(c.translation.width, c.translation.height) >= handlers.threshold { moved = true }
        if moved { handlers.move(c) }
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        let c = contact(event)
        start = nil
        Self.active = nil
        if moved { handlers.end(c) } else { handlers.click?(c) }
        if handlers.editsMix { model?.finishPointerEdit(cancelled: false) }
        moved = false
    }
}
