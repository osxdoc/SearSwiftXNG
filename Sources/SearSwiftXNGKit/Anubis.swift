import CryptoKit
import Foundation

/// Solves Anubis challenges, which Startpage and other sites use as bot checks.
enum Anubis {
    /// Startpage asks for difficulty 4. Anything harder would take too long.
    static let maxDifficulty = 4
    /// Metarefresh has to wait difficulty * 800 ms, so keep it inside the default engine timeout.
    static let maxMetarefreshDifficulty = 2

    enum Method: Sendable { case pow, preact, metarefresh }

    struct Challenge: Sendable {
        let id: String
        let randomData: String
        let difficulty: Int
        let basePrefix: String
        let method: Method
    }

    static func isChallenge(_ result: HTTPResult) -> Bool {
        result.type.hasPrefix("text/html") && result.text.contains("id=\"anubis_challenge\"")
    }

    static func parse(_ result: HTTPResult) throws(EngineError) -> Challenge {
        guard let doc = try? result.html(),
              let script = doc.first("//script[@id='anubis_challenge']")?.raw,
              let payload = JSON(text: script),
              let id = payload["challenge"]["id"].string,
              let randomData = payload["challenge"]["randomData"].string,
              let difficulty = payload["rules"]["difficulty"].int ?? payload["challenge"]["difficulty"].int,
              let algorithm = payload["rules"]["algorithm"].string ?? payload["challenge"]["method"].string
        else { throw .anubis }
        let method: Method
        switch algorithm {
        case "fast", "slow": method = .pow
        case "preact": method = .preact
        case "metarefresh": method = .metarefresh
        default: throw .anubis
        }
        let limit = method == .metarefresh ? maxMetarefreshDifficulty : maxDifficulty
        guard difficulty >= 0, difficulty <= limit else { throw .anubis }
        let prefix = doc.first("//script[@id='anubis_base_prefix']")?.raw ?? ""
        return Challenge(id: id, randomData: randomData, difficulty: difficulty,
                         basePrefix: JSON(text: prefix)?.string ?? "", method: method)
    }

    /// Finds a nonce whose SHA-256, written as hex, begins with `difficulty` zeros.
    static func proof(randomData: String, difficulty: Int) -> (nonce: Int, response: String)? {
        guard difficulty >= 0, difficulty <= maxDifficulty else { return nil }
        let limit = (1 << (difficulty * 4)) * 8
        let base = Data(randomData.utf8)
        for nonce in 0..<limit {
            if nonce & 1023 == 0, Task.isCancelled { return nil }
            var hasher = SHA256()
            hasher.update(data: base)
            hasher.update(data: Data(String(nonce).utf8))
            let digest = hasher.finalize()
            if hasZeros(digest, count: difficulty) { return (nonce, hex(digest)) }
        }
        return nil
    }

    private static func hasZeros(_ digest: SHA256.Digest, count: Int) -> Bool {
        let bytes = Array(digest)
        for i in 0..<(count / 2) where bytes[i] != 0 { return false }
        return count % 2 == 0 || bytes[count / 2] < 16
    }

    /// Solves the challenge and sends the proof. Returns Anubis's auth cookie.
    static func solve(_ result: HTTPResult, http: HTTPClient, cookies: [(name: String, value: String)]) async throws -> (name: String, value: String) {
        let challenge = try parse(result)
        switch challenge.method {
        case .pow: return try await solvePow(result, challenge, http: http, cookies: cookies)
        case .preact: return try await solvePreact(result, http: http, cookies: cookies)
        case .metarefresh: return try await solveMetarefresh(result, challenge, http: http, cookies: cookies)
        }
    }

    private static func solvePow(_ result: HTTPResult, _ challenge: Challenge, http: HTTPClient,
                                cookies: [(name: String, value: String)]) async throws -> (name: String, value: String) {
        guard let answer = proof(randomData: challenge.randomData, difficulty: challenge.difficulty) else { throw EngineError.anubis }
        let endpoint = try endpointComponents(result, basePrefix: challenge.basePrefix)
        guard let base = endpoint.url else { throw EngineError.anubis }
        let query = formEncode([
            "id": challenge.id,
            "response": answer.response,
            "nonce": String(answer.nonce),
            "redir": result.url.absoluteString,
            "elapsedTime": "1",
        ])
        guard let passURL = URL(string: base.absoluteString + "?" + query) else { throw EngineError.anubis }
        let pass = try await http.send(passURL.absoluteString, cookies: mergedCookies(cookies, result),
                                       limit: 1 << 20, followRedirects: false)
        return try authCookie(pass)
    }

