import Foundation

/// Metasearch for use inside an app, without a server.
///
///     let response = try await SearXNG.search(.init("swift", categories: ["it"]))
///     for result in response.results { print(result.title, result.url) }
public enum SearXNG {
    static let version = "1.1.0"
    /// The AGPL gives everyone who uses the server over a network the right to its source code.
    /// Change this if you publish a modified version.
    static let sourceURL = "https://github.com/osxdoc/SearSwiftXNG"

    public enum TimeRange: String, Sendable, CaseIterable { case day, week, month, year }
    public enum SafeSearch: Int, Sendable, CaseIterable { case off, moderate, strict }

    public struct Query: Sendable {
        /// The search terms, may contain search syntax like `!wp` or `:fr`.
        public var text: String
        /// Names from `categories`. If this and `engines` are empty, `general` is used.
        public var categories: [String]
        /// Names from `engines`, asked in addition to those of the categories.
        public var engines: [String]
        /// `auto` for the language of the device, `all`, or a code like `de` or `de-CH`.
        public var language: String
        public var timeRange: TimeRange?
        public var safeSearch: SafeSearch
        public var page: Int
        /// What engines want back with the next page.
        var engineData: [String: [String: String]] = [:]

        public init(_ text: String, categories: [String] = [], engines: [String] = [], language: String = "auto",
                    timeRange: TimeRange? = nil, safeSearch: SafeSearch = .off, page: Int = 1) {
            self.text = text
            self.categories = categories
            self.engines = engines
            self.language = language
            self.timeRange = timeRange
            self.safeSearch = safeSearch
            self.page = page
        }
    }

    public struct Response: Sendable {
        /// The best results first.
        public let results: [SearchResult]
        public let answers: [Answer]
        public let infoboxes: [Infobox]
        public let suggestions: [String]
        /// Engines that failed, with the reason.
        public let unresponsiveEngines: [String: String]
        /// The page to open instead, if the query was an external bang like `!!g cats`.
        public let redirect: String?
        /// Search this for more results. Nil if there are none.
        public let next: Query?
    }

    /// The category tabs.
    public static var categories: [String] { EngineRegistry.tabs }
    public static var engines: [String] { EngineRegistry.all.map(\.name) }

    /// Asks all matching engines at once. Engines that fail do not throw, see `unresponsiveEngines`.
    public static func search(_ query: Query) async throws(ParameterError) -> Response {
        var form = [
            "q": query.text, "categories": query.categories.joined(separator: ","), "engines": query.engines.joined(separator: ","), "language": query.language,
            "time_range": query.timeRange?.rawValue ?? "", "safesearch": String(query.safeSearch.rawValue), "pageno": String(query.page),
        ]
        for (engine, values) in query.engineData { for (key, value) in values { form["engine_data-\(engine)-\(key)"] = value } }
        let preferences = Preferences()
        let search = try SearchQuery(form: form, preferences: preferences, clientLocale: deviceLocale)
        let container = await Search.run(search, plugins: preferences.enabledPlugins, client: PluginContext())
        let results = container.ordered()

        var next = query
        next.page += 1
        next.engineData = container.engineData
        return Response(results: results, answers: container.answers, infoboxes: container.orderedInfoboxes, suggestions: container.suggestions,
                        unresponsiveEngines: Dictionary(container.unresponsive.map { ($0.engine, $0.message) }) { $1 }, redirect: container.redirect,
                        next: container.paging && !results.isEmpty ? next : nil)
    }

    /// Completions while typing, from DuckDuckGo.
    public static func suggestions(for text: String) async -> [String] {
        await Autocomplete.complete(text, backend: Preferences.defaults["autocomplete"]!, locale: deviceLocale ?? "all")
    }

    private static var deviceLocale: String? { Routes.clientLocale(Locale.preferredLanguages.first) }
}

/// SearXNG's web pages and HTTP API on `http://127.0.0.1:<port>/`.
///
/// On iOS the server stops answering when the app goes to the background.
public final class SearchServer: Sendable {
    public let url: URL
    private let server: HTTPServer

    private init(url: URL, server: HTTPServer) {
        self.url = url
        self.server = server
    }

    /// Returns when the server is ready. Throws if the port is in use.
    ///
    /// - Parameter network: Lets other devices in the network search too (binds to 0.0.0.0 instead of 127.0.0.1).
    ///   There is no password and no encryption, so only use it in a network you trust.
    /// - Parameter activity: Is called when a search starts, when an engine has answered and when the search is finished.
    ///   Nothing about searches is kept without it. Tell people if you show or store what they search for.
    public static func start(port: UInt16 = 8888, network: Bool = false, activity: (@Sendable (SearchActivity) -> Void)? = nil) async throws -> SearchServer {
        let routes = Routes(activity: activity)
        // after a restart the system needs a moment to free the port
        for attempt in 1... {
            do {
                let server = try HTTPServer(port: port, network: network) { await routes.respond(to: $0) }
                try await server.start()
                Task { await TrackerPatterns.shared.load() }
                return SearchServer(url: URL(string: "http://127.0.0.1:\(port)/")!, server: server)
            } catch where attempt < 5 { try await Task.sleep(for: .milliseconds(200)) }
        }
        fatalError("unreachable")
    }

    public func stop() { server.stop() }
}
