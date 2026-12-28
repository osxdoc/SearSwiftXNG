import Foundation

let mediaEngines: [Engine] = [
    Engine(name: "bing images", shortcut: "bii", categories: ["images", "web"], website: "https://www.bing.com/images",
           paging: true, timeRange: true, safesearch: true, languages: true, network: "bing", search: Bing.images),
    Engine(name: "duckduckgo images", shortcut: "ddi", categories: ["images"], website: "https://duckduckgo.com/",
           paging: true, safesearch: true, languages: true, network: "duckduckgo", search: DuckDuckGo.images),
    Engine(name: "startpage images", shortcut: "spi", categories: ["images", "web"], website: "https://startpage.com",
           paging: true, maxPage: 18, timeRange: true, safesearch: true, languages: true, network: "startpage") { try await Startpage.search("images", $0) },
    Engine(name: "wikicommons.images", shortcut: "wci", categories: ["images"], website: "https://commons.wikimedia.org/",
           paging: true, network: "wikicommons", search: Commons.search("bitmap|drawing")),
    Engine(name: "pinterest", shortcut: "pin", categories: ["images"], website: "https://www.pinterest.com/", paging: true, search: Pinterest.search),

    Engine(name: "youtube", shortcut: "yt", categories: ["videos", "music"], website: "https://www.youtube.com/", paging: true, timeRange: true, search: YouTube.search),
    Engine(name: "dailymotion", shortcut: "dm", categories: ["videos"], website: "https://www.dailymotion.com",
           paging: true, timeRange: true, safesearch: true, languages: true, search: Dailymotion.search),
    Engine(name: "sepiasearch", shortcut: "sep", categories: ["videos"], website: "https://sepiasearch.org",
           paging: true, timeRange: true, safesearch: true, languages: true, search: SepiaSearch.search("https://sepiasearch.org")),
    Engine(name: "bing videos", shortcut: "biv", categories: ["videos", "web"], website: "https://www.bing.com/videos",
           paging: true, timeRange: true, safesearch: true, languages: true, network: "bing", search: Bing.videos),
    Engine(name: "duckduckgo videos", shortcut: "ddv", categories: ["videos"], website: "https://duckduckgo.com/",
           paging: true, safesearch: true, languages: true, network: "duckduckgo", search: DuckDuckGo.videos),
    Engine(name: "wikicommons.videos", shortcut: "wcv", categories: ["videos"], website: "https://commons.wikimedia.org/",
           paging: true, network: "wikicommons", search: Commons.search("video")),

    Engine(name: "mixcloud", shortcut: "mc", categories: ["music"], website: "https://www.mixcloud.com/", paging: true, search: Mixcloud.search),
    Engine(name: "radio browser", shortcut: "rb", categories: ["music", "radio"], website: "https://www.radio-browser.info/", paging: true, languages: true, search: RadioBrowser.search),
    Engine(name: "wikicommons.audio", shortcut: "wca", categories: ["music"], website: "https://commons.wikimedia.org/",
           paging: true, network: "wikicommons", search: Commons.search("audio")),
]

enum Bing {
    static let traits = Traits("bing")
    private static let minutes = ["day": 1440, "week": 10080, "month": 44640, "year": 525_600]
    private static let safe = ["off", "moderate", "strict"]

    private static func get(_ path: String, _ args: String, _ request: EngineRequest) async throws -> HTMLDocument {
        let region = traits.region(request.locale).flatMap { $0 == "clear" ? nil : $0 } ?? ""
        let parts = region.split(separator: "-").map(String.init)
        // the web search returns junk or nothing with these countries
        let country = parts.count > 1 && !(path == "search" && ["us", "cn", "ru"].contains(parts[1])) ? parts[1] : nil
        let locale = parts.isEmpty ? "" : "&" + formEncode(["setlang": parts[0], "cc": country])
        return try await request.http.get("https://www.bing.com/\(path)?\(args)\(locale)&adlt=\(safe[request.safesearch])").html()
    }

