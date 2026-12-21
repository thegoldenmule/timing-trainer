import Foundation
import Observation
import TimingCore

/// The app's view of saved sessions. Wraps TimingCore's `HistoryStore` (one
/// JSON file per session): loads in the background, keeps `sessions` newest
/// first, and writes on a serial background actor so the UI never waits on disk.
@MainActor
@Observable
final class HistoryStoreModel {
    private(set) var sessions: [SessionSummary] = []
    private(set) var isLoaded = false
    /// Set when the history folder can't be read or a save fails.
    private(set) var lastError: String?

    @ObservationIgnored private let writer: HistoryWriter?

    /// `store` nil = in-memory only (previews, or if Application Support is unavailable).
    init(store: HistoryStore? = HistoryStoreModel.defaultStore()) {
        writer = store.map(HistoryWriter.init(store:))
    }

    nonisolated static func defaultStore() -> HistoryStore? {
        guard let dir = try? HistoryStore.defaultDirectory() else { return nil }
        return HistoryStore(directory: dir)
    }

    /// For previews: an in-memory model already holding `sessions`.
    static func preview(_ sessions: [SessionSummary]) -> HistoryStoreModel {
        let model = HistoryStoreModel(store: nil)
        model.sessions = sessions.sorted { $0.date > $1.date }
        model.isLoaded = true
        return model
    }

    func load() async {
        guard !isLoaded else { return }
        guard let writer else {
            isLoaded = true
            return
        }
        do {
            let loaded = try await writer.loadAll()
            // Keep anything saved while loading.
            let pendingIDs = Set(sessions.map(\.id))
            sessions = (sessions + loaded.filter { !pendingIDs.contains($0.id) }).sorted { $0.date > $1.date }
        } catch {
            lastError = "Couldn't read your history"
        }
        isLoaded = true
    }

    func save(_ summary: SessionSummary) {
        sessions.removeAll { $0.id == summary.id }
        let index = sessions.firstIndex { $0.date < summary.date } ?? sessions.endIndex
        sessions.insert(summary, at: index)
        guard let writer else { return }
        Task {
            do { try await writer.save(summary) } catch { lastError = "Couldn't save this session" }
        }
    }

    func delete(id: UUID) {
        sessions.removeAll { $0.id == id }
        guard let writer else { return }
        Task { try? await writer.delete(id: id) }
    }
}

/// Serialises disk access off the main actor, in call order.
private actor HistoryWriter {
    let store: HistoryStore
    init(store: HistoryStore) { self.store = store }
    func loadAll() throws -> [SessionSummary] { try store.loadAll() }
    func save(_ summary: SessionSummary) throws { try store.save(summary) }
    func delete(id: UUID) throws { try store.delete(id: id) }
}
