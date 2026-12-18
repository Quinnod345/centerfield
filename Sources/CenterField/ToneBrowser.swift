import SwiftUI
import CenterFieldCore

struct TonePreview: Equatable {
    let name: String
    let detail: String
    let eq: Equalizer
}

struct CurveThumbnail: View {
    let eq: Equalizer
    var active = false
    var body: some View {
        Canvas { context, size in
            let response = eq.response()
            let path = Path { p in
                for i in 0...72 {
                    let freq = 20 * pow(1000, Double(i)/72)
                    let db = response.decibels(at: freq)
                    let point = CGPoint(x: CGFloat(i) * size.width / 72,
                                        y: size.height * (0.44 - min(0.38, max(-0.48, db / 18))))
                    if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
                }
            }
            context.stroke(path, with: .color(active ? Ink.accent : Ink.label), style: .init(lineWidth: 1.35, lineJoin: .round))
        }.accessibilityHidden(true)
    }
}

struct ToneBrowser: View {
    @ObservedObject var model: CenterFieldViewModel
    let target: EQTarget
    let eq: Equalizer
    @Binding var preview: TonePreview?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var saving = false
    @State private var name = ""
    @State private var error: String?
    @State private var focus = 0
    @State private var search = ""
    @State private var category: SoundFamily?
    @State private var candidate: TonePreview?
    @State private var hoverID: String?
    @State private var savedOnly = false
    @State private var focusedOnly: Bool?
    private var focused: Bool { focusedOnly ?? model.preferences.suggestOnly }