    static let web: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        parseWeb(try await get("search", formEncode(["q": request.query]), request))
    }

    static func parseWeb(_ doc: HTMLDocument) -> EngineOutput {
        EngineOutput(results: doc.nodes("//ol[@id='b_results']/li[contains(@class, 'b_algo')]").compactMap { item in
            guard let link = item.first(".//h2/a"), let href = item.first(".//h2/a/@href")?.raw, !link.text.isEmpty else { return nil }
            let content = item.nodes(".//p//text()[not(ancestor::span[@class='algoSlug_icon'])]").map(\.raw).joined()
            return SearchResult(url: unwrap(href), title: link.text, content: content)
        })
    }

    /// Links go through bing.com/ck/a?...&u=a1<base64url of the target>
    static func unwrap(_ href: String) -> String {
        guard href.hasPrefix("https://www.bing.com/ck/a?"), let u = formDecode(ParsedURL(href).query).first(where: { $0.0 == "u" })?.1, u.hasPrefix("a1") else { return href }
        var encoded = String(u.dropFirst(2)).replacing("-", with: "+").replacing("_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        return Data(base64Encoded: encoded).map { String(decoding: $0, as: UTF8.self) } ?? href
    }

    static let images: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        parseImages(try await get("images/async", formEncode([
            "q": request.query, "async": "1", "first": String((request.pageno - 1) * 35 + 1), "count": "35",
            "qft": request.timeRange.flatMap { minutes[$0] }.map { "filterui:age-lt\($0)" },
        ]), request))
    }

    static func parseImages(_ doc: HTMLDocument) -> EngineOutput {
        EngineOutput(results: doc.nodes("//ul[contains(@class, 'dgControl_list')]/li").compactMap { item in
            guard let meta = item.first(".//a[@class='iusc']/@m").flatMap({ JSON(text: $0.raw) }), let page = meta["purl"].string else { return nil }
            let info = item.text(".//div[@class='imgpt']/div/span").components(separatedBy: " · ")
            let title = item.text(".//div[@class='infnmpt']//a").nonEmpty ?? item.first(".//div[@class='infnmpt']//a/@title")?.text ?? meta["t"].text
            return imageResult(url: page, title: title, image: meta["murl"].text, thumbnail: meta["turl"].text, content: meta["desc"].text,
                               resolution: info[0], format: info.count > 1 ? info[1] : "", source: item.text(".//div[@class='imgpt']//div[@class='lnkw']//a"))
        })
    }

    static let videos: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let age = request.timeRange.flatMap { minutes[$0] }.map { " filterui:videoage-lt\($0)" }
        return parseVideos(try await get("videos/asyncv2", formEncode([
            "q": request.query, "async": "content", "first": String((request.pageno - 1) * 35 + 1), "count": "35", "form": age == nil ? nil : "VRFLTR", "qft": age,
        ]), request))
    }

    static func parseVideos(_ doc: HTMLDocument) -> EngineOutput {
        EngineOutput(results: doc.nodes("//div[contains(@id, 'mc_vtvc_video')]").compactMap { item in
            guard let meta = item.first(".//div[@class='vrhdata']/@vrhm").flatMap({ JSON(text: $0.raw) }), let url = meta["murl"].string else { return nil }
            let info = item.nodes(".//div[@class='mc_vtvc_meta_block']//span/text()").map(\.text).joined(separator: " - ")
            return videoResult(url: url, title: meta["vt"].text, content: info,
                               thumbnail: item.first(".//img[starts-with(@class, 'rms')]/@data-src-hq")?.raw ?? "", length: meta["du"].text)
        })
    }

    static let news: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let interval = request.timeRange.map { ["day": "4", "week": "7"][$0] ?? "9" }.map { "interval=\"\($0)\"" }
        return parseNews(try await get("news/infinitescrollajax", formEncode([
            "q": request.query, "InfiniteScroll": "1", "first": String((request.pageno - 1) * 10 + 1), "SFX": String(request.pageno - 1), "form": "PTFTNR", "qft": interval,
        ]), request))
    }

    static func parseNews(_ doc: HTMLDocument) -> EngineOutput {
        EngineOutput(results: doc.nodes("//div[contains(@class, 'newsitem')]").compactMap { item in
            guard let link = item.first(".//a[@class='title']"), let url = link.first("./@href")?.raw else { return nil }
            var result = SearchResult(url: url, title: link.text, content: item.text(".//div[@class='snippet']"))
            let age = item.first(".//div[contains(@class, 'source')]//span[@aria-label]/@aria-label")?.text
            result.metadata = [age, link.first("./@data-author")?.text].compactMap { $0?.nonEmpty }.joined(separator: " | ")
            if let image = item.first(".//a[@class='imagelink']//img/@src")?.raw {
                result.thumbnail = image.hasPrefix("https://") ? image : image.hasPrefix("//") ? "https:" + image : "https://www.bing.com/" + image.drop { $0 == "/" }
            }
            return result
        })
    }
}

