import CryptoKit
import Foundation
import Synchronization

enum EngineError: Error {
    case anubis, captcha(suspend: Double = 3600), tooManyRequests(retryAfter: Double? = nil), accessDenied, timeout, connection, http(Int), api, parsing

    /// The texts SearXNG shows for its exception classes.
    var message: String {
        switch self {
        case .anubis: "Anubis"
        case .captcha: "CAPTCHA"
        case .tooManyRequests: "too many requests"
        case .accessDenied: "access denied"
        case .timeout: "timeout"
        case .connection: "HTTP connection error"
        case .http: "HTTP error"
        case .api: "server API error"
        case .parsing: "parsing error"
        }
    }

    /// How long to leave the engine alone, in seconds. Nil: do not suspend.
    var suspension: Double? {
        switch self {
        case .anubis: 600
        case .captcha(let seconds): seconds
        case .tooManyRequests(let seconds): min(max(seconds ?? 0, 180), 86400)
        case .accessDenied: 180
        case .timeout, .connection, .http: 5
        case .api, .parsing: nil
        }
    }

    init(_ error: any Error) {
        switch error {
        case let error as EngineError: self = error
        case let error as URLError where error.code == .timedOut || error.code == .cancelled: self = .timeout
        case is CancellationError: self = .timeout
        default: self = .connection
        }
    }
}

struct EngineRequest: Sendable {
    var query: String
    var pageno = 1
    var timeRange: String?
    var safesearch = 0
    /// `all`, `de` or `de-CH`
    var locale = "all"
    var category = ""
    var engineData: [String: String] = [:]
    var http = HTTPClient()

    var language: String { locale == "all" ? "all" : String(locale.prefix { $0 != "-" }) }
    var languageOrEnglish: String { locale == "all" ? "en" : language }

    var acceptLanguage: String {
        guard locale != "all" else { return "en-US,en;q=0.9" }
        let region = locale.contains("-") ? locale : "\(language)-\(language.uppercased())"
        return "\(region),\(language);q=0.9,en;q=0.8"
    }
}

struct Engine: Sendable {
    var name: String
    var shortcut: String
    var categories: [String]
    var website: String
    var paging = false
    var maxPage = 0
    var timeRange = false
    var safesearch = false
    var languages = false
    var timeout = 3.0
    var weight = 1.0
    var disabled = false
    /// Engines on the same host are suspended together.
    var network: String?
    /// Cheap test whether the query is meant for this engine at all, for engines like `10 usd in eur`.
    var accepts: (@Sendable (String) -> Bool)?
    var search: @Sendable (EngineRequest) async throws -> EngineOutput

    var host: String { network ?? name }
}

/// Maps search languages to the codes an engine uses (data from SearXNG's engine_traits.json).
struct Traits: Sendable {
    let allLocale: String?
    let languages, regions: [String: String]
    let custom: JSON

    private static let data = Assets.json("traits.json")

    init(_ engine: String) {
        let t = Self.data[engine]
        allLocale = t["all_locale"].string
        languages = t["languages"].object.compactMapValues(\.string)
        regions = t["regions"].object.compactMapValues(\.string)
        custom = t["custom"]
    }

    func region(_ locale: String) -> String? { locale == "all" ? allLocale : Self.bestFit(locale, regions) }
    func language(_ locale: String) -> String? { locale == "all" ? nil : Self.bestFit(locale, languages) }

    /// shortcut: likely subtags instead of SearXNG's table of official languages, matters for rare language/country pairs only.
    private static func bestFit(_ locale: String, _ table: [String: String]) -> String? {
        if let exact = table[locale] { return exact }
        let parts = locale.split(separator: "-").map(String.init)
        let likely = Locale.Language(identifier: locale).maximalIdentifier.split(separator: "-").map(String.init)
        if likely.count > 1, let script = table["\(parts[0])_\(likely[1])"] { return script }
        if let language = table[parts[0]] { return language }
        if parts.count > 1, let sameCountry = table.keys.sorted().first(where: { $0.hasSuffix("-" + parts[1]) }) { return table[sameCountry] }
        if let country = Locale.Language(identifier: parts[0]).maximalIdentifier.split(separator: "-").last, let home = table["\(parts[0])-\(country)"] {
            return home
        }
        return table.keys.sorted().first { $0.hasPrefix(parts[0] + "-") }.flatMap { table[$0] }
    }
}

struct HTTPResult: Sendable {
    let data: Data
    let status: Int
    let url: URL
    let type: String
    /// Response headers with lowercased names.
    let headers: [String: String]

    init(data: Data, status: Int, url: URL, type: String, headers: [String: String] = [:]) {
        self.data = data
        self.status = status
        self.url = url
        self.type = type
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }) { first, _ in first }
    }

    var text: String { String(decoding: data, as: UTF8.self) }

    /// Cookies from the Set-Cookie header. URLSession combines several of them into one line.
    var cookies: [(name: String, value: String)] {
        guard let header = headers["set-cookie"] else { return [] }
        var found: [String: String] = [:]
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: url) {
            found[cookie.name] = cookie.value
        }
        return found.map { (name: $0.key, value: $0.value) }
    }

    func json() throws(EngineError) -> JSON {
        guard let json = JSON(data: data) else { throw .parsing }
        return json
    }

    func html() throws(EngineError) -> HTMLDocument {
        guard let doc = HTMLDocument(html: data) else { throw .parsing }
        return doc
    }
}

