import Foundation

/// A search that a ``SearchServer`` answers, as it is at one moment.
public struct SearchActivity: Sendable, Identifiable {
    public struct Engine: Sendable, Identifiable {
        public enum State: Sendable, Equatable {
            case asking
            /// `cached`: the answer was still in memory, the search engine was not asked.
            case answered(results: Int, cached: Bool)
            case failed(String)
        }

        public let name: String
        public internal(set) var state = State.asking
        public var id: String { name }
    }

    public let id = UUID()
    public let started = Date.now
    /// `nil` while the search is running
    public private(set) var finished: Date?
    /// Address of the device. Empty if this app searches itself.
    public let client: String
    public let userAgent: String
    /// `html` for the web page, `json`, `csv` or `rss`. Empty for a search with ``SearXNG/search(_:settings:activity:)``.
    public let format: String
    public var query: String
    public let categories: [String]
    public let page: Int
    /// Empty if no search engine is needed, for example for a calculation
    public private(set) var engines: [Engine] = []

    init(client: String, userAgent: String, format: String, query: String, categories: [String] = [], page: Int = 1) {
        self.client = client
        self.userAgent = userAgent
        self.format = format
        self.query = query
        self.categories = categories
        self.page = page
    }

    /// Whether the search comes from this device
    public var isLocal: Bool { client.isEmpty || client == "::1" || client.hasPrefix("127.") || client.hasPrefix("::ffff:127.") }

    /// Name of the program, as far as it gives one. Programs can claim anything here.
    public var program: String {
        // browsers also carry the names of the ones they descend from, so the order counts
        let browsers = [("Edg/", "Edge"), ("OPR/", "Opera"), ("Firefox/", "Firefox"), ("Chrome/", "Chrome"), ("CriOS/", "Chrome"), ("Version/", "Safari")]
        if userAgent.hasPrefix("Mozilla/") { return browsers.first { userAgent.contains($0.0) }?.1 ?? "Web view" }
        return userAgent.split { $0 == "/" || $0.isWhitespace }.first.map { String($0.prefix(40)) } ?? "Unknown program"
    }

    mutating func add(_ step: Search.Step) {
        switch step {
        case .asking(let names): engines = names.map { Engine(name: $0) }
        case .answered(let name, let outcome):
            guard let i = engines.firstIndex(where: { $0.name == name && $0.state == .asking }) else { return }
            engines[i].state = switch outcome {
            case .success(let output, _, let cached): .answered(results: output.results.count + output.answers.count + output.infoboxes.count, cached: cached)
            case .failure(let error): .failed(error.message)
            case .suspended(let reason): .failed("paused: " + reason)
            }
        }
    }

    mutating func finish() { finished = .now }
}