enum Commons {
    static func search(_ filetype: String) -> @Sendable (EngineRequest) async throws -> EngineOutput {
        { request in
            let args = formEncode([
                "format": "json", "uselang": request.languageOrEnglish, "action": "query", "prop": "info|imageinfo", "generator": "search", "gsrnamespace": "6",
                "gsrprop": "snippet", "gsrlimit": "10", "gsroffset": String((request.pageno - 1) * 10), "gsrsearch": "filetype:\(filetype) \(request.query)",
                "iiprop": "url|size|mime", "iiurlheight": "180",
            ])
            let json = try await request.http.get("https://commons.wikimedia.org/w/api.php?" + args, headers: ["User-Agent": HTTPClient.honest]).json()
            if !json["error"].isNull { throw EngineError.api }
            return parse(json, filetype: filetype)
        }
    }

    static func parse(_ json: JSON, filetype: String) -> EngineOutput {
        let pages = json["query"]["pages"].object.values.sorted { ($0["index"].int ?? 0) < ($1["index"].int ?? 0) }
        return EngineOutput(results: pages.compactMap { page in
            let info = page["imageinfo"][0]
            guard let url = info["descriptionurl"].string, let media = info["url"].string else { return nil }
            let name = page["title"].text.replacing("File:", with: "")
            let title = name.lastIndex(of: ".").map { String(name[..<$0]) } ?? name
            let content = htmlToText(page["snippet"].text), size = info["size"].double.map(humanizeBytes) ?? "", thumbnail = info["thumburl"].text
            let length = durationText(info["duration"].double)
            switch filetype {
            case "bitmap|drawing":
                return imageResult(url: url, title: title, image: media, thumbnail: thumbnail, content: content,
                                   resolution: "\(info["width"].text) x \(info["height"].text)", format: info["mime"].text, filesize: size)
            case "video": return videoResult(url: url, title: title, content: content, iframe: media, thumbnail: thumbnail, length: length)
            case "audio":
                var result = SearchResult(url: url, title: title, content: content)
                result.audioSrc = media
                result.length = length
                return result
            default:
                var result = SearchResult(url: url, title: title, content: content, template: "file.html")
                let mime = info["mime"].text.split(separator: "/").map(String.init)
                result.thumbnail = thumbnail
                result.extra = ["size": .string(size), "mimetype": info["mime"], "filename": .string((ParsedURL(media).path as NSString).lastPathComponent.percentDecoded),
                                "embedded": .string(media), "mtype": .string(mime.first ?? ""), "subtype": .string(mime.last ?? "")]
                return result
            }
        })
    }
}

enum Pinterest {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let options: JSON = ["options": ["query": .string(request.query), "bookmarks": [.string(request.engineData["bookmark"] ?? "")]], "context": [:]]
        return parse(try await request.http.get("https://www.pinterest.com/resource/BaseSearchResource/get/?" + formEncode(["data": options.serialized]), headers: [
            "X-Requested-With": "XMLHttpRequest", "X-Pinterest-AppState": "active", "X-Pinterest-Source-Url": "/ideas/", "X-Pinterest-PWS-Handler": "www/ideas.js",
        ]).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        let response = json["resource_response"]
        var output = EngineOutput(results: response["data"]["results"].array.compactMap { item in
            let image = item["images"]["orig"], summary = item["rich_summary"]
            guard item["type"].text != "story", let source = image["url"].string else { return nil }
            var title = item["title"].string ?? item["grid_title"].text
            if title.count < 5 { title = item["pin_join"]["visual_annotation"][0].string ?? item["name"].string ?? item["auto_alt_text"].text }
            return imageResult(url: item["link"].string ?? "https://www.pinterest.com/pin/\(item["id"].text)/", title: title, image: source,
                               thumbnail: item["images"]["236x"]["url"].text, content: summary["display_description"].text,
                               resolution: "\(image["width"].text)x\(image["height"].text)", source: summary["site_name"].text,
                               author: "\(item["pinner"]["full_name"].text) (\(item["pinner"]["username"].text))")
        })
        if let bookmark = response["bookmark"].string { output.engineData = ["bookmark": bookmark] }
        return output
    }
}