/// Stops a download that gets too big while it is still running.
private final class SizeLimit: NSObject, URLSessionTaskDelegate, Sendable {
    let exceeded = Mutex(false)
    private let limit: Int64
    private let followRedirects: Bool
    private let observation = Mutex<NSKeyValueObservation?>(nil)

    init(_ limit: Int, followRedirects: Bool = true) {
        self.limit = Int64(limit)
        self.followRedirects = followRedirects
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let token = task.observe(\.countOfBytesReceived) { [weak self] task, _ in
            guard let self, task.countOfBytesReceived > limit else { return }
            exceeded.withLock { $0 = true }
            task.cancel()
        }
        observation.withLock { $0 = token }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(followRedirects ? request : nil)
    }
}

struct HTTPClient: Sendable {
    static let browser = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    /// For APIs that ask clients to name themselves. Must not contain anything about the user.
    /// Wikimedia and others rate limit clients that do not give a way to reach them.
    static let honest = "SearSwiftXNG/" + SearXNG.version + " (https://github.com/osxdoc/SearSwiftXNG)"

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        // Matches the 20 requests per host that EngineStatus lets through at once.
        config.httpMaximumConnectionsPerHost = 20
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    var acceptLanguage = "en-US,en;q=0.9"
    /// Answers instead of the internet, for tests.
    var stub: (@Sendable (URLRequest) -> HTTPResult)?

    /// Sends a request and throws for error statuses, unless they are listed in `allow`.
    func get(_ url: String, headers: [String: String] = [:], cookies: KeyValuePairs<String, String> = [:], form: String? = nil, json: JSON? = nil,
             allow: Set<Int> = [], limit: Int = 16 << 20) async throws -> HTTPResult {
        guard let target = URL(string: url), ["http", "https"].contains(target.scheme) else { throw EngineError.parsing }
        var solvedAnubis = false
        while true {
            var allCookies: [(name: String, value: String)] = cookies.map { (name: $0, value: $1) }
            if let auth = await AnubisCookies.shared.cookie(for: target) {
                allCookies.removeAll { $0.name == auth.name }
                allCookies.append(auth)
            }
            let result = try await send(url, headers: headers, cookies: allCookies, form: form, json: json, limit: limit)
            if Anubis.isChallenge(result) {
                guard !solvedAnubis else { throw EngineError.anubis }
                let solved = try await Anubis.solve(result, http: self, cookies: allCookies)
                await AnubisCookies.shared.set(solved, for: target)
                await AnubisCookies.shared.set(solved, for: result.url)
                solvedAnubis = true
                continue
            }
            if result.status >= 400, !allow.contains(result.status) {
                // Cloudflare and reCAPTCHA challenges come with an error status
                if [403, 429, 503].contains(result.status), result.text.contains("cf-challenge") || result.text.contains("/cdn-cgi/challenge-platform/") || result.text.contains("https://www.google.com/recaptcha/") {
                    throw EngineError.captcha()
                }
                switch result.status {
                case 402, 403: throw EngineError.accessDenied
                case 429:
                    let wait = result.headers["retry-after"]
                    throw EngineError.tooManyRequests(retryAfter: wait.flatMap(Double.init) ?? parseDate(wait)?.timeIntervalSinceNow)
                default: throw EngineError.http(result.status)
                }
            }
            return result
        }
    }

    /// A single request without retries or error checks.
    func send(_ url: String, headers: [String: String] = [:], cookies: [(name: String, value: String)] = [], form: String? = nil, json: JSON? = nil,
              limit: Int = 16 << 20, followRedirects: Bool = true) async throws -> HTTPResult {
        guard let target = URL(string: url), ["http", "https"].contains(target.scheme) else { throw EngineError.parsing }
        var request = URLRequest(url: target)
        request.setValue(Self.browser, forHTTPHeaderField: "User-Agent")
        request.setValue(acceptLanguage, forHTTPHeaderField: "Accept-Language")
        if !cookies.isEmpty { request.setValue(cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie") }
        if let form {
            request.httpMethod = "POST"
            request.httpBody = Data(form.utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        } else if let json {
            request.httpMethod = "POST"
            request.httpBody = json.data
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }

        if let stub { return stub(request) }
        let (data, response) = try await Self.load(request, limit: limit, followRedirects: followRedirects)
        guard let response = response as? HTTPURLResponse else { throw EngineError.connection }
        guard data.count <= limit else { throw EngineError.api }
        var responseHeaders: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            guard let key = key as? String else { continue }
            let text = (value as? String) ?? String(describing: value)
            let lower = key.lowercased()
            if let previous = responseHeaders[lower] {
                responseHeaders[lower] = previous + ", " + text
            } else {
                responseHeaders[lower] = text
            }
        }
        return HTTPResult(data: data, status: response.statusCode, url: response.url ?? target,
                          type: response.value(forHTTPHeaderField: "Content-Type") ?? "", headers: responseHeaders)
    }

    /// Sends the request and retries once if the server closed the connection or was temporarily unreachable.
    private static func load(_ request: URLRequest, limit: Int, followRedirects: Bool, retry: Bool = true) async throws -> (Data, URLResponse) {
        let guardian = SizeLimit(limit, followRedirects: followRedirects)
        do {
            return try await session.data(for: request, delegate: guardian)
        } catch where guardian.exceeded.withLock({ $0 }) {
            throw EngineError.api
        } catch let error as URLError where retry && !Task.isCancelled && isConnectionDrop(error) {
            return try await load(request, limit: limit, followRedirects: followRedirects, retry: false)
        }
    }

    private static func isConnectionDrop(_ error: URLError) -> Bool {
        switch error.code {
        case .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed: true
        default: false
        }
    }
}

func withTimeout<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await work() }
        group.addTask { try await Task.sleep(for: .seconds(seconds)); throw EngineError.timeout }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}

