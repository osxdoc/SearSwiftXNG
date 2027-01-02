import CryptoKit
import Foundation

let generalEngines: [Engine] = [
    Engine(name: "duckduckgo", shortcut: "ddg", categories: ["general", "web"], website: "https://lite.duckduckgo.com/lite/",
           paging: true, timeRange: true, safesearch: true, languages: true, network: "duckduckgo", search: DuckDuckGo.web),
    Engine(name: "startpage", shortcut: "sp", categories: ["general", "web"], website: "https://startpage.com",
           paging: true, maxPage: 18, timeRange: true, safesearch: true, languages: true, network: "startpage") { try await Startpage.search("web", $0) },
    Engine(name: "bing", shortcut: "bi", categories: ["general", "web"], website: "https://www.bing.com",
           safesearch: true, languages: true, disabled: true, network: "bing", search: Bing.web),
    Engine(name: "wikipedia", shortcut: "wp", categories: ["general"], website: "https://www.wikipedia.org/", languages: true, search: Wikipedia.search),
    Engine(name: "wikidata", shortcut: "wd", categories: ["general"], website: "https://wikidata.org/", languages: true, weight: 2, search: Wikidata.search),
    Engine(name: "currency", shortcut: "cc", categories: ["currency", "general"], website: "https://duckduckgo.com/", weight: 100,
           accepts: { Currency.parse($0) != nil }, search: Currency.search),
    Engine(name: "mymemory translated", shortcut: "tl", categories: ["general", "translate"], website: "https://mymemory.translated.net/",
           timeout: 5, weight: 100, accepts: { MyMemory.parse($0) != nil }, search: MyMemory.search),
]

enum DuckDuckGo {
    static let traits = Traits("duckduckgo")
    static let web: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        guard request.query.count < 500 else { return EngineOutput() }
        let endpoint = "https://html.duckduckgo.com/html/"
        let region = traits.region(request.locale) ?? "wt-wt"
        let query = quoteBangs(request.query)
        let range = request.timeRange.map { String($0.prefix(1)) }
        var form = formEncode(["q": query, "b": request.pageno == 1 ? "" : nil])
        if request.pageno > 1 {
            // DuckDuckGo hands out a token with page 1 that all further pages need
            guard let vqd = await EngineCache.shared.get("vqd " + query) else { throw EngineError.parsing }
            let offset = 10 + (request.pageno - 2) * 15
            form += "&" + formEncode(["vqd": vqd, "nextParams": "", "api": "d.js", "o": "json", "v": "l", "dc": String(offset + 1), "s": String(offset)])
        }
        form += "&" + formEncode(["kl": region, "df": range])
        let response = try await request.http.get(endpoint, headers: ["Referer": endpoint], cookies: ["kl": region, "df": range ?? ""], form: form)
        let (output, vqd) = try parse(response.html())
        if let vqd { await EngineCache.shared.set("vqd " + query, vqd, seconds: 7200) }
        return output
    }

    static func parse(_ doc: HTMLDocument) throws(EngineError) -> (EngineOutput, vqd: String?) {
        guard doc.first("//form[@id='challenge-form']") == nil else { throw .captcha(suspend: 600) }
        var output = EngineOutput()
        for item in doc.nodes("//div[@id='links']/div[contains(@class, 'web-result')]") {
            guard let link = item.first(".//h2/a"), let url = item.first(".//h2/a/@href")?.raw else { continue }
            output.results.append(SearchResult(url: url, title: link.text, content: item.first(".//a[contains(@class, 'result__snippet')]")?.text ?? ""))
        }
        if let zero = doc.first("//div[@id='zero_click_abstract']"), let url = zero.first("./a/@href")?.raw, !zero.text.isEmpty,
           !["Your IP address is", "Your user agent:", "URL Decoded:"].contains(where: zero.text.contains) {
            output.answers.append(Answer(answer: zero.text, url: url))
        }
        return (output, doc.first("//input[@name='vqd']/@value")?.raw)
    }

    /// Bangs in the query would redirect us to another site.
    private static func quoteBangs(_ query: String) -> String {
        query.split(separator: " ").map { $0.hasPrefix("!") ? "'\($0)'" : String($0) }.joined(separator: " ")
    }

    /// Images, videos and news come as JSON from a different endpoint.
    static func extra(_ kind: String, path: String, _ parse: @escaping @Sendable (JSON) -> SearchResult?) -> @Sendable (EngineRequest) async throws -> EngineOutput {
        { request in
            guard request.query.count < 500 else { return EngineOutput() }
            let key = "vqd extra " + request.query
            var token = await EngineCache.shared.get(key)
            if token == nil {
                let page = try await request.http.get("https://duckduckgo.com/?" + formEncode(["q": request.query, "iar": "images", "t": "h_"]))
                token = page.text.between("vqd=\"", "\"").map(String.init)
                if let token { await EngineCache.shared.set(key, token, seconds: 7200) }
            }
            guard let token else { throw EngineError.captcha(suspend: 0) }
            let region = traits.region(request.locale) ?? "wt-wt"
            let safe = [0: "-2", 2: "1"][request.safesearch]
            let args = formEncode([
                "o": "json", "q": request.query, "u": "bing", "l": region, "bpia": "1", "vqd": token, "a": "h_", "ct": request.languageOrEnglish.uppercased(),
                "s": request.pageno > 1 ? String((request.pageno - 1) * 100) : nil, "p": safe,
            ])
            let json = try await request.http.get("https://duckduckgo.com/\(path).js?\(args)", headers: ["Accept": "*/*", "Referer": "https://duckduckgo.com/"],
                                                  cookies: ["ah": region, "l": region, "p": safe ?? "-1"]).json()
            return EngineOutput(results: json["results"].array.compactMap(parse))
        }
    }

    static let images = extra("images", path: "i") { item in
        imageResult(url: item["url"].text, title: item["title"].text, image: item["image"].text, thumbnail: item["thumbnail"].text,
                    resolution: "\(item["width"].text) x \(item["height"].text)", source: item["source"].text)
    }
    static let videos = extra("videos", path: "v") { item in
        var result = videoResult(url: item["content"].text, title: item["title"].text, content: item["description"].text,
                                 thumbnail: item["images"]["small"].string ?? item["images"]["medium"].text, length: item["duration"].text)
        result.metadata = item["uploader"].text
        return result
    }
    static let news = extra("news", path: "news") { item in
        var result = SearchResult(url: item["url"].text, title: item["title"].text, content: htmlToText(item["excerpt"].text))
        result.publishedDate = item["date"].double.map(Date.init(timeIntervalSince1970:))
        return result
    }
}

