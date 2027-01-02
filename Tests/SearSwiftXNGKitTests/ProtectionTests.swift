import CryptoKit
import Foundation
import Network
import Synchronization
import Testing
@testable import SearSwiftXNGKit

/// Everything that keeps search engines from blocking us and strangers from using the server.
struct ProtectionTests {
    private func engine(_ name: String, _ search: @escaping @Sendable (EngineRequest) async throws -> EngineOutput = { _ in EngineOutput() }) -> Engine {
        Engine(name: name, shortcut: name, categories: ["general"], website: "", search: search)
    }

    private func respond(_ path: String, method: String = "GET", query: [(String, String)] = [], _ headers: [String: String] = [:]) async -> HTTPResponse {
        await Routes().respond(to: HTTPRequest(method: method, path: path, query: query, headers: ["host": "127.0.0.1:8888"].merging(headers) { $1 }, body: Data()))
    }

    // MARK: Search engines

    @Test func asksOnceForTheSameSearch() async {
        let counter = Counter()
        let e = engine("cache test") { r in
            await counter.add()
            return EngineOutput(results: [SearchResult(url: "https://a.org/\(r.pageno)", title: "A")])
        }
        for page in [1, 1, 2, 1] { _ = await Search.ask(e, EngineRequest(query: "q", pageno: page), timeout: 3) }
        #expect(await counter.count == 2)
    }

    @Test func concurrentSearchesShareOneRequest() async {
        let counter = Counter()
        let e = engine("parallel searches") { _ in
            await counter.add()
            try await Task.sleep(for: .milliseconds(50))
            return EngineOutput()
        }
        await withTaskGroup(of: Search.Outcome.self) { group in
            for _ in 0..<25 { group.addTask { await Search.ask(e, EngineRequest(query: "q"), timeout: 3) } }
            for await outcome in group {
                guard case .success = outcome else { Issue.record("Missing shared answer"); continue }
            }
        }
        #expect(await counter.count == 1)
    }

    @Test func suggestionPausesRespectSearchBlocks() async {
        let status = EngineStatus(), now = Date.now, e = engine("a")
        await status.failed(e, .anubis, now: now)
        #expect(await !status.allowsSuggestions("a", now: now + 599))
        #expect(await status.allowsSuggestions("a", now: now + 600))
        await status.suggestionsFailed("b", .tooManyRequests(retryAfter: 900), now: now)
        #expect(await !status.allowsSuggestions("b", now: now + 899))
        #expect(await status.allowsSuggestions("b", now: now + 900))
        #expect(await status.refusal(engine("b"), now: now) == nil)
    }

    @Test func forgetsAnswers() async {
        let cache = ResultCache(), e = engine("x"), r = EngineRequest(query: "q"), now = Date.now
        await cache.set(e, r, EngineOutput(), now: now)
        #expect(await cache.get(e, r, now: now + 59) != nil)
        #expect(await cache.get(e, r, now: now + 61) == nil)
        await cache.set(e, r, EngineOutput(results: [SearchResult(url: "u", title: "t")]), now: now)
        #expect(await cache.get(e, r, now: now + 599) != nil)
        #expect(await cache.get(e, r, now: now + 601) == nil)
    }

    @Test func cacheStaysSmall() async {
        let cache = ResultCache(), e = engine("x"), now = Date.now
        for i in 0..<250 { await cache.set(e, EngineRequest(query: "\(i)"), EngineOutput(results: [SearchResult(url: "u", title: "t")]), now: now + Double(i) / 1000) }
        #expect(await cache.get(e, EngineRequest(query: "0"), now: now + 1) == nil)
        #expect(await cache.get(e, EngineRequest(query: "249"), now: now + 1) != nil)
    }

    @Test func keepsEngineTokensBetweenLaunches() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "engine-cache-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let key = "query with private words", cache = EngineCache(fileURL: file)
        await cache.set(key, "token", seconds: 60)
        #expect(await cache.get(key) == "token")
        #expect(await EngineCache(fileURL: file).get(key) == "token")
        let stored = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        #expect(!stored.contains(key))

