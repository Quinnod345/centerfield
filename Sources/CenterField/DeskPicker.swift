import CenterFieldCore
import SwiftUI

/// Stable identity matters while devices appear or disappear with the picker open.
struct DeskChoice: Identifiable {
    let id: String
    let title: String
    var symbol: String? = nil
    var detail: String? = nil
    var section: String? = nil
    var annotation: String? = nil
    var checked = false
    var preview: String? = nil
    var curve: Equalizer? = nil
    var enabled = true
    var action: @MainActor () -> Void
}

struct DeskPicker: View {
    enum Face { case raised, recessed, quiet, more }
    let label: String
    var value: String?
    var symbol: String?
    var face = Face.raised
    var width: CGFloat = 240
    var note: String?
    var choices: [DeskChoice]
    @State private var open = false
    @State private var inside = false
    @Environment(\.isEnabled) private var enabled
    private var hover: Bool { enabled && inside }
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 7) {
                if face == .more {
                    Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
                        .frame(width: 24, height: 20)
                } else {
                    if let symbol {
                        Image(systemName: symbol).foregroundStyle(open ? Ink.bright : Ink.label)
                    }
                    Text(value ?? label).lineLimit(1).truncationMode(.middle)
                    if face != .quiet { Spacer(minLength: 0) }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(open ? 180 : 0))
                        .foregroundStyle(open ? Ink.bright : Ink.label)
                }
            }
            .font(.system(size: face == .quiet ? 12 : 12.5, weight: .medium))
            .foregroundStyle(hover || open || face == .raised || face == .recessed ? Ink.paper : Ink.label)
            .padding(.horizontal, face == .more ? 0 : 11)
            .frame(height: face == .more ? 22 : 32)
            .background {
                switch face {
                case .raised: Surface(radius: 8, selected: open, raised: hover)
                case .recessed: Recess(radius: 8)
                case .more, .quiet:
                    RoundedRectangle(cornerRadius: 6).fill(.white.opacity(hover || open ? 0.085 : 0))
                }
            }
            .overlay {
                if face == .recessed && (open || hover) {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(open ? Ink.accent : Ink.secondary.opacity(0.5))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(DeskPress(lightsOnHover: false)).onHover { inside = $0 }
        .animation(reduced ? nil : DeskMotion.toggle, value: open)
        .accessibilityLabel(label).accessibilityValue(value ?? "")
        .help(value.map { "\(label) · \($0)" } ?? label)
        .onKeyPress(.downArrow) { open = true; return .handled }
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ChoiceList(choices: choices, note: note) { choice in
                open = false
                choice.action()
            }.frame(width: width)
        }
    }
}

private struct ChoiceList: View {
    var choices: [DeskChoice]
    var note: String?
    var choose: (DeskChoice) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var cursor: String?
    @State private var pointed: String?
    private var candidate: String? { pointed ?? cursor }
    @FocusState private var focused: Bool

    private func heading(_ item: DeskChoice) -> String? {
        guard let section = item.section,
              let index = choices.firstIndex(where: { $0.id == item.id }),
              index == 0 || choices[index - 1].section != section else { return nil }
        return section
    }

    private var height: CGFloat {
        min(416, choices.reduce(0) { total, item in
            total + (heading(item) == nil ? 0 : 28) + (item.detail == nil ? 32 : 44)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !choices.isEmpty {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(choices) { option in
                                if let section = heading(option) {
                                    LabelPlate(section).padding(.horizontal, 10).frame(height: 28)
                                }
                                row(option).id(option.id)
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: height)
                    .onChange(of: cursor) { _, next in
                        if pointed == nil, let next { scroll.scrollTo(next) }
                    }
                    .onAppear {
                        focused = true
                        cursor = choices.first(where: { $0.checked && $0.enabled })?.id ?? choices.first(where: \.enabled)?.id
                    }
                    .focusable().focusEffectDisabled().focused($focused)
                    .onKeyPress(.upArrow) { step(-1); return .handled }
                    .onKeyPress(.downArrow) { step(1); return .handled }
                    .onKeyPress(.return) {
                        if let current = choices.first(where: { $0.enabled && $0.id == candidate }) { choose(current) }
                        return .handled
                    }
                    .onKeyPress(characters: .alphanumerics) { key in
                        if let item = choices.first(where: { $0.enabled && $0.title.localizedLowercase.hasPrefix(key.characters.lowercased()) }) {
                            pointed = nil
                            cursor = item.id
                            return .handled
                        }
                        return .ignored
                    }
                }
            }
            if let note {
                if !choices.isEmpty { DividerLine().padding(.top, 6) }
                if choices.contains(where: { $0.preview != nil }) {
                    let choice = choices.first(where: { $0.id == candidate })
                    Text(choice?.preview ?? note).font(.system(size: 12)).foregroundStyle(Ink.label)
                        .lineLimit(1).minimumScaleFactor(0.88).frame(height: 16, alignment: .leading).padding(10)
                } else {
                    Text(note).font(.system(size: 12)).foregroundStyle(Ink.label)
                        .fixedSize(horizontal: false, vertical: true).padding(10)
                }
            }
        }
        .padding(6).foregroundStyle(Ink.paper).background(Ink.slab)
        .onExitCommand { dismiss() }
    }

    private func row(_ option: DeskChoice) -> some View {
        Button { choose(option) } label: {
            HStack(spacing: 9) {
                if let curve = option.curve {
                    CurveThumbnail(eq: curve, active: candidate == option.id || option.checked)
                        .frame(width: 38, height: 22).padding(.horizontal, 4)
                        .background(Recess(radius: 5)).accessibilityHidden(true)
                } else if let symbol = option.symbol {
                    Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                        .frame(width: 21).foregroundStyle(option.checked ? Ink.bright : Ink.label)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(option.title).font(.system(size: 13, weight: .medium))
                    if let detail = option.detail {
                        Text(detail).font(.system(size: 11.5)).foregroundStyle(Ink.label)
                    }
                }.lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if let annotation = option.annotation {
                    Text(annotation).font(Ink.mono(11)).foregroundStyle(Ink.label).fixedSize()
                }
                if option.checked {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Ink.bright)
                }
            }
            .padding(.horizontal, 10).frame(height: option.detail == nil ? 32 : 44)
            .background(.white.opacity(option.enabled && candidate == option.id ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(DeskPress(lightsOnHover: false)).disabled(!option.enabled)
        .onHover { inside in
            guard option.enabled else { return }
            if inside { pointed = option.id }
            else if pointed == option.id { pointed = nil }
        }
        .accessibilityLabel(option.title).accessibilityHint(option.detail ?? option.annotation ?? "")
        .accessibilityAddTraits(option.checked ? .isSelected : [])
        .help([option.title, option.detail, option.annotation].compactMap { $0 }.joined(separator: " · "))
    }

    private func step(_ delta: Int) {
        let available = choices.filter(\.enabled)
        guard !available.isEmpty else { return }
        let current = available.firstIndex { $0.id == candidate } ?? (delta == 1 ? -1 : 0)
        pointed = nil
        cursor = available[(current + available.count + delta) % available.count].id
    }
}
