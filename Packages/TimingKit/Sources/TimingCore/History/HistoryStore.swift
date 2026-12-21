import Foundation

/// Session history: one JSON file per session, `<uuid>.json`.
public struct HistoryStore: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// Application Support/Sessions.
    public static func defaultDirectory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return base.appendingPathComponent("Sessions", isDirectory: true)
    }

    struct Envelope: Codable {
        var schemaVersion: Int
        var summary: SessionSummary
    }

    func fileURL(for id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }

    public func save(_ summary: SessionSummary) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Envelope(schemaVersion: 1, summary: summary))
        try data.write(to: fileURL(for: summary.id), options: .atomic)
    }

    /// Newest first. Files that can't be read or decoded are skipped.
    public func loadAll() throws -> [SessionSummary] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let decoder = JSONDecoder()
        let summaries = files.filter { $0.pathExtension == "json" }.compactMap { url -> SessionSummary? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(Envelope.self, from: data).summary
        }
        return summaries.sorted { $0.date > $1.date }
    }

    public func delete(id: UUID) throws {
        let url = fileURL(for: id)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