enum Startpage {
    static let traits = Traits("startpage")
    private static let base = "https://www.startpage.com"

    static func search(_ kind: String, _ request: EngineRequest) async throws -> EngineOutput {
        while true {
            let cached = await EngineCache.shared.get("startpage sc")
            let code: String
            if let cached {
                code = cached
            } else {
                let home = try await request.http.get(base + "/")
                try rejectChallenge(home)
                guard let fresh = try home.html().first("//form[@id='search']//input[@name='sc']/@value")?.raw else { throw EngineError.captcha() }
                code = fresh
                await EngineCache.shared.set("startpage sc", code)
            }
            do {
                return try await query(kind, request, code: code)
            } catch let error as EngineError {
                // the code may have expired. Without this the same one would fail again after every pause.
                switch error {
                case .accessDenied, .captcha, .anubis, .parsing: await EngineCache.shared.remove("startpage sc")
                default: break
                }
                // A cached code can expire between searches. Try once with a fresh one instead of failing the search.
                if cached != nil, case .accessDenied = error { continue }
                throw error
            }
        }
    }

    private static func query(_ kind: String, _ request: EngineRequest, code: String) async throws -> EngineOutput {
        let filter = ["none", "moderate", "heavy"][request.safesearch]
        let language = request.locale == "all" ? "english" : traits.language(request.locale)
        let region = request.locale == "all" ? "en_US" : traits.region(request.locale)
        let form = formEncode([
            "query": request.query, "cat": kind, "t": "device", "sc": code, "with_date": request.timeRange.map { String($0.prefix(1)) } ?? "",
            "abd": "1", "abe": "1", "qsr": "all", "qadf": filter, "language": language, "lui": language, "segment": "startpage.udog",
            "page": request.pageno > 1 ? String(request.pageno) : nil,
        ])
        let settings: KeyValuePairs<String, String?> = [
            // more keys than these, as SearXNG sends them, end on an "Access Denied" page
            "date_time": "world", "disable_family_filter": filter, "enable_post_method": "1", "lang_homepage": "s/device/en/", "num_of_results": "10",
            "language": language, "language_ui": language, "search_results_region": region,
        ]
        let cookie = settings.compactMap { key, value in value.map { "\(key)EEE\($0)" } }.joined(separator: "N1N")
        let response = try await request.http.get(base + "/sp/search", headers: ["Origin": base, "Referer": base + "/"], cookies: ["preferences": cookie], form: form)
        try rejectChallenge(response)
        return try parse(response.text, kind: kind)
    }

