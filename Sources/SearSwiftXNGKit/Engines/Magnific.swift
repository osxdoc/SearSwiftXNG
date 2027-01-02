import Foundation

/// Magnific answers automated searches with an arithmetic challenge and a verification cookie.
enum Magnific {
    private static let base = "https://www.magnific.com"
    private static let cookieKey = "magnific ak_bmsc"

    static let search: EngineSearch = { request in
        let args = formEncode(["term": request.query, "filters[ai-generated][excluded]": "1", "page": String(request.pageno), "locale": "en", "filters[license]": "free"])
        let url = base + "/api/regular/search?" + args
        let cookie = await EngineCache.shared.get(cookieKey)
        var response = try await fetch(url, request, cookie: cookie)
        if response.type.hasPrefix("text/html") {
            let cookie = try await solveChallenge(response, request)
            response = try await fetch(url, request, cookie: cookie)
            if response.type.hasPrefix("text/html") { throw EngineError.captcha() }
        }
        return try EngineOutput(results: response.json()["items"].array.map { item in
            let preview = item["preview"]
            return imageResult(url: item["url"].text, title: item["name"].text, image: preview["url"].text, thumbnail: preview["url"].text,
                               resolution: "\(preview["width"].text)x\(preview["height"].text)")
        })
    }

    private static func fetch(_ url: String, _ request: EngineRequest, cookie: String?) async throws -> HTTPResult {
        let headers = ["Referer": base + "/search"]
        if let cookie {
            return try await request.http.get(url, headers: headers, cookies: ["ak_bmsc": cookie])
        }
        return try await request.http.get(url, headers: headers)
    }

    private static func solveChallenge(_ response: HTTPResult, _ request: EngineRequest) async throws -> String {
        guard let token = response.text.firstMatch(of: /"bm-verify"\s*:\s*"([^"]*)"/).map({ String($0.1) }),
              let doc = try? response.html(), let script = doc.first("//script")?.raw else { throw EngineError.captcha() }
        var sum: Int64 = 0
        var found = false
        for match in script.matches(of: /\d+/) {
            guard let number = Int64(match.0) else { throw EngineError.captcha() }
            let (next, overflow) = sum.addingReportingOverflow(number)
            guard !overflow else { throw EngineError.captcha() }
            sum = next
            found = true
        }
        guard found, let pow = Int(exactly: sum) else { throw EngineError.captcha() }
        let verify = try await request.http.send(base + "/_sec/verify?provider=interstitial", headers: ["Referer": base + "/search"],
                                                 cookies: response.cookies, json: ["bm-verify": .string(token), "pow": .int(pow)],
                                                 limit: 1 << 20, followRedirects: false)
        guard (200..<400).contains(verify.status), let cookie = verify.cookies.first(where: { $0.name == "ak_bmsc" }) else {
            throw EngineError.captcha()
        }
        await EngineCache.shared.set(cookieKey, cookie.value, seconds: 7200)
        return cookie.value
    }
}
