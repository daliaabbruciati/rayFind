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
            let tokens = query.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            var results = db.searchCandidates(tokens: tokens, limit: 400).map { SearchEngine.makeResult($0, query: query) }

            // Fallback: typo-tolerant subsequence match when substring matching yields little.
            if results.count < 15 && query.count >= 3 {
                let compact = String(query.filter { $0 != " " && $0 != "\t" })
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

    private static func makeResult(_ file: IndexedFile, query: String) -> SearchResult {
        let name = file.name.lowercased()
        var score: Double

        if name == query {
            score = 1000
        } else if name.hasPrefix(query) {
            score = 750 - Double(name.count - query.count) * 1.5
        } else if let range = name.range(of: query) {
            let position = name.distance(from: name.startIndex, to: range.lowerBound)
            score = 500 - Double(position) * 6
            if isWordStart(name, at: range.lowerBound) {
                score += 100
            }
        } else {
            // All tokens are present, but not as a contiguous phrase.
            score = 200
        }

        score -= Double(name.count) * 0.6
        score -= Double(depth(of: file.path)) * 1.2
        if file.isDirectory { score -= 8 }
        return result(from: file, score: score)
    }

    private static func makeFuzzyResult(_ file: IndexedFile, compact: String) -> SearchResult? {
        let name = file.name.lowercased()
        guard let base = subsequenceScore(name: name, query: compact) else { return nil }
        var score = base - Double(depth(of: file.path)) * 1.2
        if file.isDirectory { score -= 8 }
        return result(from: file, score: score)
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

    /// Returns nil when `query` is not a subsequence of `name`.
    /// Rewards compact matches (few gaps) and consecutive characters.
    private static func subsequenceScore(name: String, query: String) -> Double? {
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
        return 150 * density + Double(consecutive) * 5 - Double(name.count) * 0.2
    }
}