enum YouTube {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        if let token = request.engineData["next_page_token"] {
            return parse(try await request.http.get("https://www.youtube.com/youtubei/v1/search?prettyPrint=false", json: [
                "context": ["client": ["clientName": "WEB", "clientVersion": "2.20260101.00.00"]], "continuation": .string(token),
            ]).json())
        }
        let range = request.timeRange.flatMap { ["day": "Ag", "week": "Aw", "month": "BA", "year": "BQ"][$0] }.map { "&sp=EgII\($0)%253D%253D" } ?? ""
        let page = try await request.http.get("https://www.youtube.com/results?search_query=\(request.query.percentEncoded)\(range)", cookies: ["CONSENT": "YES+"])
        guard let data = page.text.between("ytInitialData = ", ";</script>"), let json = JSON(text: data) else { throw EngineError.parsing }
        return parse(json)
    }

    /// First page and continuations differ in their wrapping only.
    static func parse(_ json: JSON) -> EngineOutput {
        let first = json["contents"]["twoColumnSearchResultsRenderer"]["primaryContents"]["sectionListRenderer"]["contents"].array
        let next = json["onResponseReceivedCommands"].array.flatMap { $0["appendContinuationItemsAction"]["continuationItems"].array }
        var output = EngineOutput()
        for section in first + next {
            if let token = section["continuationItemRenderer"]["continuationEndpoint"]["continuationCommand"]["token"].string { output.engineData["next_page_token"] = token }
            for item in section["itemSectionRenderer"]["contents"].array {
                let video = item["videoRenderer"]
                guard let id = video["videoId"].string else { continue }
                var result = videoResult(url: "https://www.youtube.com/watch?v=\(id)", title: text(video["title"]),
                                         content: video["descriptionSnippet"].isNull ? text(video["detailedMetadataSnippets"][0]["snippetText"]) : text(video["descriptionSnippet"]),
                                         iframe: "https://www.youtube-nocookie.com/embed/\(id)", thumbnail: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg", length: text(video["lengthText"]))
                result.author = text(video["ownerText"])
                output.results.append(result)
            }
        }
        return output
    }

    private static func text(_ element: JSON) -> String { element["simpleText"].string ?? element["runs"].array.map { value in if case .string(let s) = value["text"] { s } else { "" } }.joined() }
}

enum Dailymotion {
    static let traits = Traits("dailymotion")
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let days = request.timeRange.flatMap { ["day": 1, "week": 7, "month": 31, "year": 365][$0] }
        let region = request.locale.contains("-") ? traits.region(request.locale) : nil
        let args = formEncode([
            "search": request.query, "family_filter": request.safesearch > 0 ? "true" : "false", "is_created_for_kids": request.safesearch > 0 ? "true" : nil,
            "thumbnail_ratio": "original", "languages": traits.language(request.locale) ?? "en", "page": String(request.pageno), "password_protected": "false",
            "private": "false", "sort": "relevance", "limit": "10", "fields": "allow_embed,description,title,created_time,duration,url,thumbnail_360_url,id",
            "localization": region, "country": region?.split(separator: "_").last.map(String.init),
            "created_after": days.map { String(Int(Date.now.timeIntervalSince1970) - $0 * 86400) },
        ])
        return parse(try await request.http.get("https://api.dailymotion.com/videos?" + args).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["list"].array.compactMap { item in
            guard let url = item["url"].string else { return nil }
            let content = htmlToText(item["description"].text)
            var result = videoResult(url: url, title: item["title"].text, content: content.count > 300 ? content.prefix(300) + "..." : content,
                                     iframe: item["allow_embed"].isTrue ? "https://www.dailymotion.com/embed/video/\(item["id"].text)" : "",
                                     thumbnail: item["thumbnail_360_url"].text.replacing("http://", with: "https://"), length: durationText(item["duration"].double))
            result.publishedDate = item["created_time"].double.map(Date.init(timeIntervalSince1970:))
            return result
        })
    }
}

