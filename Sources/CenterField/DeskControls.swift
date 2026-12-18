import SwiftUI

/// Buttons with their own face (a socket, tile, or icon) keep their hit area when pressed.
struct DeskPress: ButtonStyle {
    var lightsOnHover = true
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(enabled && configuration.isPressed ? -0.09 : (enabled && over ? 0.065 : 0))
            .onHover { if lightsOnHover { over = $0 } }
            .opacity(enabled ? 1 : 0.43)
    }
}

struct DeskSwitch: ToggleStyle {
    var iconOnly = false
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 10) {
                if !iconOnly {
                    configuration.label.font(.system(size: 13, weight: .medium))
                }
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Recess(radius: 11)
                    Capsule().fill(configuration.isOn ? Ink.accent : .white.opacity(0.055))
                        .padding(2)
                    Circle()
                        .fill(.linearGradient(colors: [Color(white: 0.99), Color(white: 0.71)],
                                              startPoint: .top, endPoint: .bottom))
                        .overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: 0.7))
                        .overlay(Capsule().fill(.black.opacity(0.35)).frame(width: 1.3, height: 7))
                        .shadow(color: .black.opacity(0.55), radius: 1.25, y: 1)
                        .frame(width: 16, height: 16).padding(3)
                }
                .frame(width: 39, height: 22)
                .overlay(Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.5 : hover && enabled ? 0.26 : 0), lineWidth: 1))
                .animation(reduced ? nil : DeskMotion.toggle, value: configuration.isOn)
            }.frame(minHeight: 26).contentShape(.rect)
        }
        .buttonStyle(DeskPress(lightsOnHover: false))
        .onHover { hover = $0 }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.labelsHidden().toggleStyle(.switch)
        }
    }
}

protocol DeskTab: Hashable, CaseIterable where AllCases == [Self] {
    var title: String { get }
    var symbol: String { get }
}

struct DeskTabs<T: DeskTab>: View {
    let name: String
    @Binding var selection: T
    @Namespace private var track
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var focus: T?
    @Environment(\.isEnabled) private var enabled
    @State private var hover: T?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(T.allCases, id: \.self) { item in
                let selected = selection == item
                Button { selection = item } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(selected ? Ink.bright : Ink.secondary)
                        Text(item.title).lineLimit(1)
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(selected || enabled && hover == item ? Ink.paper : Ink.label)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .background {
                        if selected {
                            Surface(radius: 7, raised: true)
                                .matchedGeometryEffect(id: "selector", in: track)
                        } else if enabled && hover == item {
                            RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.055))
                        }
                    }.contentShape(.rect)
                }
                .buttonStyle(DeskPress(lightsOnHover: false)).focused($focus, equals: item)
                .onHover { over in
                    if over { hover = item } else if hover == item { hover = nil }
                }
                .onKeyPress(.leftArrow) { move(-1); return .handled }
                .onKeyPress(.rightArrow) { move(1); return .handled }
                .accessibilityLabel(item.title).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3).background(Recess(radius: 10))
        .animation(reduced ? nil : DeskMotion.toggle, value: selection)
        .accessibilityElement(children: .contain).accessibilityLabel(name)
    }

    private func move(_ delta: Int) {
        let values = T.allCases
        guard let current = values.firstIndex(of: focus ?? selection) else { return }
        selection = values[(current + delta + values.count) % values.count]
        focus = selection
    }
}

/// Draw the bezel here. The field editor still owns selection, typing, undo and IME.
struct DeskField: View {
    let prompt: String
    @Binding var text: String
    var symbol: String?
    var search = false
    var focusRequest = 0
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    @FocusState private var editing: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        HStack(spacing: 8) {
            if let icon = search ? "magnifyingglass" : symbol {
                Image(systemName: icon).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(editing ? Ink.bright : Ink.secondary).accessibilityHidden(true)
            }
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundColor(Ink.secondary))
                .textFieldStyle(.plain).font(.system(size: 13))
                .foregroundStyle(Ink.paper).focused($editing).accessibilityLabel(prompt)
                .onChange(of: focusRequest) { editing = true }
            if search && !text.isEmpty {
                ToolButton("xmark.circle.fill", "Clear search", size: 20) { text = ""; editing = true }
            }
        }
        .padding(.horizontal, 11).frame(height: 34)
        .background(Recess(radius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(editing ? Ink.accent : Ink.label.opacity(contrast == .increased ? 0.7 : over && enabled ? 0.38 : 0.1), lineWidth: 1.25)
            .allowsHitTesting(false))
        .contentShape(.rect).onHover { over = $0 }.onTapGesture { editing = true }
    }
}

struct SwitchingIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: reduced)) { clock in
            HStack(spacing: 2) {
                ForEach(0 ..< 3, id: \.self) { i in
                    let t = clock.date.timeIntervalSinceReferenceDate * 11 + Double(i) * 1.7
                    Capsule().frame(width: 2, height: reduced ? 8 : 8 + sin(t) * 4)
                }
            }.frame(width: 12, height: 14)
        }.accessibilityHidden(true)
    }
}