    private static func solvePreact(_ result: HTTPResult, http: HTTPClient,
                                    cookies: [(name: String, value: String)]) async throws -> (name: String, value: String) {
        guard let doc = try? result.html(),
              let script = doc.first("//script[@id='preact_info']")?.raw,
              let info = JSON(text: script),
              let challenge = info["challenge"].string,
              let difficulty = info["difficulty"].int,
              let redir = info["redir"].string,
              difficulty >= 0, difficulty <= maxDifficulty else { throw EngineError.anubis }
        let answer = hex(SHA256.hash(data: Data(challenge.utf8)))
        // The browser waits difficulty * 125 ms; the server checks at least difficulty * 80 ms.
        try await pause(milliseconds: difficulty * 125)
        guard let resolved = URL(string: redir, relativeTo: result.url)?.absoluteURL,
              var components = URLComponents(url: resolved, resolvingAgainstBaseURL: false) else { throw EngineError.anubis }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "result" }
        items.append(URLQueryItem(name: "result", value: answer))
        components.queryItems = items
        guard let passURL = components.url else { throw EngineError.anubis }
        let pass = try await http.send(passURL.absoluteString, cookies: mergedCookies(cookies, result),
                                       limit: 1 << 20, followRedirects: false)
        return try authCookie(pass)
    }

    private static func solveMetarefresh(_ result: HTTPResult, _ challenge: Challenge, http: HTTPClient,
                                         cookies: [(name: String, value: String)]) async throws -> (name: String, value: String) {
        let endpoint = try endpointComponents(result, basePrefix: challenge.basePrefix)
        guard let base = endpoint.url else { throw EngineError.anubis }
        let query = formEncode([
            "id": challenge.id,
            "challenge": challenge.randomData,
            "redir": result.url.absoluteString,
        ])
        guard let passURL = URL(string: base.absoluteString + "?" + query) else { throw EngineError.anubis }
        // The server checks at least difficulty * 800 ms after issuing the challenge.
        try await pause(milliseconds: challenge.difficulty * 800 + 100)
        let pass = try await http.send(passURL.absoluteString, cookies: mergedCookies(cookies, result),
                                       limit: 1 << 20, followRedirects: false)
        return try authCookie(pass)
    }

    private static func endpointComponents(_ result: HTTPResult, basePrefix: String) throws(EngineError) -> URLComponents {
        guard var components = URLComponents(url: result.url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme, ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty else { throw .anubis }
        var prefix = basePrefix
        while prefix.hasSuffix("/") { prefix.removeLast() }
        components.path = prefix + "/.within.website/x/cmd/anubis/api/pass-challenge"
        components.query = nil
        components.fragment = nil
        return components
    }

    private static func mergedCookies(_ base: [(name: String, value: String)], _ response: HTTPResult) -> [(name: String, value: String)] {
        var merged: [String: String] = [:]
        for cookie in base { merged[cookie.name] = cookie.value }
        for cookie in response.cookies { merged[cookie.name] = cookie.value }
        return merged.map { (name: $0.key, value: $0.value) }
    }

    private static func authCookie(_ response: HTTPResult) throws(EngineError) -> (name: String, value: String) {
        guard (200..<400).contains(response.status),
              let auth = response.cookies.first(where: { $0.name.hasSuffix("-auth") }) else { throw .anubis }
        return auth
    }

    private static func pause(milliseconds: Int) async throws {
        if milliseconds > 0 { try await Task.sleep(for: .milliseconds(milliseconds)) }
    }
}

/// The short-lived auth cookie Anubis gives after a solved challenge.
actor AnubisCookies {
    static let shared = AnubisCookies()
    private var values: [String: (name: String, value: String, expires: Date)] = [:]

    private func key(_ url: URL) -> String {
        let host = url.host()?.lowercased() ?? ""
        let port = url.port ?? (url.scheme == "https" ? 443 : 80)
        return "\(host):\(port)"
    }

    func cookie(for url: URL, now: Date = .now) -> (name: String, value: String)? {
        let k = key(url)
        guard let entry = values[k] else { return nil }
        if entry.expires <= now {
            values[k] = nil
            return nil
        }
        return (entry.name, entry.value)
    }

    func set(_ cookie: (name: String, value: String), for url: URL, now: Date = .now, seconds: Double = 240) {
        if values.count > 100 { values = values.filter { $0.value.expires > now } }
        values[key(url)] = (cookie.name, cookie.value, now + seconds)
    }

    func remove(for url: URL) { values[key(url)] = nil }
    func clear() { values = [:] }
}