/// PeerTube's search API, which SepiaSearch has too.
enum SepiaSearch {
    static let traits = Traits("sepiasearch")
    static func search(_ base: String, languages: Bool = true) -> EngineSearch { { request in
        var args = formEncode(["search": request.query, "start": String((request.pageno - 1) * 10), "count": "10", "sort": "-match", "nsfw": request.safesearch == 0 ? "both" : "false"])
        if languages, let language = traits.language(request.locale) { args += "&languageOneOf[]=\(language)&boostLanguages[]=\(language)" }
        if let range = request.timeRange {
            let days = ["day": 0, "week": 7, "month": 30, "year": 365][range] ?? 0
            args += "&startDate=" + formatDate(.now.addingTimeInterval(Double(-days) * 86400), "yyyy-MM-dd")
        }
        return parse(try await request.http.get(base + "/api/v1/search/videos?" + args).json(), base)
    } }

    static func parse(_ json: JSON, _ base: String) -> EngineOutput {
        EngineOutput(results: json["data"].array.compactMap { item in
            guard let url = item["url"].string else { return nil }
            // PeerTube servers only have paths, they show the videos of other servers too
            let link = { (name: String) in item[name + "Url"].string ?? item[name + "Path"].string.map { base + $0 } }
            let channel = item["channel"]
            var result = videoResult(url: url, title: item["name"].text, content: htmlToText(item["description"].text), iframe: link("embed") ?? "",
                                     thumbnail: link("thumbnail") ?? link("preview") ?? "", length: durationText(item["duration"].double))
            result.author = item["account"]["displayName"].text
            result.views = item["views"].double.map(humanizeNumber) ?? ""
            result.publishedDate = parseDate(item["publishedAt"].string)
            result.metadata = [channel["displayName"].text, "\(channel["name"].text)@\(channel["host"].text)", item["tags"].array.map(\.text).joined(separator: ", ")]
                .filter { !$0.isEmpty }.joined(separator: " | ")
            return result
        })
    }
}

enum Mixcloud {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let args = formEncode(["q": request.query, "type": "cloudcast", "limit": "10", "offset": String((request.pageno - 1) * 10)])
        return parse(try await request.http.get("https://api.mixcloud.com/search/?" + args).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["data"].array.compactMap { item in
            guard let url = item["url"].string else { return nil }
            var result = SearchResult(url: url, title: item["name"].text, content: item["user"]["name"].text)
            result.iframeSrc = "https://www.mixcloud.com/widget/iframe/?feed=" + url.percentEncoded
            result.thumbnail = item["pictures"]["medium"].text
            result.publishedDate = parseDate(item["created_time"].string)
            return result
        })
    }
}

enum RadioBrowser {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let args = formEncode([
            "name": request.query, "order": "votes", "offset": String((request.pageno - 1) * 10), "limit": "10", "hidebroken": "true", "reverse": "true",
        ])
        return parse(try await request.http.get("https://all.api.radio-browser.info/json/stations/search?" + args, headers: ["User-Agent": HTTPClient.honest]).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json.array.compactMap { item in
            guard let url = item["homepage"].string ?? item["url_resolved"].string else { return nil }
            let tags = item["tags"].text.split(separator: ",").joined(separator: ", ")
            var result = SearchResult(url: url, title: item["name"].text,
                                      content: [tags, item["state"].text, item["country"].text].filter { !$0.isEmpty }.joined(separator: " | "))
            var metadata = item["codec"].string.flatMap { $0.lowercased() == "unknown" ? nil : ["\($0) radio"] } ?? []
            for (label, key) in [("bitrate", "bitrate"), ("votes", "votes"), ("clicks", "clickcount")] {
                if let value = item[key].int, value > 0 { metadata.append("\(label) \(value)") }
            }
            result.metadata = metadata.joined(separator: " | ")
            result.thumbnail = item["favicon"].text.replacing("http://", with: "https://")
            result.iframeSrc = item["url_resolved"].text.replacing("http://", with: "https://")
            return result
        })
    }
}
