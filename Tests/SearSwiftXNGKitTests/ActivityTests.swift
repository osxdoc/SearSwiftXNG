import Foundation
import Synchronization
import Testing
@testable import SearSwiftXNGKit

struct ActivityTests {
    private func activity(_ userAgent: String = "", client: String = "127.0.0.1") -> SearchActivity { SearchActivity(client: client, userAgent: userAgent, format: "json", query: "q") }

    @Test func namesPrograms() {
        let safari = "Mozilla/5.0 (Macintosh) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        let chrome = "Mozilla/5.0 (Macintosh) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0 Safari/537.36"
        #expect(["curl/8.7.1", safari, chrome, chrome + " Edg/140.0", "Mozilla/5.0 (Macintosh) AppleWebKit/605.1.15 (KHTML, like Gecko)", ""].map { activity($0).program }
            == ["curl", "Safari", "Chrome", "Edge", "Web view", "Unknown program"])
        #expect(activity(client: "::1").isLocal && activity(client: "::ffff:127.0.0.1").isLocal && !activity(client: "192.0.2.7").isLocal)
    }

    @Test func followsEngines() {
        var search = activity()
        search.add(.asking(["a", "b", "c"]))
        search.add(.answered("a", .success(EngineOutput(results: [SearchResult(url: "https://a.org", title: "A")]), 1, cached: true)))
        search.add(.answered("b", .failure(.timeout)))
        #expect(search.engines.map(\.state) == [.answered(results: 1, cached: true), .failed("timeout"), .asking] && search.finished == nil)
        search.finish()
        #expect(search.finished != nil)
    }

    /// A calculation needs no search engine, so this works offline.
    @Test func serverReportsSearches() async throws {
        let seen = Mutex<[SearchActivity]>([])
        let routes = Routes { search in seen.withLock { $0.append(search) } }
        for (path, query) in [("/search", [("q", "avg 1 2 3"), ("format", "json")]), ("/search", [("q", "")]), ("/preferences", [])] {
            _ = await routes.respond(to: HTTPRequest(method: "GET", path: path, query: query, headers: ["host": "127.0.0.1:8888", "user-agent": "curl/8"], body: Data(), client: "192.0.2.7"))
        }
        let all = seen.withLock { $0 }
        #expect(all.count == 2 && all[0].id == all[1].id && all[0].finished == nil && all[1].finished != nil)
        #expect(all[0].query == "avg 1 2 3" && all[0].format == "json" && all[0].program == "curl" && all[0].client == "192.0.2.7")
    }
}
