import Foundation

/// Multinomial naïve Bayes with a uniform class prior. Fit from short labelled
/// examples on device. Unknown tokens are ignored, so a serial number or a
/// person's name can never become evidence for a particular speaker role.
struct ContextClassifier<Label: Hashable & Sendable>: Sendable {
    private let labels: [Label]
    private let table: [String: [Double]]
    private let phraseOnly: Set<String>

    init(_ examples: [(Label, [String])], phraseOnly: Set<String> = []) {
        self.phraseOnly = phraseOnly
        labels = examples.map(\.0)
        let samples = examples.map { $0.1.flatMap { Self.features($0, phraseOnly) } }
        let vocabulary = Set(samples.flatMap { $0 })
        let counts = samples.map { sample in
            Dictionary(sample.map { ($0, 1) }, uniquingKeysWith: +)
        }
        let alpha = 0.12
        var likelihood = [String: [Double]]()
        for token in vocabulary {
            likelihood[token] = samples.indices.map { i in
                log((Double(counts[i][token, default: 0]) + alpha) /
                    (Double(samples[i].count) + Double(vocabulary.count) * alpha))
            }
        }
        table = likelihood
    }

    static func tokens(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// "Pro" describes hundreds of products. "Pro Tools" is specific enough
    /// to be useful. Apply exactly the same feature extraction when fitting.
    private static func features(_ text: String, _ phraseOnly: Set<String>) -> [String] {
        let words = tokens(text)
        guard !phraseOnly.isEmpty else { return words }
        let pairs = zip(words, words.dropFirst()).map { $0 + " " + $1 }
        return words.filter { !phraseOnly.contains($0) } + pairs
    }

    func predict(_ text: String) -> [Label: Double] {
        var scores = Array(repeating: 0.0, count: labels.count)
        var known = false
        for token in Self.features(text, phraseOnly) {
            // Bundles can append a version to the app name. An exact
            // model number or token always wins over its unversioned form.
            var key = token
            if table[key] == nil, key.last?.isNumber == true {
                while key.last?.isNumber == true { key.removeLast() }
                guard key.count >= 3 else { continue }
            }
            guard let likelihood = table[key] else { continue }
            known = true
            for i in scores.indices { scores[i] += likelihood[i] }
        }
        guard known, let max = scores.max() else { return [:] }
        let exps = scores.map { exp($0 - max) }
        let total = exps.reduce(0, +)
        return Dictionary(uniqueKeysWithValues: labels.indices.map { (labels[$0], exps[$0]/total) })
    }
}