        await cache.set("volatile", "value", seconds: 60, persistent: false)
        #expect(await cache.get("volatile") == "value")
        let reloaded = EngineCache(fileURL: file)
        #expect(await reloaded.get("volatile") == nil)
        #expect(await reloaded.get(key) == "token")
    }

    @Test func retriesAfterConnectionDrop() async throws {
        let port = freePort(), queue = DispatchQueue(label: "connection drop"), listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
        let attempts = Mutex(0)
        listener.newConnectionHandler = { connection in
            let attempt = attempts.withLock { $0 += 1; return $0 }
            connection.start(queue: queue)
            if attempt == 1 {
                connection.cancel()
            } else {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in
                    let response = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok"
                    connection.send(content: Data(response.utf8), contentContext: .finalMessage, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
        let states = AsyncStream<NWListener.State> { continuation in listener.stateUpdateHandler = { continuation.yield($0) } }
        listener.start(queue: queue)
        for await state in states {
            if case .ready = state { break }
        }
        defer { listener.cancel() }
        #expect(try await HTTPClient().get("http://127.0.0.1:\(port)/").text == "ok")
        #expect(attempts.withLock { $0 } == 2)
    }

    @Test func limitsRequestsPerHost() async {
        let status = EngineStatus(), e = engine("a"), now = Date.now
        for _ in 1...20 { #expect(await status.refusal(e, now: now) == nil) }
        #expect(await status.refusal(e, now: now) == "too many searches")
        #expect(await status.refusal(engine("b"), now: now) == nil)
        #expect(await status.refusal(e, now: now + 2) == nil)
        #expect(await status.refusal(e, now: now + 2) != nil)
        #expect(await status.refusal(e, now: now + 100) == nil)
    }

    @Test func pausesGetLonger() async {
        let status = EngineStatus(), e = engine("a")
        var now = Date.now
        for pause in [180.0, 360, 720, 1440, 2880, 3600, 3600] {
            await status.failed(e, .accessDenied, now: now)
            // failures during the pause do not count again
            await status.failed(e, .accessDenied, now: now + 1)
            #expect(await status.refusal(e, now: now + pause - 1) == "access denied")
            #expect(await status.refusal(e, now: now + pause + 400) == nil)
            now += pause + 400
        }
        await status.succeeded(e, time: 1, results: 1, now: now)
        await status.failed(e, .timeout, now: now)
        #expect(await status.refusal(e, now: now + 4) != nil)
        #expect(await status.refusal(e, now: now + 6) == nil)
    }

    @Test func anubisStartsWithAShortPause() async throws {
        let port = freePort()
        let server = try HTTPServer(port: port, network: false) { _ in HTTPResponse(type: "text/html", Data(#"<script id="anubis_challenge">{}</script>"#.utf8)) }
        try await server.start()
        defer { server.stop() }
        let error = try #require(await #expect(throws: EngineError.self) { try await HTTPClient().get("http://127.0.0.1:\(port)/") })
        let status = EngineStatus(), e = engine("a")
        var now = Date.now
        for pause in [600.0, 1200, 2400, 3600, 3600] {
            await status.failed(e, error, now: now)
            #expect(await status.refusal(e, now: now + pause - 1) == "Anubis")
            now += pause + 1
            #expect(await status.refusal(e, now: now) == nil)
        }
    }

    @Test func solvesAnubisAndReusesItsCookie() async throws {
        let port = freePort()
        let url = "http://127.0.0.1:\(port)/"
        let seen = Mutex<[HTTPRequest]>([])
        let challenge = #"<script id="anubis_challenge" type="application/json">{"rules":{"algorithm":"fast","difficulty":2},"challenge":{"id":"challenge-1","randomData":"abc","method":"fast","difficulty":2}}</script><script id="anubis_base_prefix" type="application/json">""</script>"#
        let server = try HTTPServer(port: port, network: false) { request in
            seen.withLock { $0.append(request) }
            if request.path == "/.within.website/x/cmd/anubis/api/pass-challenge" {
                let query = Dictionary(request.query) { first, _ in first }
                let nonce = query["nonce"] ?? "", digest = hex(SHA256.hash(data: Data(("abc" + nonce).utf8)))
                guard query["id"] == "challenge-1", query["response"] == digest, digest.hasPrefix("00"),
                      query["redir"] == url, query["elapsedTime"] != nil,
                      request.cookies["anubis-cookie-verification"] == "verify", request.cookies["anubis-pow"] == "pow"
                else { return HTTPResponse(403, "") }
                var response = HTTPResponse(302, "")
                response.headers.append(("Location", url))
                response.headers.append(("Set-Cookie", "test-anubis-auth=token; Path=/; HttpOnly"))
                return response
            }
            guard request.cookies["test-anubis-auth"] == "token" else {
                var response = HTTPResponse(type: "text/html", challenge)
                response.headers.append(("Set-Cookie", "anubis-cookie-verification=verify; Path=/"))
                response.headers.append(("Set-Cookie", "anubis-pow=pow; Path=/"))
                return response
            }
            return HTTPResponse(type: "text/html", "ok")
        }
        try await server.start()
        defer { server.stop() }
        await AnubisCookies.shared.remove(for: URL(string: url)!)

        let client = HTTPClient()
        #expect(try await client.get(url).text == "ok")
        #expect(try await client.get(url).text == "ok")
        let requests = seen.withLock { $0 }
        #expect(requests.filter { $0.path == "/.within.website/x/cmd/anubis/api/pass-challenge" }.count == 1)
        #expect(requests.filter { $0.path == "/" && $0.cookies["test-anubis-auth"] == "token" }.count == 2)
        await AnubisCookies.shared.remove(for: URL(string: url)!)
    }

    @Test func anubisProofRespectsTheDifficulty() throws {
        let (nonce, digest) = try #require(Anubis.proof(randomData: "abc", difficulty: 2))
        #expect(digest == hex(SHA256.hash(data: Data(("abc" + String(nonce)).utf8))) && digest.hasPrefix("00"))
        #expect(Anubis.proof(randomData: "abc", difficulty: 5) == nil)
    }

    @Test func solvesAnubisPreactChallenge() async throws {
        let port = freePort(), url = "http://127.0.0.1:\(port)/"
        let seen = Mutex<[HTTPRequest]>([])
        let redirect = "/.within.website/x/cmd/anubis/api/pass-challenge?id=preact-1&redir=\(url.percentEncoded)&marker=keep"
        let challenge = "<script id=\"anubis_challenge\" type=\"application/json\">{\"rules\":{\"algorithm\":\"preact\",\"difficulty\":1},\"challenge\":{\"id\":\"preact-1\",\"randomData\":\"preact-challenge\",\"method\":\"preact\",\"difficulty\":1}}</script><script id=\"preact_info\" type=\"application/json\">{\"redir\":\"\(redirect)\",\"challenge\":\"preact-challenge\",\"difficulty\":1}</script>"
        let server = try HTTPServer(port: port, network: false) { request in
            seen.withLock { $0.append(request) }
            if request.path == "/.within.website/x/cmd/anubis/api/pass-challenge" {
                let query = Dictionary(request.query) { first, _ in first }
                let result = hex(SHA256.hash(data: Data("preact-challenge".utf8)))
                guard query["result"] == result, query["marker"] == "keep",
                      request.cookies["anubis-cookie-verification"] == "preact-verify" else { return HTTPResponse(403, "") }
                var response = HTTPResponse(302, "")
                response.headers.append(("Location", url))
                response.headers.append(("Set-Cookie", "test-anubis-auth=preact-token; Path=/; HttpOnly"))
                return response
            }
            guard request.cookies["test-anubis-auth"] == "preact-token" else {
                var response = HTTPResponse(type: "text/html", challenge)
                response.headers.append(("Set-Cookie", "anubis-cookie-verification=preact-verify; Path=/"))
                return response
            }
            return HTTPResponse(type: "text/html", "ok")
        }
        try await server.start()
        defer { server.stop() }
        await AnubisCookies.shared.remove(for: URL(string: url)!)
        #expect(try await HTTPClient().get(url).text == "ok")
        #expect(seen.withLock { $0 }.filter { $0.path == "/.within.website/x/cmd/anubis/api/pass-challenge" }.count == 1)
        await AnubisCookies.shared.remove(for: URL(string: url)!)
    }

    @Test func solvesAnubisMetarefreshChallenge() async throws {
        let port = freePort(), url = "http://127.0.0.1:\(port)/"
        let seen = Mutex<[HTTPRequest]>([])
        let challenge = #"<script id="anubis_challenge" type="application/json">{"rules":{"algorithm":"metarefresh","difficulty":1},"challenge":{"id":"meta-1","randomData":"meta-random","method":"metarefresh","difficulty":1}}</script>"#
        let server = try HTTPServer(port: port, network: false) { request in
            seen.withLock { $0.append(request) }
            if request.path == "/.within.website/x/cmd/anubis/api/pass-challenge" {
                let query = Dictionary(request.query) { first, _ in first }
                guard query["id"] == "meta-1", query["challenge"] == "meta-random", query["redir"] == url,
                      request.cookies["anubis-cookie-verification"] == "meta-verify" else { return HTTPResponse(403, "") }
                var response = HTTPResponse(302, "")
                response.headers.append(("Location", url))
                response.headers.append(("Set-Cookie", "test-anubis-auth=meta-token; Path=/; HttpOnly"))
                return response
            }
            guard request.cookies["test-anubis-auth"] == "meta-token" else {
                var response = HTTPResponse(type: "text/html", challenge)
                response.headers.append(("Set-Cookie", "anubis-cookie-verification=meta-verify; Path=/"))
                return response
            }
            return HTTPResponse(type: "text/html", "ok")
        }
        try await server.start()
        defer { server.stop() }
        await AnubisCookies.shared.remove(for: URL(string: url)!)
        #expect(try await HTTPClient().get(url).text == "ok")
        #expect(seen.withLock { $0 }.filter { $0.path == "/.within.website/x/cmd/anubis/api/pass-challenge" }.count == 1)
        await AnubisCookies.shared.remove(for: URL(string: url)!)
    }

    @Test func rejectsUnknownAnubisMethodsAndHighMetarefreshDifficulty() {
        let unknown = #"<script id="anubis_challenge" type="application/json">{"rules":{"algorithm":"wasm","difficulty":1},"challenge":{"id":"x","randomData":"abc","method":"wasm"}}</script>"#
        let hard = #"<script id="anubis_challenge" type="application/json">{"rules":{"algorithm":"metarefresh","difficulty":3},"challenge":{"id":"x","randomData":"abc","method":"metarefresh"}}</script>"#
        let url = URL(string: "http://example.test/")!
        for html in [unknown, hard] {
            let result = HTTPResult(data: Data(html.utf8), status: 200, url: url, type: "text/html")
            #expect(throws: EngineError.self) { try Anubis.parse(result) }
        }
    }

    @Test func respectsRetryAfter() {
        #expect(EngineError.tooManyRequests(retryAfter: 900).suspension == 900)
        #expect(EngineError.tooManyRequests(retryAfter: 1).suspension == 180)
        #expect(EngineError.tooManyRequests().suspension == 180)
    }

    @Test func namesItselfWithAContactToServices() {
        #expect(HTTPClient.honest.hasPrefix("SearSwiftXNG/"))
        #expect(HTTPClient.honest.contains("https://github.com/osxdoc/SearSwiftXNG"))
    }

    @Test func enginesOfOneCompanyShareTheirPause() {
        for company in ["duckduckgo", "bing", "startpage"] {
            #expect(Set(EngineRegistry.all.filter { $0.name.hasPrefix(company) }.map(\.host)) == [company])
        }
    }

    @Test func stopsBigDownloads() async throws {
        let port = freePort()
        let server = try HTTPServer(port: port, network: false) { _ in HTTPResponse(type: "image/png", Data(count: 3 << 20)) }
        try await server.start()
        defer { server.stop() }
        await #expect(throws: EngineError.self) { try await HTTPClient().get("http://127.0.0.1:\(port)/", limit: 1 << 20) }
        #expect(try await HTTPClient().get("http://127.0.0.1:\(port)/", limit: 4 << 20).data.count == 3 << 20)
    }

    // MARK: Server

    @Test(arguments: ["127.0.0.1:8888", "localhost", "192.168.1.20:8888", "[::1]:8888", "MacBook.local:8888", "macbook:8888", "host.docker.internal:8888"])
    func acceptsLocalHosts(host: String) { #expect(Routes.isLocal(host: host)) }

    @Test(arguments: ["evil.example", "127.0.0.1.evil.example:8888", "local", "x.local.evil.com", "a\"b", "", "[evil]", "evil.com:80:80", "localhost/"])
    func rejectsForeignHosts(host: String) { #expect(Routes.isLocal(host: host) == (host == "local")) }

    @Test func blocksBackgroundRequestsOfWebsites() async {
        let image = ["sec-fetch-site": "cross-site", "sec-fetch-mode": "no-cors", "sec-fetch-dest": "image"]
        let link = ["sec-fetch-site": "cross-site", "sec-fetch-mode": "navigate", "sec-fetch-dest": "document"]
        let frame = ["sec-fetch-site": "cross-site", "sec-fetch-mode": "navigate", "sec-fetch-dest": "iframe"]
        let q = [("q", "avg 1 2 3")]
        #expect(await respond("/search", query: q, image).status == 403)
        #expect(await respond("/search", query: q, frame).status == 403)
        #expect(await respond("/search", query: q, link).status == 200)
        #expect(await respond("/search", query: q).status == 200)
        #expect(await respond("/search", query: q, ["sec-fetch-site": "same-origin", "sec-fetch-mode": "cors"]).status == 200)
    }

    @Test func websitesCanNotChangeSettings() async {
        let link = ["sec-fetch-site": "cross-site", "sec-fetch-mode": "navigate", "sec-fetch-dest": "document"]
        let saves = { (r: HTTPResponse) in r.headers.contains { $0.0 == "Set-Cookie" } }
        let hash = [("preferences", Preferences().encoded)]
        #expect(await respond("/preferences", method: "POST", link).status == 403)
        #expect(await respond("/preferences", method: "POST", ["origin": "http://evil.example"]).status == 403)
        #expect(await respond("/clear_cookies", link).status == 403)
        #expect(await !saves(respond("/preferences", query: hash, link)))
        // our own pages and typed addresses still can
        #expect(await saves(respond("/preferences", query: hash, ["sec-fetch-site": "none"])))
        #expect(await saves(respond("/preferences", method: "POST", ["origin": "null", "sec-fetch-site": "same-origin"])))
        #expect(await saves(respond("/preferences", method: "POST", ["origin": "http://127.0.0.1:8888"])))
    }

    /// Browsers do not send Sec-Fetch-Site to http://name.local, and a link looks like a typed address there.
    @Test func otherDevicesNeedTheTokenToChangeSettings() async {
        let sets = { (r: HTTPResponse) in r.headers.contains { $0.0 == "Set-Cookie" } }
        let cookie = ["cookie": "language=de"], hash = [("preferences", Preferences().encoded)], token = [("token", Pages.settingsToken)]
        let preview = await respond("/preferences", query: hash)
        #expect(!sets(preview) && String(decoding: preview.body, as: UTF8.self).contains("not saved yet"))
        #expect(await !sets(respond("/preferences", method: "POST", ["origin": "null"])))
        #expect(await sets(respond("/preferences", method: "POST", query: token, ["origin": "null"])))
        #expect(await !sets(respond("/clear_cookies", cookie)))
        #expect(await sets(respond("/clear_cookies", query: token, cookie)))
        #expect(await !sets(respond("/clear_cookies", query: token, cookie.merging(["origin": "http://evil.example"]) { $1 })))
    }

    @Test func rejectsLongSignaturesAtOnce() {
        let long = String(repeating: "a", count: 1 << 20)
        var signed = true
        let time = ContinuousClock().measure { signed = Pages.isSigned("https://a.org/", long) }
        #expect(!signed && time < .seconds(1))
    }

    @Test func timeLimitEndsWaiting() async {
        let time = await ContinuousClock().measure {
            await #expect(throws: EngineError.self) { try await withTimeout(0.1) { try await Task.sleep(for: .seconds(20)) } }
        }
        #expect(time < .seconds(5))
    }

    @Test func tellsClientsTheirAddress() async throws {
        let port = freePort()
        let server = try await SearchServer.start(port: port)
        defer { server.stop() }
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/search?q=ip&format=json")!)
        #expect(JSON(data: data)?["answers"][0]["answer"] == "Your IP is: 127.0.0.1")
    }
}

private actor Counter {
    var count = 0
    func add() { count += 1 }
}
