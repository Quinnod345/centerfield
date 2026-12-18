import SwiftUI

@MainActor final class GuideReader: ObservableObject {
    struct Place: Equatable {
        var topic: HelpTopic?
        var query = ""
    }
    @Published private(set) var place = Place(topic: .start)
    @Published private(set) var focusRequest = 0
    @Published private(set) var scrollRequest = 0
    private var past: [Place] = []
    private var future: [Place] = []
    var canGoBack: Bool { !past.isEmpty }
    var canGoForward: Bool { !future.isEmpty }
    var hasQuery: Bool { !place.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var results: [HelpTopic] { Guide.shared.search(place.query) }
    func focusSearch() { focusRequest += 1 }
    func visit(_ topic: HelpTopic, keepQuery: Bool = false) {
        let next = Place(topic: topic, query: keepQuery ? place.query : "")
        if place != next {
            past.append(place)
            if past.count > 80 { past.removeFirst() }
            future.removeAll()
            place = next
        }
        scrollRequest += 1
    }
    func back() {
        guard let previous = past.popLast() else { return }
        future.append(place)
        place = previous
        scrollRequest += 1
    }
    func forward() {
        guard let next = future.popLast() else { return }
        past.append(place)
        place = next
        scrollRequest += 1
    }
    func search(_ text: String) {
        let matches = Guide.shared.search(text)
        if !hasQuery, !text.isEmpty { past.append(place) }
        future.removeAll()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            place = Place(topic: place.topic ?? past.last?.topic ?? .start)
        } else {
            place = Place(topic: matches.first, query: text)
        }
        scrollRequest += 1
    }
    func move(_ delta: Int) {
        let hits = results
        guard let current = place.topic, let index = hits.firstIndex(of: current), hits.indices.contains(index + delta) else { return }
        place.topic = hits[index + delta]
        scrollRequest += 1
    }
}

struct GuideView: View {
    @ObservedObject var reader: GuideReader
    @State private var hover: HelpTopic?
    @State private var width: CGFloat = 0
    private let sidebarWidth: CGFloat = 228

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.clear.contentShape(.rect).gesture(WindowDragGesture())
                HStack(spacing: 4) {
                    ToolButton("chevron.left", "Back") { reader.back() }.disabled(!reader.canGoBack)
                    ToolButton("chevron.right", "Forward") { reader.forward() }.disabled(!reader.canGoForward)
                    ToolButton("house", "Help home") { reader.visit(.start) }
                    Spacer()
                    DeskField(prompt: "Search CenterField Help", text: Binding(get: { reader.place.query }, set: reader.search),
                              search: true, focusRequest: reader.focusRequest)
                        .frame(width: 245)
                        .onKeyPress(.downArrow) { reader.move(1); return .handled }
                        .onKeyPress(.upArrow) { reader.move(-1); return .handled }
                        .onSubmit { if let hit = reader.place.topic { reader.visit(hit) } }
                }.padding(.leading, 86).padding(.trailing, 15)
                if width >= 790 {
                    Text("CenterField Help").font(.system(size: 14, weight: .semibold))
                        .accessibilityAddTraits(.isHeader).allowsHitTesting(false)
                }
            }.frame(height: 60).background(Ink.slab)
            DividerLine()
            HStack(spacing: 0) {
                sidebar.frame(width: sidebarWidth)
                Rectangle().fill(Ink.seam).frame(width: 1)
                if let topic = reader.place.topic, let article = Guide.shared.articles[topic] {
                    GuidePage(reader: reader, article: article)
                } else {
                    VStack(spacing: 15) {
                        Image(systemName: "magnifyingglass").font(.system(size: 28)).foregroundStyle(Ink.secondary)
                        Text(reader.place.topic == nil ? "No matching topics" : "Guide unavailable").font(.title3.bold())
                        if reader.place.topic == nil {
                            Text("Try “microphone”, “presets” or “no sound”.").foregroundStyle(Ink.label)
                            Button("Clear and browse all topics") { reader.visit(.start) }.buttonStyle(TactileButton())
                        } else {
                            Text("Check that you opened the complete CenterField app.").foregroundStyle(Ink.label)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.dark)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var sidebar: some View {
        let results = reader.results
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if reader.hasQuery {
                        LabelPlate("\(results.count) \(results.count == 1 ? "result" : "results")")
                            .padding(.leading, 10).padding(.vertical, 8)
                    }
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, topic in
                        if !reader.hasQuery && (index == 0 || results[index - 1].group != topic.group) {
                            LabelPlate(topic.group).padding(.leading, 10)
                                .padding(.top, index == 0 ? 9 : 17).padding(.bottom, 5)
                        }
                        sidebarRow(topic).id(topic)
                    }
                }.padding(10)
            }
            .background(Ink.slab.mix(with: .black, by: 0.21))
            .onChange(of: reader.scrollRequest, initial: true) { _, _ in
                if let topic = reader.place.topic { proxy.scrollTo(topic) }
            }
        }
    }

    private func sidebarRow(_ topic: HelpTopic) -> some View {
        let active = reader.place.topic == topic
        return Button { reader.visit(topic, keepQuery: true) } label: {
            HStack(spacing: 8) {
                Image(systemName: topic.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18).foregroundStyle(active ? Ink.bright : Ink.secondary)
                Text(topic.rawValue).font(.system(size: 12.5, weight: .medium)).foregroundStyle(active ? Ink.paper : Ink.label)
                    .lineLimit(1).minimumScaleFactor(0.92)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9).frame(height: 32)
            .background {
                if active { Surface(radius: 7, raised: true) }
                else if hover == topic { RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.06)) }
            }
            .contentShape(.rect)
        }.buttonStyle(DeskPress(lightsOnHover: false)).accessibilityLabel(topic.rawValue)
            .accessibilityAddTraits(active ? .isSelected : [])
            .onHover { over in if over { hover = topic } else if hover == topic { hover = nil } }
    }
}