extension HTTPClient {
    /// An image for the image proxy, 5 MB at most.
    func image(_ url: String) async throws -> (Data, type: String) {
        let result = try await get(url, headers: ["Accept": "image/webp,*/*", "Sec-GPC": "1", "DNT": "1"], limit: 5 << 20)
        guard result.type.hasPrefix("image/") || result.type.hasPrefix("binary/octet-stream") else { throw EngineError.api }
        return (result.data, result.type.filter { !$0.isNewline })
    }
}

/// Small values that engines need again for the next page, for example cursors.
/// Tokens are kept across launches; keys and search terms are hashed and not written to disk.
actor EngineCache {
    private struct Entry: Codable {
        let value: String
        let expires: Double
        let persistent: Bool
    }

    private static let isTesting = {
        let env = ProcessInfo.processInfo.environment
        let name = ProcessInfo.processInfo.processName
        return env["XCTestConfigurationFilePath"] != nil || env["XCTestSessionIdentifier"] != nil
            || name.contains("swiftpm-testing-helper") || name.contains("xctest") || Bundle.main.bundlePath.hasSuffix(".xctest")
    }()

    private static let defaultFile: URL? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        return caches.appending(path: "SearSwiftXNG/engine-cache.json")
    }()

    static let shared = EngineCache(fileURL: isTesting ? nil : defaultFile)

    private let fileURL: URL?
    private var values: [String: Entry] = [:]

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        guard let fileURL, let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        let now = Date.now.timeIntervalSince1970
        values = stored.filter { $0.value.expires > now }
    }

    /// Keys can contain search terms, so the file only sees their hashes.
    private static func key(_ key: String) -> String {
        hex(SHA256.hash(data: Data(key.utf8)))
    }

    private func save() {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let stored = values.filter { $0.value.persistent }
            try JSONEncoder().encode(stored).write(to: fileURL, options: .atomic)
        } catch {
            // A read-only or full cache directory must not break searching.
        }
    }

    func get(_ key: String) -> String? {
        let k = Self.key(key)
        guard let entry = values[k], entry.expires > Date.now.timeIntervalSince1970 else {
            if values.removeValue(forKey: k) != nil { save() }
            return nil
        }
        return entry.value
    }

    func remove(_ key: String) {
        if values.removeValue(forKey: Self.key(key)) != nil { save() }
    }

    func set(_ key: String, _ value: String, seconds: Double = 3600, persistent: Bool = true) {
        let now = Date.now.timeIntervalSince1970
        values = values.filter { $0.value.expires > now }
        if values.count > 1000, let soonest = values.min(by: { $0.value.expires < $1.value.expires })?.key { values[soonest] = nil }
        let k = Self.key(key)
        let wasPersistent = values[k]?.persistent == true
        values[k] = Entry(value: value, expires: now + seconds, persistent: persistent)
        if persistent || wasPersistent { save() }
    }
}

enum EngineRegistry {
    static let tabs = ["general", "images", "videos", "news", "map", "music", "it", "science", "files", "social media"]
    static let other = "other"

    static let all: [Engine] = (generalEngines + mediaEngines + newsAndMapEngines + itEngines + scienceEngines + fileAndSocialEngines + otherEngines + moreMediaEngines + moreTextEngines).map {
        var engine = $0
        if !engine.categories.contains(where: tabs.contains) { engine.categories.append(other) }
        return engine
    }

    static let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
    static let byShortcut = Dictionary(uniqueKeysWithValues: all.map { ($0.shortcut, $0) })

    static let categories: [(name: String, engines: [Engine])] = {
        var names = tabs
        for engine in all { names += engine.categories.filter { !names.contains($0) } }
        return names.map { name in (name, all.filter { $0.categories.contains(name) }) }
    }()

    static func inCategory(_ name: String) -> [Engine]? { categories.first { $0.name == name }?.engines }
}
