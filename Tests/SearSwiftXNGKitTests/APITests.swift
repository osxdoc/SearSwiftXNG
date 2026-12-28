import Foundation
import Testing
// not @testable: apps only see the public interface
import SearSwiftXNGKit

struct APITests {
    @Test func answersWithoutNetwork() async throws {
        let response = try await SearXNG.search(.init("avg 1 2 3"))
        #expect(response.answers.map(\.answer) == ["[en] avg(1, 2, 3) = 2"])
        #expect(response.results.isEmpty && response.next == nil)
    }

    @Test func redirectsExternalBangs() async throws {
        #expect(try await SearXNG.search(.init("!!g cats")).redirect == "https://www.google.com/search?q=cats")
    }

    @Test func rejectsInvalidQueries() async {
        await #expect(throws: ParameterError.self) { try await SearXNG.search(.init("")) }
        await #expect(throws: ParameterError.self) { try await SearXNG.search(.init("a", page: 0)) }
        await #expect(throws: ParameterError.self) { try await SearXNG.search(.init("a", language: "klingon")) }
    }

    @Test func listsCategoriesAndEngines() {
        #expect(SearXNG.categories.contains("images") && SearXNG.engines.contains("wikipedia"))
    }

    @Test func servesPagesAndReportsUsedPort() async throws {
        let port = freePort()
        let server = try await SearchServer.start(port: port)
        let (data, _) = try await URLSession.shared.data(from: server.url.appending(path: "config"))
        #expect(JSON(data: data)?["engines"].array.isEmpty == false)
        await #expect(throws: (any Error).self) { try await SearchServer.start(port: port) }
        server.stop()
        // the port is free again
        try await SearchServer.start(port: port).stop()
    }
}

/// Random, because tests for macOS and the simulator share the ports of the Mac.
func freePort() -> UInt16 { .random(in: 20000...48000) }