private struct GuidePage: View {
    @ObservedObject var reader: GuideReader
    let article: Guide.Article
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                Text(article.topic.rawValue).font(.system(size: 26, weight: .bold)).tracking(-0.65)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(article.lines.enumerated()), id: \.offset) { index, line in
                    if index == 0 {
                        Text(line).font(.system(size: 15)).foregroundStyle(Ink.label).lineSpacing(3)
                        if let example = GuidePatch.example(for: article.topic) { example.padding(.top, 4) }
                        if article.topic == .filters { FilterExample().padding(.top, 4) }
                    } else {
                        guideLine(line)
                    }
                }
                DividerLine().padding(.top, 12)
                Text("Related topics").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.label)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(article.topic.related) { next in
                        Button { reader.visit(next) } label: {
                            HStack(spacing: 8) {
                                Text(next.rawValue)
                                Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold))
                            }.foregroundStyle(Ink.bright).frame(height: 27).contentShape(.rect)
                        }.buttonStyle(DeskPress()).accessibilityLabel("Read \(next.rawValue)")
                    }
                }
            }.font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.horizontal, 32).padding(.top, 27).padding(.bottom, 40)
                .frame(maxWidth: .infinity)
        }.id(reader.scrollRequest)
    }

    @ViewBuilder private func guideLine(_ line: String) -> some View {
        if line.hasPrefix("### ") {
            Text(line.dropFirst(4)).font(.system(size: 17, weight: .semibold)).tracking(-0.2)
                .padding(.top, 11).accessibilityAddTraits(.isHeader)
        } else if line.hasPrefix("> ") {
            HStack(alignment: .top, spacing: 12) {
                Capsule().fill(Ink.accent).frame(width: 2)
                Text(line.dropFirst(2)).foregroundStyle(Ink.label)
            }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 5)
        } else if line.hasPrefix("- "), let split = line.range(of: " | ") {
            HStack(spacing: 15) {
                Text(line[line.index(line.startIndex, offsetBy: 2) ..< split.lowerBound])
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .frame(minWidth: 80, minHeight: 26).background(Surface(radius: 6))
                Text(line[split.upperBound...])
            }.accessibilityElement(children: .combine)
        } else if line.first?.isNumber == true && line.dropFirst().hasPrefix(". ") {
            HStack(alignment: .firstTextBaseline, spacing: 11) {
                Text(line.prefix(1)).font(Ink.mono(13, .semibold)).foregroundStyle(Ink.bright)
                Text(line.dropFirst(3))
            }.accessibilityElement(children: .combine)
        } else if line.hasPrefix("- ") {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("•").foregroundStyle(Ink.bright)
                Text(line.dropFirst(2))
            }.accessibilityElement(children: .combine)
        } else {
            Text(line)
        }
    }
}