    private static func rejectChallenge(_ response: HTTPResult) throws(EngineError) {
        if response.url.path.hasPrefix("/sp/captcha") { throw .captcha() }
        if response.url.path.contains("/error-pages/") { throw .accessDenied }
    }

    static func parse(_ html: String, kind: String) throws(EngineError) -> EngineOutput {
        guard let raw = html.between("React.createElement(UIStartpage.AppSerp\(kind.capitalized), {", "}})"),
              let json = JSON(text: "{" + raw + "}}") else { throw .parsing }
        var output = EngineOutput()
        for group in json["render"]["presenter"]["regions"]["mainline"].array {
            for item in group["results"].array {
                switch group["display_type"].text {
                case "web-google":
                    let (content, date) = splitDate(htmlToText(item["description"].text))
                    var result = SearchResult(url: item["clickUrl"].text, title: htmlToText(item["title"].text), content: content)
                    result.publishedDate = date
                    output.results.append(result)
                case let type where type.hasPrefix("news-"):
                    // private use characters mark the search terms
                    let clean = { (s: String) in htmlToText(String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.properties.generalCategory != .privateUse }))) }
                    var result = SearchResult(url: item["clickUrl"].text, title: clean(item["title"].text), content: clean(item["description"].text))
                    result.publishedDate = item["date"].double.map { Date(timeIntervalSince1970: $0 / 1000) } ?? parseDate(item["date"].string)
                    if let thumbnail = item["thumbnailUrl"].string { result.thumbnail = base + thumbnail }
                    output.results.append(result)
                case let type where type.contains("images"):
                    guard let url = item["altClickUrl"].string else { continue }
                    let format = item["format"].text.uppercased()
                    output.results.append(imageResult(
                        url: url, title: htmlToText(item["title"].text), image: item["rawImageUrl"].text,
                        thumbnail: item["thumbnailUrl"].string.map { base + $0 } ?? "",
                        resolution: item["width"].isNull ? "" : "\(item["width"].text)x\(item["height"].text)", format: format == "UNKNOWN" ? "" : format))
                default: continue
                }
            }
        }
        return output
    }

    /// Descriptions may start with a date: `2 Sep 2014 ... ` or `5 days ago ... `
    private static func splitDate(_ content: String) -> (String, Date?) {
        if let m = content.prefixMatch(of: #/(\d{1,2} [A-Z][a-z]{2} \d{4}) \.\.\. /#) { return (String(content[m.range.upperBound...]), parseDate(String(m.1))) }
        if let m = content.prefixMatch(of: #/(\d+) days? ago \.\.\. /#) {
            return (String(content[m.range.upperBound...]), Calendar.current.date(byAdding: .day, value: -(Int(m.1) ?? 0), to: .now))
        }
        return (content, nil)
    }
}

enum Wikipedia {
    static let traits = Traits("wikipedia")

    static func site(_ locale: String) -> (language: String, host: String) {
        let tag = traits.regions[locale] ?? traits.language(locale) ?? "en"
        return (tag, traits.custom["wiki_netloc"][tag].string ?? "en.wikipedia.org")
    }

    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let title = request.query == request.query.lowercased() ? request.query.capitalized : request.query
        let url = "https://\(site(request.locale).host)/api/rest_v1/page/summary/\(title.percentEncoded)"
        let response = try await request.http.get(url, headers: ["User-Agent": HTTPClient.honest], allow: [400, 404])
        guard response.status < 400 else { return EngineOutput() }
        return try parse(response.json())
    }

    static func parse(_ json: JSON) throws(EngineError) -> EngineOutput {
        guard let link = json["content_urls"]["desktop"]["page"].string else { throw .parsing }
        let title = htmlToText(json["titles"]["display"].string ?? json["title"].text)
        guard json["type"].text == "standard" else {
            return EngineOutput(results: [SearchResult(url: link, title: title, content: json["description"].text)])
        }
        return EngineOutput(infoboxes: [Infobox(title: title, id: link, content: json["extract"].text, imgSrc: json["thumbnail"]["source"].text,
                                                urls: [.init(title: "Wikipedia", url: link)])])
    }
}

