import Foundation
import Testing
@testable import SearSwiftXNGKit

private func search(_ form: [String: String], cookies: [String: String] = [:], locale: String? = nil) throws -> SearchQuery {
    var preferences = Preferences()
    preferences.parse(cookies)
    return try SearchQuery(form: form, preferences: preferences, clientLocale: locale)
}

private func hit(_ url: String, _ title: String = "t", content: String = "") -> SearchResult { SearchResult(url: url, title: title, content: content) }
private func engine(_ name: String) -> Engine { EngineRegistry.byName[name]! }

struct QueryTests {
    @Test func splitsSyntaxFromTerms() {
        let q = RawTextQuery("!wp :fr <3 Wau  Holland")
        #expect(q.query == "Wau Holland")
        #expect(q.engineRefs == [EngineRef(name: "wikipedia", category: "none")])
        #expect(q.languages == ["fr"])
        #expect(q.timeout == 3)
        #expect(q.fullQuery == "!wp :fr <3 Wau Holland")
        #expect(q.fullQuery(replacingTerms: "CCC") == "!wp :fr <3 CCC")
    }

    @Test func parsesTimeouts() {
        #expect(RawTextQuery("<850 a").timeout == 0.85)
        #expect(RawTextQuery("<x a").query == "<x a")
    }