    var body: some View {
        let context = SoundContext(target: target, field: model.field, inventory: model.inventory)
        let suggestions = context.suggestions(history: model.toneHistory)
        let curating = category == nil && !savedOnly && search.isEmpty
        let saved = (model.document.tones?.saved ?? []).filter { (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) && category == nil }
        let shown = SoundPreset.all.filter { preset in
            (!curating || (!focused && !suggestions.contains(preset))) && !savedOnly &&
            (category == nil || preset.family == category) &&
            (search.isEmpty || [preset.name, preset.detail, preset.family.title].joined(separator: " ").localizedCaseInsensitiveContains(search))
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Text(saving ? "Save EQ" : "Presets").font(.system(size: 15, weight: .semibold))
                Spacer()
                if saving {
                    CurveThumbnail(eq: eq, active: true).frame(width: 58, height: 25).accessibilityHidden(true)
                } else {
                    Button { clear(); name = ""; error = nil; saving = true } label: {
                        Label("Save", systemImage: "plus").font(.system(size: 12))
                    }
                    .buttonStyle(TactileButton(quiet: true, height: 25)).accessibilityLabel("Save EQ")
                }
            }.padding(.horizontal, 16).padding(.top, 15)
            Group {
                if saving {
                    saveForm
                } else {
                    HStack(spacing: 6) {
                        DeskField(prompt: "Search curves", text: $search, search: true)
                        DeskPicker(label: "Filter presets", value: category?.title, face: .more, width: 206,
                                   choices: categories).frame(width: 29)
                    }
                }
            }
            .padding(.horizontal, 13).padding(.top, 10).padding(.bottom, 12)
            DividerLine()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if curating {
                        label("For \(context.reason)")
                        ForEach(suggestions) { preset in presetRow(preset) }
                    }
                    if !saved.isEmpty {
                        label("Saved")
                        ForEach(saved) { item in
                            let tone = TonePreview(name: item.name, detail: "Saved curve", eq: item.eq)
                            row(id: item.id.uuidString, tone: tone) { model.changeEQ(target) { $0 = item.eq } }
                                .contextMenu {
                                    Button("Delete saved EQ") { model.deleteTone(item.id) }
                                }
                        }
                    }
                    ForEach(SoundFamily.allCases, id: \.self) { group in
                        let choices = shown.filter { $0.family == group }
                        if !choices.isEmpty {
                            label(group.title)
                            ForEach(choices) { item in presetRow(item) }
                        }
                    }
                    if shown.isEmpty && saved.isEmpty && !curating {
                        Text(savedOnly ? "Save an EQ curve to use it on any channel." : "No matching curves.")
                            .font(.system(size: 12)).foregroundStyle(Ink.label).padding(12)
                    }
                }.padding(.horizontal, 9).padding(.bottom, 14)
            }.id("\(category?.rawValue ?? "*")-\(savedOnly)-\(search)")
            .disabled(saving).opacity(saving ? 0.52 : 1)
            if !saving && (category != nil || savedOnly || focused) {
                DividerLine()
                Button("Show all presets") { category = nil; savedOnly = false; focusedOnly = false; search = "" }
                    .buttonStyle(TactileButton(quiet: true)).padding(5)
            }
        }
        .animation(reduced ? nil : DeskMotion.toggle, value: saving)
        .onChange(of: search) { _, _ in clear() }
        .onChange(of: category) { _, _ in clear() }
        .onChange(of: model.preferences.suggestOnly) { _, _ in focusedOnly = nil; clear() }
        .onChange(of: focusedOnly) { _, _ in clear() }
        .onChange(of: savedOnly) { _, _ in clear() }
        .onDisappear { clear() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in clear() }
        .task(id: candidate) {
            guard let pick = candidate, pick.eq != eq else { preview = nil; return }
            do { try await Task.sleep(for: .milliseconds(115)) } catch { return }
            if !Task.isCancelled { preview = pick }
        }
    }
    private var saveForm: some View {
        VStack(alignment: .leading, spacing: 9) {
            DeskField(prompt: "Curve name", text: $name, focusRequest: focus)
                .onSubmit(save)
                .onChange(of: name) { _, _ in error = nil }
            if let error {
                Text(error).font(.system(size: 11.5)).foregroundStyle(Ink.bright)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Cancel") { saving = false }.buttonStyle(TactileButton(quiet: true, height: 28))
                Spacer()
                Button("Save", action: save).buttonStyle(TactileButton(primary: true, height: 28))
                    .accessibilityLabel("Save curve")
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.onAppear { focus += 1 }
        .onExitCommand { saving = false }
    }

    private func save() {
        guard saving else { return }
        guard model.storeSound(name, for: target) else {
            error = "Enter a unique name of up to 48 characters."
            focus += 1
            return
        }
        search = ""
        category = nil
        savedOnly = true
        saving = false
    }

    private func clear() { preview = nil; candidate = nil; hoverID = nil }
    private var categories: [DeskChoice] {
        [DeskChoice(id: "all", title: "All curves", checked: category == nil && !savedOnly && !focused) {
            category = nil; savedOnly = false; focusedOnly = false; search = ""
        }, DeskChoice(id: "suggest", title: "Suggested and saved", checked: category == nil && !savedOnly && focused) {
            category = nil; savedOnly = false; focusedOnly = true; search = ""
        },
         DeskChoice(id: "saved", title: "Saved", checked: savedOnly) { category = nil; savedOnly = true }] +
        SoundFamily.allCases.map { group in
            DeskChoice(id: group.rawValue, title: group.title, checked: category == group) {
                category = group; savedOnly = false
            }
        }
    }
    private func label(_ name: String) -> some View {
        LabelPlate(name).lineLimit(1).truncationMode(.middle).padding(.leading, 8).padding(.top, 14).padding(.bottom, 5)
    }
    private func presetRow(_ preset: SoundPreset) -> some View {
        row(id: preset.id, tone: .init(name: preset.name, detail: preset.detail, eq: preset.eq)) {
            model.applySound(preset, to: target)
        }
    }
    private func row(id: String, tone: TonePreview, apply: @escaping () -> Void) -> some View {
        let active = tone.eq == eq
        let near = hoverID == id
        return Button { clear(); apply() } label: {
            HStack(spacing: 9) {
                CurveThumbnail(eq: tone.eq, active: active || near).frame(width: 36, height: 20)
                    .padding(.horizontal, 4).background(Recess(radius: 4))
                Text(tone.name).font(.system(size: 12.4, weight: active ? .semibold : .medium))
                    .lineLimit(1).foregroundStyle(active ? Ink.bright : near ? Ink.paper : Ink.label)
                Spacer(minLength: 0)
                if active { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Ink.accent) }
            }
            .padding(.horizontal, 8).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? Ink.accent.opacity(0.10) : .white.opacity(near ? 0.07 : 0)))
            .contentShape(.rect)
        }
        .buttonStyle(DeskPress(lightsOnHover: false))
        .onHover { inside in
            guard !saving else { return }
            if inside { hoverID = id; candidate = tone }
            else if hoverID == id { hoverID = nil; candidate = nil }
        }
        .accessibilityLabel(tone.name).accessibilityHint(tone.detail)
        .accessibilityAddTraits(active ? .isSelected : []).help(tone.detail)
    }
}
