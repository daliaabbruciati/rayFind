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

    private var searchGeneration = 0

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

    func resetForShow() {
        searchGeneration += 1
        query = ""
        results = []
        selectedIndex = 0
        progress = nil
        hasFDA = Permissions.hasFullDiskAccess()
        refreshCount()
        focusToken += 1
    }

    // MARK: - Search

    func setQuery(_ newQuery: String) {
        guard newQuery != query else { return }
        query = newQuery
        searchGeneration += 1
        let generation = searchGeneration

        if newQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            results = []
            selectedIndex = 0
            return
        }

        engine.search(newQuery) { [weak self] newResults in
            guard let self, generation == self.searchGeneration else { return }
            self.results = newResults
            self.selectedIndex = 0
        }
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
