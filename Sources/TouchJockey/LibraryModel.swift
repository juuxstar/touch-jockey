import AppKit
import Foundation
import TJCore

/// The library as the window sees it: scanned tracks, search, recents, crates and tags,
/// and background BPM analysis.
final class LibraryModel: ObservableObject {
    /// What the list draws from: recent loads, everything, or one crate.
    enum Source: Equatable { case recent, all, crate(UUID) }

    @Published private(set) var tracks: [LibraryTrack] = []
    @Published private(set) var recents: [String] = []      // paths, most recent first
    @Published var query = ""
    @Published var source: Source = .all
    /// Only tracks with this tag (within the source), or nil for all.
    @Published var tagFilter: String?
    @Published private(set) var crates = Crates.load()
    @Published private(set) var root: URL
    @Published private(set) var scanning = false
    @Published private(set) var scanned = 0
    @Published private(set) var analysing = 0                // tracks still waiting for a BPM

    private let store = LibraryStore()
    private let storeQueue = DispatchQueue(label: "tj.library.store")
    private let analysisQueue = DispatchQueue(label: "tj.library.analysis", qos: .utility)
    private var generation = 0
    private static let rootKey = "libraryRoot", recentsKey = "recentTracks", maxRecents = 30

    init() {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: Self.rootKey), FileManager.default.fileExists(atPath: saved) {
            root = URL(fileURLWithPath: saved, isDirectory: true)
        } else {
            root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music", isDirectory: true)
        }
        recents = defaults.stringArray(forKey: Self.recentsKey) ?? []
        tracks = store.tracks
        source = recents.isEmpty ? .all : .recent
        rescan()
    }

    // MARK: Folder

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = root
        panel.prompt = "Use as library"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        root = url
        UserDefaults.standard.set(url.path, forKey: Self.rootKey)
        rescan()
    }

    func rescan() {
        generation += 1
        let gen = generation, root = root
        scanning = true
        scanned = 0
        storeQueue.async {
            let found = self.store.scan(root: root) { n in DispatchQueue.main.async { self.scanned = n } }
            DispatchQueue.main.async {
                guard gen == self.generation else { return }
                self.tracks = found
                self.scanning = false
                self.analyseMissing(generation: gen)
            }
        }
    }

    /// Throws away every cached analysis and analyses the whole library again in the background,
    /// for example after the beat detection has improved.
    func reanalyseAll() {
        generation += 1   // stops any analysis or scan in progress at its next step
        // Queued behind the track being analysed now, so nothing writes to the cache after it's cleared.
        analysisQueue.async {
            AnalysisCache.clearAll()
            // A fresh scan, which then analyses every track that has no cached analysis: all of them.
            DispatchQueue.main.async { self.rescan() }
        }
    }

    // MARK: Recents and analysis results

    /// Called when a track is loaded into a deck.
    func noteLoaded(path: String, bpm: Double, confidence: Double, key: String?) {
        recents.removeAll { $0 == path }
        recents.insert(path, at: 0)
        if recents.count > Self.maxRecents { recents.removeLast(recents.count - Self.maxRecents) }
        UserDefaults.standard.set(recents, forKey: Self.recentsKey)
        apply(bpm: bpm, confidence: confidence, key: key, path: path, save: true)
    }

    private func apply(bpm: Double, confidence: Double, key: String?, path: String, save: Bool) {
        if let i = tracks.firstIndex(where: { $0.path == path }) {
            tracks[i].bpm = bpm; tracks[i].bpmConfidence = confidence
            if let key { tracks[i].key = key }
        }
        storeQueue.async {
            self.store.setBPM(bpm, confidence: confidence, key: key, for: path)
            if save { self.store.save() }
        }
    }

    /// Analyses every track that has no BPM or no cached analysis, one at a time at low priority,
    /// so the BPM column fills in and later loads are instant.
    private func analyseMissing(generation gen: Int) {
        let todo = tracks.filter { $0.bpm == nil || !AnalysisCache.has($0.url) }.map(\.path)
        analysing = todo.count
        guard !todo.isEmpty else { return }
        analysisQueue.async {
            for (n, path) in todo.enumerated() {
                if gen != self.generation { return }
                AnalysisPriority.waitForForeground()
                // Full analysis, cached on disk, so loading the track later is instant.
                let analysis = try? AnalysisCache.analysis(for: URL(fileURLWithPath: path))
                DispatchQueue.main.async {
                    guard gen == self.generation else { return }
                    if let a = analysis { self.apply(bpm: a.grid.bpm, confidence: a.grid.confidence, key: a.key?.camelot, path: path, save: n % 10 == 9 || n == todo.count - 1) }
                    self.analysing = todo.count - n - 1
                }
            }
        }
    }

    // MARK: Crates and tags

    /// Changes the crates and tags, and saves them.
    func editCrates(_ change: (inout Crates) -> Void) {
        change(&crates)
        crates.save()
        // A deleted crate can't stay selected; a tag nobody has any more can't stay a filter.
        if case .crate(let id) = source, crates.crate(id) == nil { source = .all }
        if let t = tagFilter, crates.count(tag: t) == 0, !Crates.starterTags.contains(t) { tagFilter = nil }
    }

    var selectedCrate: Crates.Crate? {
        if case .crate(let id) = source { return crates.crate(id) }
        return nil
    }

    // MARK: What the list shows

    var visible: [LibraryTrack] {
        let byPath = { Dictionary(self.tracks.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a }) }
        var base: [LibraryTrack]
        switch source {
        case .recent: let b = byPath(); base = recents.compactMap { b[$0] }
        case .all: base = tracks
        case .crate(let id): let b = byPath(); base = (crates.crate(id)?.paths ?? []).compactMap { b[$0] }
        }
        if let tag = tagFilter { base = base.filter { crates.has($0.path, tag: tag) } }
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return base }
        return base.filter { t in
            let hay = "\(t.title) \(t.artist) \(t.album) \(t.genre ?? "") \(crates.tags(of: t.path).joined(separator: " "))".lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }
}
