import Foundation
import Synchronization
import Testing
@testable import SearSwiftXNGKit

struct SettingsTests {
    @Test func surviveStoring() {
        var settings = SearchSettings()
        settings.language = "de"
        settings.language = "klingon"
        settings.safeSearch = .strict
        settings.autocomplete = ""
        settings[engine: "duckduckgo"] = false
        settings[engine: "npm"] = true
        settings[plugin: "calculator"] = false
        let copy = SearchSettings(settings.stored)
        #expect(copy == settings && copy.language == "de" && copy.safeSearch == .strict && copy.autocomplete.isEmpty)
        #expect(!copy[engine: "duckduckgo"] && copy[engine: "npm"] && !copy[plugin: "calculator"] && copy[engine: "wikipedia"])
        #expect(SearchSettings(["nonsense": "1", "safesearch": "9", "disabled_engines": "gone__general"]) == SearchSettings())
    }

    @Test func decideWhichEnginesAreAsked() throws {
        var settings = SearchSettings()
        settings[engine: "duckduckgo"] = false
        settings[engine: "wiby"] = true
        let asked = { (settings: SearchSettings, category: String) in try SearchQuery(form: ["q": "x", "categories": category], preferences: settings.preferences, clientLocale: nil).engines.map(\.name) }
        #expect(try asked(SearchSettings(), "general").contains("duckduckgo") && !asked(SearchSettings(), "general").contains("wiby"))
        #expect(try !asked(settings, "general").contains("duckduckgo") && asked(settings, "general").contains("wiby"))
    }

    /// Visitors start with the settings of the app. What they change themselves wins, also if it is the factory setting.
    @Test func applyToVisitorsOfTheServer() async throws {
        let routes = Routes()
        var settings = SearchSettings()
        settings[engine: "wiby"] = true
        routes.defaults.preferences.withLock { $0 = settings.preferences }
        let isOn = { (cookies: String) async -> Bool in
            let page = await routes.respond(to: HTTPRequest(method: "GET", path: "/preferences", query: [], headers: ["host": "127.0.0.1:8888", "cookie": cookies], body: Data()))
            let html = String(decoding: page.body, as: UTF8.self)
            let box = try! #require(html.firstMatch(of: /<input type="checkbox" name="engine_wiby__general"[^>]*>/)).output
            return !box.contains(" checked")
        }
        #expect(await isOn(""))
        #expect(await !isOn("disabled_engines=wiby__general"))
        var visitor = settings.preferences.asDefaults
        visitor.set(engine: "wiby", on: false)
        #expect(visitor.cookies["disabled_engines"] == "wiby__general")
    }

    @Test func searchInTheAppReportsActivity() async throws {
        let seen = Mutex<[SearchActivity]>([])
        _ = try await SearXNG.search(.init("avg 1 2 3"), activity: { search in seen.withLock { $0.append(search) } })
        let all = seen.withLock { $0 }
        #expect(all.count == 2 && all[0].isLocal && all[0].client.isEmpty && all[1].finished != nil)
    }

    /// None of the map engines can filter by time, so nobody is asked.
    @Test func saysWhenNoEngineFits() async throws {
        #expect(try await SearXNG.search(.init("berlin", categories: ["map"], timeRange: .week)).noEngineFits)
        #expect(try await !SearXNG.search(.init("avg 1 2 3")).noEngineFits)
        let page = await Routes().respond(to: HTTPRequest(method: "GET", path: "/search", query: [("q", "berlin"), ("categories", "map"), ("time_range", "week")], headers: ["host": "127.0.0.1:8888"], body: Data()))
        #expect(String(decoding: page.body, as: UTF8.self).contains("can filter by time"))
    }

    /// `!!` opens the first result
    @Test func firstResult() async throws {
        let engine = try #require(EngineRegistry.byName["wikipedia"])
        await ResultCache.shared.set(engine, EngineRequest(query: "first of all", locale: "all", category: "general"), EngineOutput(results: [SearchResult(url: "https://first.org/", title: "First")]))
        #expect(try await SearXNG.search(.init("!! !wp first of all", language: "all")).redirect == "https://first.org/")
        #expect(try await SearXNG.search(.init("!wp first of all", language: "all")).redirect == nil)
    }

    @Test func pagesHaveOurNameAndLogo() async {
        let get = { (path: String, query: [(String, String)]) in await Routes().respond(to: HTTPRequest(method: "GET", path: path, query: query, headers: ["host": "127.0.0.1:8888"], body: Data())) }
        for (path, query) in [("/", []), ("/preferences", []), ("/stats", []), ("/search", [("q", "avg 1 2")]), ("/opensearch.xml", []), ("/manifest.json", []), ("/search", [("q", "avg 1 2"), ("format", "rss")])] {
            let text = String(decoding: await get(path, query).body, as: UTF8.self)
            #expect(!text.contains("SearXNG") && text.contains("SearSwiftXNG"), "\(path)")
        }
        // the license asks for this
        #expect(String(decoding: await get("/info/en/about", []).body, as: UTF8.self).contains("https://github.com/searxng/searxng"))
        for path in ["/brand/icon.svg", "/brand/icon-192.png", "/brand/icon-512.png", "/favicon.ico"] { #expect(await get(path, []).status == 200) }
    }
}
