import Foundation

/// Keeps what engines have answered for ten minutes, in memory only.
/// Going back, reloading or exporting a search does not ask the engines again, which also keeps them from blocking us.
actor ResultCache {
    static let shared = ResultCache()

    private struct Key: Hashable {
        let engine, query, locale: String, page, safesearch: Int, timeRange: String?, engineData: [String: String]

        init(_ engine: Engine, _ r: EngineRequest) {
            self.engine = engine.name
            query = r.query; locale = r.locale; page = r.pageno; safesearch = r.safesearch; timeRange = r.timeRange; engineData = r.engineData
        }
    }

    private var entries: [Key: (output: EngineOutput, expires: Date)] = [:]

    private struct PendingKey: Hashable {
        let key: Key
        let timeout: Double
    }

    private var pending: [PendingKey: Task<Search.Outcome, Never>] = [:]

    // Look up and register work in one actor turn, before consuming a host's request budget.
    func answer(_ engine: Engine, _ request: EngineRequest, timeout: Double,
                fetch: @escaping @Sendable () async -> Search.Outcome) async -> Search.Outcome {
        if let output = get(engine, request) { return .success(output, 0, cached: true) }
        let key = PendingKey(key: Key(engine, request), timeout: timeout)
        if let task = pending[key] { return await task.value }
        let task = Task { await fetch() }
        pending[key] = task
        defer { pending[key] = nil }
        return await task.value
    }

    func get(_ engine: Engine, _ request: EngineRequest, now: Date = .now) -> EngineOutput? {
        entries[Key(engine, request)].flatMap { $0.expires > now ? $0.output : nil }
    }

    /// Empty answers are kept for a minute only, they can be a silent refusal.
    func set(_ engine: Engine, _ request: EngineRequest, _ output: EngineOutput, now: Date = .now) {
        let empty = output.results.isEmpty && output.answers.isEmpty && output.infoboxes.isEmpty
        if entries.count >= 200 {
            entries = entries.filter { $0.value.expires > now }
            if entries.count >= 200, let oldest = entries.min(by: { $0.value.expires < $1.value.expires })?.key { entries[oldest] = nil }
        }
        entries[Key(engine, request)] = (output, now + (empty ? 60 : 600))
    }
}
