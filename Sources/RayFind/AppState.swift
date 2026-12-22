import AppKit
import Combine

/// Observable state shared between the AppDelegate services and the SwiftUI panel.
final class AppState: ObservableObject {
    @Published var query: String = ""
    @Published var results: [SearchResult] = []
    @Published var selectedIndex: Int = 0
    @Published var indexCount: Int64 = 0
    @Published var progress: IndexProgress?
    @Published var hasFDA: Bool = true
    @Published var focusToken: Int = 0

    let db: Database
    let engine: SearchEngine
    let indexer: Indexer
    let settings: Settings

    /// Weak reference to the panel's search field, used to (re)focus it.
    weak var searchField: NSTextField?

    private var searchGeneration = 0
    private var fuzzyWork: DispatchWorkItem?

    init(db: Database, engine: SearchEngine, indexer: Indexer, settings: Settings) {
        self.db = db
        self.engine = engine
        self.indexer = indexer
        self.settings = settings
    }

    var isScanning: Bool { progress != nil }

    var selectedResult: SearchResult? {
        guard selectedIndex >= 0, selectedIndex < results.count else { return nil }
        return results[selectedIndex]
    }

    // MARK: - Panel lifecycle

    /// Called every time the panel is shown. The previous query and results are
    /// kept and refreshed, so the user never loses their search.
    func prepareForShow() {
        hasFDA = Permissions.hasFullDiskAccess()
        refreshCount()
        focusToken += 1
        rerunSearch()
    }

    /// Refocuses the search field inside the panel.
    func focusSearchField(selectAll: Bool) {
        guard let field = searchField, let window = field.window else { return }
        window.makeFirstResponder(field)
        if selectAll, let editor = field.currentEditor() {
            editor.selectedRange = NSRange(location: 0, length: (field.stringValue as NSString).length)
        }
    }

    // MARK: - Search

    func setQuery(_ newQuery: String) {
        guard newQuery != query else { return }
        query = newQuery
        startSearch(preserveSelection: false)
    }

    private func rerunSearch() {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        startSearch(preserveSelection: true)
    }

    private func startSearch(preserveSelection: Bool) {
        searchGeneration += 1
        fuzzyWork?.cancel()
        fuzzyWork = nil
        let generation = searchGeneration

        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            results = []
            selectedIndex = 0
            return
        }

        let query = self.query
        let previousPath = preserveSelection ? selectedResult?.path : nil
        engine.search(query) { [weak self] newResults in
            guard let self, generation == self.searchGeneration else { return }
            self.results = newResults
            if let previousPath, let index = newResults.firstIndex(where: { $0.path == previousPath }) {
                self.selectedIndex = index
            } else {
                self.selectedIndex = 0
            }
            self.scheduleFuzzyIfNeeded(query: query, generation: generation, fastCount: newResults.count)
        }
    }

    /// Fuzzy matching scans the whole index, so it runs only after a short pause
    /// in typing and only when the fast pass found few results. Its results are
    /// appended at the bottom, never displacing real matches.
    private func scheduleFuzzyIfNeeded(query: String, generation: Int, fastCount: Int) {
        fuzzyWork?.cancel()
        let compactCount = query.filter { !$0.isWhitespace }.count
        guard fastCount < 15, compactCount >= 3 else { return }

        let work = DispatchWorkItem { [weak self] in
            guard let self, generation == self.searchGeneration else { return }
            self.engine.fuzzySearch(query) { [weak self] extras in
                guard let self, generation == self.searchGeneration else { return }
                let existing = Set(self.results.map(\.path))
                let filtered = extras.filter { !existing.contains($0.path) }
                guard !filtered.isEmpty else { return }
                let previousPath = self.selectedResult?.path
                var merged = self.results + filtered
                merged.sort { $0.score > $1.score }
                self.results = Array(merged.prefix(60))
                if let previousPath, let index = self.results.firstIndex(where: { $0.path == previousPath }) {
                    self.selectedIndex = index
                }
            }
        }
        fuzzyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func moveSelection(by delta: Int) {
        guard !results.isEmpty else { return }
        let count = results.count
        selectedIndex = ((selectedIndex + delta) % count + count) % count
    }

    // MARK: - Indexing

    func updateProgress(_ newProgress: IndexProgress?) {
        progress = newProgress
        if newProgress == nil {
            refreshCount()
        }
    }

    func indexDidFinish(count: Int64) {
        indexCount = count
        // The index may have just been replaced or updated (swap after a full
        // rebuild, FSEvents, mounted volume): refresh the visible results.
        rerunSearch()
    }

    func refreshCount() {
        let db = db
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let count = db.totalCount()
            DispatchQueue.main.async {
                self?.indexCount = count
            }
        }
    }
}
