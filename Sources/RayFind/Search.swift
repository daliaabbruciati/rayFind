import Foundation

/// A file shown in the result list, with its relevance score.
struct SearchResult: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let name: String
    let isDirectory: Bool
    let ext: String
    let size: Int64
    let modifiedAt: Double
    var score: Double = 0
}

/// Runs queries off the main thread and ranks the candidates.
///
/// Ranking uses strict quality tiers, so a closer match always beats a looser one:
///   10000       exact name match
///   7000-8000   name starts with the query
///   5500-6500   query starts a word inside the name
///   4200-5000   query appears anywhere inside the name
///   1500-3500   all tokens appear, but not as a contiguous phrase
///   < 1200      fuzzy subsequence fallback (always last)
final class SearchEngine {
    private let db: Database
    private let queue = DispatchQueue(label: "rayfind.search", qos: .userInitiated)

    init(db: Database) {
        self.db = db
    }

    /// `completion` is always called on the main thread.
    func search(_ rawQuery: String, completion: @escaping ([SearchResult]) -> Void) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else {
            DispatchQueue.main.async { completion([]) }
            return
        }

        queue.async { [db] in
            let tokens = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            var results = db.searchCandidates(query: query, tokens: tokens, limit: 500)
                .map { SearchEngine.makeResult($0, query: query, tokens: tokens) }

            // Fallback: typo-tolerant subsequence match when substring matching yields little.
            if results.count < 15 && query.count >= 3 {
                let compact = String(query.filter { !$0.isWhitespace })
                let existing = Set(results.map(\.path))
                let fuzzy = db.fuzzyScan(compact, limit: 80)
                    .filter { !existing.contains($0.path) }
                    .compactMap { SearchEngine.makeFuzzyResult($0, compact: compact) }
                results.append(contentsOf: fuzzy)
            }

            results.sort { $0.score > $1.score }
            let top = Array(results.prefix(60))
            DispatchQueue.main.async { completion(top) }
        }
    }

    // MARK: - Scoring

    private static func makeResult(_ file: IndexedFile, query: String, tokens: [String]) -> SearchResult {
        let name = file.name.lowercased()
        let lengthPenalty = min(Double(name.count), 120) * 0.8
        let depthPenalty = min(Double(depth(of: file.path)), 20) * 2.0

        var score: Double
        if name == query {
            score = 10_000
        } else if name.hasPrefix(query) {
            score = 8_000 - Double(min(name.count - query.count, 100)) * 8
        } else if let range = name.range(of: query) {
            let position = name.distance(from: name.startIndex, to: range.lowerBound)
            if isWordStart(name, at: range.lowerBound) {
                score = 6_500 - Double(min(position, 80)) * 10
            } else {
                score = 5_000 - Double(min(position, 80)) * 8
            }
        } else {
            // Every token is present in the name, but not as one contiguous phrase.
            score = 3_500
            for token in tokens {
                guard let range = name.range(of: token) else { continue }
                let position = name.distance(from: name.startIndex, to: range.lowerBound)
                score -= Double(min(position, 60)) * 5
                if !isWordStart(name, at: range.lowerBound) {
                    score -= 40
                }
            }
        }

        score -= lengthPenalty + depthPenalty
        if file.isDirectory { score -= 25 }
        score = max(score, 1_500)
        return result(from: file, score: score)
    }

    private static func makeFuzzyResult(_ file: IndexedFile, compact: String) -> SearchResult? {
        let name = file.name.lowercased()
        guard let quality = subsequenceQuality(name: name, query: compact) else { return nil }
        let lengthPenalty = min(Double(name.count), 120) * 0.5
        let depthPenalty = min(Double(depth(of: file.path)), 20) * 2.0
        var score = quality * 1_200 - lengthPenalty - depthPenalty
        if file.isDirectory { score -= 25 }
        return result(from: file, score: max(score, 0))
    }

    private static func result(from file: IndexedFile, score: Double) -> SearchResult {
        SearchResult(
            path: file.path,
            name: file.name,
            isDirectory: file.isDirectory,
            ext: file.ext,
            size: file.size,
            modifiedAt: file.modifiedAt,
            score: score
        )
    }

    private static func isWordStart(_ text: String, at index: String.Index) -> Bool {
        guard index > text.startIndex else { return true }
        let previous = text[text.index(before: index)]
        return !previous.isLetter && !previous.isNumber
    }

    private static func depth(of path: String) -> Int {
        path.reduce(0) { $1 == "/" ? $0 + 1 : $0 }
    }

    /// Returns a 0...1 quality score when `query` is a subsequence of `name`,
    /// or nil when it is not a match or the match is too scattered to be useful
    /// (e.g. "kokko" matching a random "k...g...k...j" string).
    private static func subsequenceQuality(name: String, query: String) -> Double? {
        let queryChars = Array(query)
        guard !queryChars.isEmpty else { return nil }
        var qi = 0
        var index = 0
        var firstMatch = -1
        var lastMatch = -1
        var previousMatch = -2
        var consecutive = 0

        for character in name {
            if qi < queryChars.count && character == queryChars[qi] {
                if firstMatch < 0 { firstMatch = index }
                lastMatch = index
                if index == previousMatch + 1 { consecutive += 1 }
                previousMatch = index
                qi += 1
                if qi == queryChars.count { break }
            }
            index += 1
        }
        guard qi == queryChars.count else { return nil }

        let span = max(1, lastMatch - firstMatch + 1)
        let density = Double(queryChars.count) / Double(span)
        guard density >= 0.5, firstMatch <= 6 else { return nil }

        let gaps = max(1, queryChars.count - 1)
        let consecutiveRatio = min(1.0, Double(consecutive) / Double(gaps))
        let startBonus = 1.0 - Double(min(firstMatch, 10)) / 10.0
        return min(1.0, 0.6 * density + 0.25 * consecutiveRatio + 0.15 * startBonus)
    }
}
