import AppKit
import SwiftUI

struct PanelHeading: View {
    let title: String
    var body: some View {
        ZStack {
            Color.clear.contentShape(.rect).gesture(WindowDragGesture())
            Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
        }.frame(height: 54)
    }
}

@MainActor final class StudioPanels: NSObject, NSWindowDelegate {
    private enum Kind { case about, settings, help, equalizer }
    private var windows: [Kind: NSWindow] = [:]
    let guide = GuideReader()
    var room: RoomEditor { model.room }
    /// The room opens inside this window.
    weak var desk: NSWindow?
    let model: CenterFieldViewModel
    init(model: CenterFieldViewModel) { self.model = model }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        GripView.cancelActive()
        if w === windows[.equalizer] { model.equalizerTarget = nil }
    }

    var helpFocused: Bool { windows[.help]?.isKeyWindow == true }
    var eqWindow: NSWindow? { windows[.equalizer] }
    var currentHelpWindow: NSWindow? { windows[.help] }

    func show(_ panel: StudioPanel) {
        switch panel {
        case .room:
            if let desk {
                if desk.isMiniaturized { desk.deminiaturize(nil) }
                if !model.isReview { NSApp.activate(); desk.makeKeyAndOrderFront(nil) }
            }
            model.openRoom()
        case .equalizer(let target):
            guard target.equalizer(in: model.field) != nil else { return }
            model.stopChannelTest()
            model.equalizerTarget = target
            open(.equalizer, title: "Equalizer", size: NSSize(width: 915, height: 596)) {
                EqualizerPanel(model: model)
            }
        case .settings:
            open(.settings, title: "Settings", size: NSSize(width: 532, height: 414)) {
                SettingsView(model: model)
            }
        case .about:
            open(.about, title: "About CenterField", size: NSSize(width: 424, height: 374)) {
                AboutView(model: model)
            }
        case .help(let topic):
            guide.visit(topic)
            openHelp()
        }
    }

    func search(_ query: String) {
        guide.search(query)
        openHelp()
        guide.focusSearch()
    }

    private func openHelp() {
        open(.help, title: "CenterField Help", size: NSSize(width: 868, height: 612)) {
            GuideView(reader: guide)
        }
    }

    private func open<Content: View>(_ kind: Kind, title: String, size: NSSize, @ViewBuilder content: () -> Content) {
        let window: NSWindow
        if let last = windows[kind] {
            window = last
        } else {
            var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            if [.help, .equalizer].contains(kind) { style.insert(.resizable) }
            window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
            window.title = title
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.isReleasedWhenClosed = false
            window.backgroundColor = NSColor(white: 0.10, alpha: 1)
            let root = content().foregroundStyle(Ink.paper).tint(Ink.accent)
                .environment(\.colorScheme, .dark).ignoresSafeArea()
            let host = NSHostingView(rootView: root.environment(\.mixEditor, model))
            host.sizingOptions = []
            window.contentView = host
            window.center()
            if kind == .help {
                window.minSize = NSSize(width: 710, height: 450)
                if !model.isReview { window.setFrameAutosaveName("CenterField Help") }
            }
            if kind == .equalizer {
                window.minSize = NSSize(width: 810, height: 527)
                if !model.isReview { window.setFrameAutosaveName("CenterField " + title) }
                window.delegate = self
            }
            windows[kind] = window
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        if model.isReview {
            window.orderBack(nil)
            window.makeKey()
        } else {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }
}

struct BuildInfo: Equatable {
    let version: String
    let build: String
    init(bundle: Bundle = .main) {
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
        build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Local"
    }
    var description: String { "CenterField \(version) (\(build))" }
}

private struct AboutView: View {
    @ObservedObject var model: CenterFieldViewModel
    private let info = BuildInfo()
    @State private var license = false
    @State private var copied = false
    @State private var clearTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 32).contentShape(.rect).gesture(WindowDragGesture())
            ZStack {
                AboutWires().accessibilityHidden(true)
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().interpolation(.high).frame(width: 135, height: 135)
                    .shadow(color: .black.opacity(0.36), radius: 7, y: 5)
                    .accessibilityHidden(true)
            }.frame(height: 136).contentShape(.rect).gesture(WindowDragGesture())
            Text("CenterField").font(.system(size: 28, weight: .bold)).tracking(-0.9).padding(.top, 5)
            Button {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                copied = pasteboard.setString(info.description, forType: .string)
                clearTask?.cancel()
                clearTask = Task {
                    try? await Task.sleep(for: .seconds(1.8))
                    if !Task.isCancelled { copied = false }
                }
            } label: {
                HStack(spacing: 7) {
                    Text("Version \(info.version)  (\(info.build))").font(Ink.mono(12))
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11))
                }.foregroundStyle(copied ? Ink.bright : Ink.label).frame(height: 26).contentShape(.rect)
            }.buttonStyle(DeskPress()).help("Copy version").accessibilityLabel("Copy version")
                .accessibilityValue(copied ? "Copied" : info.description)
            Text("Audio routing and mixing for Mac").font(.system(size: 13.5)).foregroundStyle(Ink.paper)
                .padding(.top, 15)
            Text("© 2026 Quinn O’Donnell").font(.system(size: 12)).foregroundStyle(Ink.label).padding(.top, 6)
            Spacer()
            DividerLine()
            HStack {
                Button("License") { license = true }.buttonStyle(TactileButton(quiet: true))
                    .popover(isPresented: $license) { LicenseView() }
                Spacer()
                Button("CenterField Help") { model.present(.help(.start)) }.buttonStyle(TactileButton())
            }.padding(.horizontal, 20).frame(height: 66).background(Ink.slab)
        }
        .background(DeskGrid())
        .onDisappear { clearTask?.cancel(); copied = false }
    }
}

/// The three tracks line up with the cables engraved on the application icon.
private struct AboutWires: View {
    var body: some View {
        Canvas { context, size in
            for i in -1 ... 1 {
                var path = Path()
                let mid = size.height / 2 + CGFloat(i) * 16
                for sign: CGFloat in [-1, 1] {
                    let inner = size.width / 2 + sign * 37
                    let edge = size.width / 2 + sign * size.width / 2
                    let y = mid - sign * 11
                    path.move(to: CGPoint(x: inner, y: y))
                    path.addCurve(to: CGPoint(x: edge, y: mid + sign * 18),
                                  control1: CGPoint(x: inner + 70 * sign, y: y),
                                  control2: CGPoint(x: edge - 73 * sign, y: mid + sign * 18))
                }
                context.stroke(path, with: .color(.black.opacity(0.9)), lineWidth: 6)
                let color = i == 0 ? Ink.accent : Ink.label
                let shading = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [color.opacity(0.12), color, color.opacity(0.12)]),
                    startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
                context.stroke(path, with: shading, lineWidth: 3.3)
            }
        }
    }
}

private struct LicenseView: View {
    @Environment(\.dismiss) private var dismiss
    private let license = Bundle.main.url(forResource: "LICENSE", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "MIT License"
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                Text(license).font(.system(size: 12)).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(TactileButton()).keyboardShortcut(.cancelAction)
            }
        }.padding(18).frame(width: 460, height: 390).foregroundStyle(Ink.paper).background(Ink.slab)
    }
}
