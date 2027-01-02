import CryptoKit
import Foundation

/// Solves Anubis proof-of-work challenges, which Startpage uses as a bot check.
enum Anubis {
    /// Startpage asks for difficulty 4. Anything harder would take too long.
    static let maxDifficulty = 4

    struct Challenge: Sendable {
        let id: String
        let randomData: String
        let difficulty: Int
        let basePrefix: String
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
              let algorithm = payload["rules"]["algorithm"].string ?? payload["challenge"]["method"].string,
              ["fast", "slow"].contains(algorithm), difficulty >= 0, difficulty <= maxDifficulty
        else { throw .anubis }
        let prefix = doc.first("//script[@id='anubis_base_prefix']")?.raw ?? ""
        return Challenge(id: id, randomData: randomData, difficulty: difficulty,
                         basePrefix: JSON(text: prefix)?.string ?? "")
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
        guard let answer = proof(randomData: challenge.randomData, difficulty: challenge.difficulty) else { throw EngineError.anubis }
        guard var components = URLComponents(url: result.url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme, ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty else { throw EngineError.anubis }
        var prefix = challenge.basePrefix
        while prefix.hasSuffix("/") { prefix.removeLast() }
        components.path = prefix + "/.within.website/x/cmd/anubis/api/pass-challenge"
        components.query = nil
        components.fragment = nil
        guard let endpoint = components.url else { throw EngineError.anubis }
        let query = formEncode([
            "id": challenge.id,
            "response": answer.response,
            "nonce": String(answer.nonce),
            "redir": result.url.absoluteString,
            "elapsedTime": "1",
        ])
        guard let passURL = URL(string: endpoint.absoluteString + "?" + query) else { throw EngineError.anubis }
        var passCookies: [String: String] = [:]
        for cookie in cookies { passCookies[cookie.name] = cookie.value }
        for cookie in result.cookies { passCookies[cookie.name] = cookie.value }
        let pass = try await http.send(passURL.absoluteString,
                                       cookies: passCookies.map { (name: $0.key, value: $0.value) },
                                       limit: 1 << 20, followRedirects: false)
        guard (200..<400).contains(pass.status), let auth = pass.cookies.first(where: { $0.name.hasSuffix("-auth") }) else {
            throw EngineError.anubis
        }
        return auth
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