    @Test(arguments: [(":de a", "de"), (":de-CH a", "de-CH"), (":en_us a", "en-US"), (":german a", "de-DE"), (":united_kingdom a", "en-GB"), (":auto a", "auto")])
    func parsesLanguages(query: String, expected: String) { #expect(RawTextQuery(query).languages.last == expected) }

    @Test func bangsSelectCategories() {
        let q = RawTextQuery("!social_media linux")
        #expect(q.specific)
        #expect(q.engineRefs.count == EngineRegistry.inCategory("social media")?.count)
        #expect(!RawTextQuery("!nosuchengine linux").specific)
        #expect(RawTextQuery("!nosuchengine linux").query == "!nosuchengine linux")
    }

    @Test func externalBangs() {
        #expect(RawTextQuery("!!g cats").externalBang == "g")
        #expect(ExternalBangs.url("g", query: "a b&c") == "https://www.google.com/search?q=a+b%26c")
        #expect(ExternalBangs.url("nosuchbang", query: "a") == nil)
        #expect(RawTextQuery("!! cats").redirectToFirstResult)
    }

    @Test func completesLastPart() {
        #expect(RawTextQuery("cats !wiki").completions.contains("!wikipedia"))
        #expect(RawTextQuery("cats !wiki").fullQuery(completing: "!wikipedia") == "cats !wikipedia")
        #expect(RawTextQuery("!wiki cats").completions.isEmpty)
    }

    @Test func selectsEngines() throws {
        #expect(try search(["q": "a"]).categories == ["general"])
        #expect(try !search(["q": "a"]).engines.contains { $0.name == "bing" })
        #expect(try search(["q": "a", "engines": "bing, wikipedia,nope"]).engines.map(\.name) == ["bing", "wikipedia"])
        #expect(try search(["q": "a", "category_social_media": "1"]).categories == ["social media"])
        #expect(try search(["q": "a", "categories": "images,map"]).categories == ["images", "map"])
        #expect(try !search(["q": "a"], cookies: ["disabled_engines": "duckduckgo__general"]).engines.contains { $0.name == "duckduckgo" })
    }

    @Test(arguments: [["q": ""], ["q": "a", "pageno": "0"], ["q": "a", "pageno": "x"], ["q": "a", "pageno": "9223372036854775807"], ["q": "a", "safesearch": "3"], ["q": "a", "time_range": "decade"],
                      ["q": "a", "language": "klingon"], ["q": "a", "timeout_limit": "nan"]])
    func rejectsInvalidParameters(form: [String: String]) { #expect(throws: ParameterError.self) { try search(form) } }

    @Test func resolvesAutoLanguage() throws {
        #expect(try search(["q": "a"], locale: "de-DE").locale == "de-DE")
        #expect(try search(["q": "a"]).locale == "all")
        #expect(Routes.clientLocale("de-DE,de;q=0.9,en;q=0.8") == "de-DE")
        #expect(Routes.clientLocale("en;q=0.5, fr-FR") == "fr-FR")
        #expect(Routes.clientLocale("xx-YY") == nil)
    }

    @Test func registryIsConsistent() {
        for engine in EngineRegistry.all { #expect(!engine.categories.isEmpty && !engine.name.contains("__")) }
        for tab in EngineRegistry.tabs { #expect(EngineRegistry.inCategory(tab)?.contains { !$0.disabled } == true, "\(tab)") }
    }
}

struct ResultTests {
    @Test func mergesDuplicates() {
        var c = ResultContainer()
        c.extend(engine("duckduckgo"), EngineOutput(results: [hit("http://a.org/x", "Title", content: "short"), hit("https://b.org/")]))
        c.extend(engine("startpage"), EngineOutput(results: [hit("https://b.org/"), hit("https://a.org/x", "Longer title", content: "longer content")]))
        let results = c.ordered()
        #expect(results.count == 2)
        let a = results.first { $0.url.contains("a.org") }!
        #expect(a.url == "https://a.org/x" && a.title == "Longer title" && a.content == "longer content")
        #expect(a.engines == ["duckduckgo", "startpage"] && a.positions == [1, 2])
        // two positions double the weight: 2/1 + 2/2
        #expect(a.score == 3)
    }

    @Test func weightsMultiply() {
        var r = hit("https://a.org")
        r.engines = ["wikidata"]; r.positions = [2]
        #expect(ResultContainer.score(r) == 1)
        r.priority = .low
        #expect(ResultContainer.score(r) == 0)
    }

    @Test func groupsSimilarResults() {
        var c = ResultContainer()
        c.extend(engine("duckduckgo"), EngineOutput(results: (1...3).map { hit("https://a.org/\($0)") }))
        c.extend(engine("youtube"), EngineOutput(results: (1...3).map { videoResult(url: "https://v.org/\($0)", title: "v") }))
        #expect(c.ordered().map(\.template) == Array(repeating: "default.html", count: 3) + Array(repeating: "videos.html", count: 3))
    }

    @Test func limitsGroupSize() {
        var c = ResultContainer()
        c.extend(engine("duckduckgo"), EngineOutput(results: (1...12).map { hit("https://a.org/\($0)") }))
        #expect(Set(c.ordered().map(\.url)).count == 12)
    }

    @Test func keepsEqualScoresInEngineOrder() {
        var c = ResultContainer()
        c.extend(engine("duckduckgo"), EngineOutput(results: [hit("https://a.org/")]))
        c.extend(engine("startpage"), EngineOutput(results: [hit("https://b.org/")]))
        #expect(c.ordered().map(\.url) == ["https://a.org/", "https://b.org/"])
    }

    @Test func mergesInfoboxesWithSameId() {
        var c = ResultContainer()
        c.extend(engine("wikipedia"), EngineOutput(infoboxes: [Infobox(title: "X", id: "u", content: "long text", urls: [.init(title: "W", url: "w")])]))
        c.extend(engine("wikidata"), EngineOutput(infoboxes: [Infobox(title: "X", id: "u", content: "s", imgSrc: "i", urls: [.init(title: "W", url: "w"), .init(title: "D", url: "d")])]))
        #expect(c.infoboxes.count == 1)
        #expect(c.infoboxes[0].content == "long text" && c.infoboxes[0].imgSrc == "i" && c.infoboxes[0].urls.count == 2 && c.infoboxes[0].engine == "wikidata")
    }

    @Test func csvQuotes() {
        var c = ResultContainer()
        c.extend(engine("duckduckgo"), EngineOutput(results: [hit("https://a.org/", "a, \"b\"")]))
        #expect(Routes.csv(c).components(separatedBy: "\r\n")[1] == "\"a, \"\"b\"\"\",https://a.org/,,a.org,duckduckgo,1.0,result")
    }
}

struct HTTPTests {
    private func request(_ text: String) -> HTTPRequest? { if case .complete(let r) = HTTPRequest.parse(Data(text.utf8)) { r } else { nil } }

    @Test func parsesInPieces() {
        let whole = Data("POST /search?a=1 HTTP/1.1\r\nHost: x\r\nContent-Type: application/x-www-form-urlencoded\r\nContent-Length: 13\r\n\r\nq=a+b%26c&a=2".utf8)
        for n in 0..<whole.count { #expect(HTTPRequest.parse(whole.prefix(n)) == .incomplete) }
        guard case .complete(let r) = HTTPRequest.parse(whole) else { Issue.record("not parsed"); return }
        #expect(r.form == ["q": "a b&c", "a": "2"])
        #expect(r.path == "/search")
    }

    @Test(arguments: ["GARBAGE\r\n\r\n", "GET x HTTP/1.1\r\n\r\n", "GET / HTTP/1.1\r\nContent-Length: -1\r\n\r\n", "GET / HTTP/1.1\r\nnocolon\r\n\r\n"])
    func rejectsGarbage(text: String) { #expect(HTTPRequest.parse(Data(text.utf8)) == .invalid(400)) }

    @Test func limitsSize() {
        #expect(HTTPRequest.parse(Data("POST / HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n".utf8)) == .invalid(413))
        #expect(HTTPRequest.parse(Data(repeating: 65, count: 70000)) == .invalid(431))
    }

    @Test func readsMultipartForms() {
        let body = "--B\r\nContent-Disposition: form-data; name=\"q\"\r\n\r\na b\r\n--B\r\nContent-Disposition: form-data; name=\"pageno\"\r\n\r\n2\r\n--B--\r\n"
        #expect(request("POST /search HTTP/1.1\r\nContent-Type: multipart/form-data; boundary=B\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)")?.form == ["q": "a b", "pageno": "2"])
    }

    @Test func rejectsForeignHosts() async {
        let routes = Routes()
        let get = { (host: String, path: String) in HTTPRequest(method: "GET", path: path, query: [], headers: ["host": host], body: Data()) }
        #expect(await routes.respond(to: get("evil.example:8888", "/healthz")).status == 421)
        #expect(await routes.respond(to: get("localhost:8888", "/healthz")).status == 200)
        #expect(await routes.respond(to: get("localhost:8888", "/static/../icons.json")).status == 404)
        #expect(await routes.respond(to: get("localhost:8888", "/static/themes/simple/sxng-core.min.js")).status == 200)
    }

    @Test func preferencesSurviveCookiesAndHash() {
        var p = Preferences()
        p.parse(form: ["language": "de", "safesearch": "2", "image_proxy": "on", "category_general": "on", "category_social media": "on",
                       "engine_wikipedia__general": "on", "engine_mastodon_users__social_media": "on", "plugin_hash_plugin": "on"])
        #expect(p["language"] == "de" && p.isOn("image_proxy") && !p.isOn("search_on_category_select"))
        #expect(p.categories == ["general", "social media"])
        #expect(p.disabledEngines.contains(EngineRef(name: "wikipedia", category: "general")) && p.disabledEngines.contains(EngineRef(name: "mastodon users", category: "social media")))
        #expect(!p.disabledEngines.contains(EngineRef(name: "bing", category: "general")))
        #expect(!p.enabledPlugins.contains("hash_plugin") && p.enabledPlugins.contains("infiniteScroll"))

        var fromCookies = Preferences(), fromHash = Preferences()
        fromCookies.parse(p.cookies)
        let valid = fromHash.parse(encoded: p.encoded)
        #expect(valid)
        #expect(fromCookies.cookies == p.cookies && fromHash.cookies == p.cookies)
        let garbage = fromHash.parse(encoded: "not a hash"), wrongMethod = fromHash.parse(["method": "DELETE"])
        #expect(!garbage && !wrongMethod && fromHash["method"] == "GET")
    }
}

struct PageTests {
    @Test func escapesEngineData() {
        var c = ResultContainer()
        var bad = hit("javascript:alert(1)", "<img src=x onerror=alert(1)>", content: "\"><script>alert(1)</script>")
        bad.thumbnail = "javascript:alert(2)"
        c.extend(engine("duckduckgo"), EngineOutput(results: [bad], answers: [Answer(answer: "<b>x</b>", url: "javascript:1")], infoboxes: [Infobox(title: "<i>", id: "1", imgSrc: "\" onload=\"x")]))
        c.extend(engine("piratebay"), EngineOutput(results: [torrentResult(url: "https://t.org/", title: "t", magnet: "javascript:alert(3)", seed: "<s>", leech: "", filesize: "", date: nil)]))
        c.extend(engine("npm"), EngineOutput(results: [packageResult(url: "https://n.org/", title: "p", version: "<s>1", homepage: "javascript:alert(6)", source: "JavaScript:alert(7)")]))
        c.extend(engine("odysee"), EngineOutput(results: [videoResult(url: "https://v.org/", title: "v", iframe: "javascript:alert(8)", thumbnail: "javascript:alert(9)")]))
        c.extend(engine("bing images"), EngineOutput(results: [imageResult(url: "https://i.org/", title: "'\"<", image: "javascript:alert(4)", thumbnail: "javascript:alert(5)")]))
        let query = try! search(["q": "\"><script>q</script>"])
        let html = Pages(PageContext(preferences: Preferences(), baseURL: "http://127.0.0.1:8888/", form: ["q": "\"><script>q</script>"])).results(query, c)
        for attack in ["<script>", "=\"javascript:", "<img src=x", "<b>x", "<s>", " onload="] { #expect(!html.lowercased().contains(attack), "\(attack)") }
    }

    /// The token of an engine belongs to the next page only.
    @Test func onlyTheNextPageGetsTheToken() throws {
        var c = ResultContainer()
        c.extend(engine("youtube"), EngineOutput(results: [hit("https://a.org/")], engineData: ["next_page_token": "tok3"]))
        let html = Pages(PageContext(preferences: Preferences(), baseURL: "/", form: ["q": "a"])).results(try search(["q": "a", "pageno": "2"]), c)
        let forms = html.components(separatedBy: "<form").filter { $0.contains("tok3") }
        #expect(!forms.isEmpty && forms.allSatisfy { $0.contains("name=\"pageno\" value=\"3\"") })
    }

    @Test func highlightsWithoutBreakingEntities() {
        #expect(Pages.highlight("AT&T amp Amps", "amp") == "AT&amp;T <span class=\"highlight\">amp</span> Amps")
        #expect(Pages.highlight("日本語", "本") == "日<span class=\"highlight\">本</span>語")
        #expect(Pages.highlight("a+b (c", "a+b (") == "<span class=\"highlight\">a+b</span> (c")
    }

    @Test func signsProxiedImages() {
        let signature = Pages.signature("https://a.org/i.png")
        #expect(Pages.isSigned("https://a.org/i.png", signature))
        #expect(!Pages.isSigned("https://a.org/j.png", signature) && !Pages.isSigned("https://a.org/i.png", "") && !Pages.isSigned("https://a.org/i.png", "é"))
    }

    @Test func formatsURLsAndAges() {
        #expect(Pages.prettyURL("https://a.org/b/c/", style: "pretty") == ["https://a.org", " › b › c"])
        #expect(Pages.prettyURL("https://a.org/b", style: "host") == ["a.org"])
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(Pages.age(now.addingTimeInterval(-3700), now: now) == "1 hour(s), 1 minute(s) ago")
        #expect(Pages.age(parseDate("2020-01-01")!, now: now) == "2020")
    }
}

struct PluginTests {
    @Test func hashes() {
        #expect(Plugins.hash("md5 lorem ipsum") == "md5 hash digest: 80a751fde577028640c419000e33eba6")
        #expect(Plugins.hash("sha224 abc") == "sha224 hash digest: 23097d223405d8228642a477bda255b32aadbce4bda0b3f7e36c9da7")
        #expect(Plugins.hash("md5 ") == nil)
    }

    @Test(arguments: [("10 km to m", "10,000 m"), ("20 C to F", "68 °F"), ("1 mi in km", "1.609344 km"), ("5 Bft to m/s", "10.7 m/s"), ("5,5 km to m", "5,500 m")])
    func convertsUnits(query: String, expected: String) { #expect(UnitConverter.answer(query) == expected) }

    @Test(arguments: ["10 km", "10 km to kg", "swift to go", "from here to there"])
    func ignoresOtherQueries(query: String) { #expect(UnitConverter.answer(query) == nil) }

    @Test(arguments: [("5.5", 5.5), ("5,5", 5.5), ("0,500", 0.5), ("1,000", 1000), ("-1,234,567", -1_234_567), ("1,234.56", 1234.56), ("1.234,56", 1234.56), ("1,5e3", 1500), ("1,2,3", nil), ("x", nil)] as [(String, Double?)])
    func readsNumbers(text: String, expected: Double?) { #expect(parseNumber(text) == expected) }

    @Test func answers() {
        #expect(Answerers.ask("sum 1,5, 2, 1,000").first?.answer.hasSuffix("= 1,003.5") == true)
        #expect(Answerers.ask("avg 1 2 6").first?.answer == "[en] avg(1, 2, 6) = 3")
        #expect(Answerers.ask("random uuid").first.flatMap { UUID(uuidString: $0.answer) } != nil)
        #expect(Answerers.ask("max power").isEmpty && Answerers.ask("random").isEmpty && Answerers.ask("random thoughts").isEmpty)
    }

    @Test func removesTrackers() {
        let rules = TrackerPatterns.parse(["providers": [
            "global": ["urlPattern": ".*", "rules": ["(?:%3F)?utm(?:_[a-z_]*)?"], "exceptions": ["^https?:\\/\\/keep\\.org"]],
        ]])
        #expect(TrackerPatterns.clean("https://a.org/?utm_source=x&id=1#f", rules) == "https://a.org/?id=1#f")
        #expect(TrackerPatterns.clean("https://keep.org/?utm_source=x", rules) == "https://keep.org/?utm_source=x")
        #expect(TrackerPatterns.clean("https://a.org/?notutm_source=x", rules) == "https://a.org/?notutm_source=x")
    }

    @Test func parsesCurrencies() {
        #expect(Currency.parse("10 usd to eur") == .init(amount: 10, from: "USD", to: "EUR"))
        #expect(Currency.parse("5,50 usd to eur")?.amount == 5.5 && Currency.parse("1,000 usd to eur")?.amount == 1000 && Currency.parse("what is 3 usd in eur")?.amount == 3)
        #expect(Currency.parse("2.5 $ in euro") == .init(amount: 2.5, from: "USD", to: "EUR"))
        #expect(Currency.parse("10 apples to oranges") == nil)
        #expect(MyMemory.parse("en-de house")?.to == "de")
        #expect(MyMemory.parse("covid-test results") == nil)
    }
}