/// `10 usd to eur`
enum Currency {
    struct Conversion: Equatable { var amount: Double, from: String, to: String }
    private static let data = Assets.json("currencies.json")

    static func parse(_ query: String) -> Conversion? {
        guard let m = match(#".*?([\d.,]*\d) ([^.0-9]+) (?:in|to) ([^.0-9]+)"#, query), let amount = m[1].flatMap(parseNumber),
              let from = m[2].flatMap(code), let to = m[3].flatMap(code) else { return nil }
        return Conversion(amount: amount, from: from, to: to)
    }

    private static func code(_ name: String) -> String? {
        let name = name == "$" ? "$ us" : name
        if !data["iso4217"][name].isNull { return name }
        let normal = name.lowercased().replacing("-", with: " ").collapsed.decomposedStringWithCompatibilityMapping
        return data["names"][normal].string ?? (data["iso4217"][name.uppercased()].isNull ? nil : name.uppercased())
    }

    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        guard let c = parse(request.query) else { return EngineOutput() }
        let response = try await request.http.get("https://duckduckgo.com/js/spice/currency/1/\(c.from.percentEncoded)/\(c.to.percentEncoded)")
        return parseResponse(response.text, c)
    }

    static func parseResponse(_ text: String, _ c: Conversion) -> EngineOutput {
        // JSONP: ddg_spice_currency( {...} );
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), let rate = JSON(text: text[start...end])?["to"][0]["mid"].double else {
            return EngineOutput()
        }
        let names = data["iso4217"]
        let answer = "\(c.amount) \(c.from) = \(c.amount * rate) \(c.to) (1 \(names[c.from].string ?? c.from) : \(rate) \(names[c.to].string ?? c.to))"
        return EngineOutput(answers: [Answer(answer: answer, url: "https://duckduckgo.com/?q=\(c.from)+to+\(c.to)")])
    }
}

/// `en-de house`
enum MyMemory {
    static func parse(_ query: String) -> (from: String, to: String, text: String)? {
        guard let m = match(#".*?([a-z]+)-([a-z]+) (.+)$"#, query), let from = m[1].flatMap(language), let to = m[2].flatMap(language), let text = m[3] else { return nil }
        return (from, to, text)
    }

    private static func language(_ name: String) -> String? {
        let name = name.lowercased()
        return SearchLocale.all.first { name.count == 2 ? $0.tag.prefix { $0 != "-" } == name : $0.name.lowercased() == name || $0.english.lowercased() == name }
            .map { String($0.tag.prefix { $0 != "-" }) }
    }

    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        guard let (from, to, text) = parse(request.query) else { return EngineOutput() }
        let json = try await request.http.get("https://api.mymemory.translated.net/get?" + formEncode(["q": text, "langpair": "\(from)|\(to)"])).json()
        guard let translation = json["responseData"]["translatedText"].string.map(htmlToText) else { return EngineOutput() }
        var examples: [String] = []
        for match in json["matches"].array {
            let other = htmlToText(match["translation"].text), example = htmlToText(match["segment"].text) + " : " + other
            if other != translation, !examples.contains(example) { examples.append(example) }
        }
        let link = "https://mymemory.translated.net/search.php?" + formEncode(["q": text, "lang": "en", "sl": from, "tl": to])
        return EngineOutput(answers: [translations([["text": .string(translation), "examples": .strings(examples)]], url: link)])
    }

    static func translations(_ items: [JSON], url: String) -> Answer {
        Answer(answer: items.first?["text"].text ?? "", url: url, template: "answer/translations.html", extra: ["translations": .array(items)])
    }
}
