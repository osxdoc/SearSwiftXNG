import Foundation

let fileAndSocialEngines: [Engine] = [
    Engine(name: "wikicommons.files", shortcut: "wcf", categories: ["files"], website: "https://commons.wikimedia.org/", paging: true, network: "wikicommons",
           search: Commons.search("multimedia|office|archive|3d")),
    Engine(name: "piratebay", shortcut: "tpb", categories: ["files"], website: "https://thepiratebay.org", search: PirateBay.search),
    Engine(name: "bt4g", shortcut: "bt4g", categories: ["files"], website: "https://bt4gprx.com", paging: true, timeRange: true, search: BT4G.search),

    Engine(name: "lemmy communities", shortcut: "leco", categories: ["social media"], website: "https://lemmy.ml/", paging: true, network: "lemmy", search: Lemmy.search("Communities")),
    Engine(name: "lemmy users", shortcut: "leus", categories: ["social media"], website: "https://lemmy.ml/", paging: true, network: "lemmy", search: Lemmy.search("Users")),
    Engine(name: "lemmy posts", shortcut: "lepo", categories: ["social media"], website: "https://lemmy.ml/", paging: true, network: "lemmy", search: Lemmy.search("Posts")),
    Engine(name: "lemmy comments", shortcut: "lecom", categories: ["social media"], website: "https://lemmy.ml/", paging: true, network: "lemmy", search: Lemmy.search("Comments")),
    Engine(name: "mastodon users", shortcut: "mau", categories: ["social media"], website: "https://joinmastodon.org/", network: "mastodon", search: Mastodon.search("accounts")),
    Engine(name: "mastodon hashtags", shortcut: "mah", categories: ["social media"], website: "https://joinmastodon.org/", network: "mastodon", search: Mastodon.search("hashtags")),
    Engine(name: "tootfinder", shortcut: "toot", categories: ["social media"], website: "https://www.tootfinder.ch", search: Tootfinder.search),
]

enum PirateBay {
    private static let trackers = [
        "udp://tracker.coppersurfer.tk:6969/announce", "udp://9.rarbg.to:2920/announce", "udp://tracker.opentrackr.org:1337", "udp://tracker.internetwarriors.net:1337/announce",
        "udp://tracker.leechers-paradise.org:6969/announce", "udp://tracker.pirateparty.gr:6969/announce", "udp://tracker.cyberia.is:6969/announce",
    ]

    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        parse(try await request.http.get("https://apibay.org/q.php?" + formEncode(["q": request.query, "cat": "0"])).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        let items = json.array.filter { $0["id"].text != "0" }.sorted { ($0["seeders"].int ?? 0) > ($1["seeders"].int ?? 0) }
        return EngineOutput(results: items.map { item in
            let magnet = "magnet:?xt=urn:btih:\(item["info_hash"].text)&dn=\(item["name"].text.percentEncoded)" + trackers.map { "&tr=" + $0.percentEncoded }.joined()
            return torrentResult(url: "https://thepiratebay.org/description.php?id=\(item["id"].text)", title: item["name"].text, magnet: magnet, seed: item["seeders"].text,
                                 leech: item["leechers"].text, filesize: item["size"].double.map(humanizeBytes) ?? "", date: item["added"].double.map(Date.init(timeIntervalSince1970:)))
        })
    }
}

enum BT4G {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let args = "q=\(request.query.percentEncoded)&orderby=\(request.timeRange == nil ? "relevance" : "time")&category=all&p=\(request.pageno)&page=rss"
        return try parse(await request.http.get("https://bt4gprx.com/search?" + args).data)
    }

    static func parse(_ data: Data) throws(EngineError) -> EngineOutput {
        guard let doc = HTMLDocument(xml: data) else { throw .parsing }
        return EngineOutput(results: doc.nodes("//channel/item").compactMap { item in
            guard let url = item.first("./guid")?.text else { return nil }
            let description = (item.first("./description")?.raw ?? "").components(separatedBy: "<br>")
            return torrentResult(url: url, title: item.text("./title"), magnet: item.first("./link")?.text ?? "", seed: "N/A", leech: "N/A",
                                 filesize: description.count > 1 ? description[1] : "", date: parseDate(item.text("./pubDate")))
        })
    }
}

enum Lemmy {
    static func search(_ type: String) -> @Sendable (EngineRequest) async throws -> EngineOutput {
        { request in
            let args = formEncode(["q": request.query, "page": String(request.pageno), "type_": type])
            return parse(try await request.http.get("https://lemmy.ml/api/v3/search?" + args).json(), type: type)
        }
    }

    static func parse(_ json: JSON, type: String) -> EngineOutput {
        EngineOutput(results: json[type.lowercased()].array.compactMap { item in
            let counts = item["counts"], community = item["community"]
            let user = "user: \(item["creator"]["display_name"].string ?? item["creator"]["name"].text)", votes = "▲ \(counts["upvotes"].text) ▼ \(counts["downvotes"].text)"
            var result: SearchResult
            switch type {
            case "Communities":
                result = SearchResult(url: community["actor_id"].text, title: community["title"].text, content: markdownToText(community["description"].text))
                result.thumbnail = community["icon"].string ?? community["banner"].text
                result.publishedDate = parseDate(counts["published"].string)
                result.metadata = "subscribers: \(counts["subscribers"].int ?? 0) | posts: \(counts["posts"].int ?? 0) | active users: \(counts["users_active_half_year"].int ?? 0)"
            case "Users":
                result = SearchResult(url: item["person"]["actor_id"].text, title: item["person"]["name"].text, content: markdownToText(item["person"]["bio"].text))
            case "Posts":
                let post = item["post"]
                result = SearchResult(url: post["ap_id"].text, title: post["name"].text, content: markdownToText(post["body"].text))
                result.thumbnail = post["thumbnail_url"].string.map { $0 + "?format=webp&thumbnail=208" } ?? ""
                result.publishedDate = parseDate(post["published"].string)
                result.metadata = "\(votes) | \(user) | comments: \(counts["comments"].text) | community: \(community["title"].text)"
            default:
                let comment = item["comment"]
                result = SearchResult(url: comment["ap_id"].text, title: item["post"]["name"].text, content: markdownToText(comment["content"].text))
                result.publishedDate = parseDate(comment["published"].string)
                result.metadata = "\(votes) | \(user) | community: \(community["title"].text)"
            }
            return result.url.isEmpty ? nil : result
        })
    }
}

enum Mastodon {
    static func search(_ type: String) -> @Sendable (EngineRequest) async throws -> EngineOutput {
        { request in
            let args = formEncode(["q": request.query, "resolve": "false", "type": type, "limit": "40"])
            return parse(try await request.http.get("https://mastodon.social/api/v2/search?" + args).json(), type: type)
        }
    }

    static func parse(_ json: JSON, type: String) -> EngineOutput {
        EngineOutput(results: json[type].array.compactMap { item in
            if type == "hashtags" {
                let sum = { (key: String) in item["history"].array.compactMap { $0[key].int }.reduce(0, +) }
                return SearchResult(url: item["url"].text, title: item["name"].text, content: "Hashtag has been used \(sum("uses")) times by \(sum("accounts")) different users")
            }
            guard let url = item["uri"].string else { return nil }
            var result = SearchResult(url: url, title: "\(item["username"].text) (\(item["followers_count"].text) followers)", content: htmlToText(item["note"].text))
            result.thumbnail = item["avatar"].text
            result.publishedDate = parseDate(String(item["created_at"].text.prefix(10)))
            return result
        })
    }
}

enum Tootfinder {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        parse(try await request.http.get("https://www.tootfinder.ch/rest/api/search/" + request.query.percentEncoded).text)
    }

    /// The JSON is preceded by PHP warnings.
    static func parse(_ text: String) -> EngineOutput {
        guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix("[{") }), let json = JSON(text: line) else { return EngineOutput() }
        return EngineOutput(results: json.array.compactMap { item in
            guard let url = item["url"].string else { return nil }
            let content = htmlToText(item["content"].text)
            var result = SearchResult(url: url, title: item["card"]["title"].string ?? content.truncated(to: 75), content: content)
            result.thumbnail = item["media_attachments"].array.first { $0["type"].text == "image" }?["preview_url"].text ?? ""
            result.publishedDate = parseDate(item["created_at"].string)
            return result
        })
    }
}
