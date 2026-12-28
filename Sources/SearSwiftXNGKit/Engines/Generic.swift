import Foundation

/// Finds values by path in nested JSON (port of json_engine.do_query): each step may skip levels, a direct match wins.
func jsonQuery(_ data: JSON, _ path: ArraySlice<String>) -> [JSON] {
    guard let step = path.first else { return [data] }
    switch data {
    case .object(let object):
        let direct = object[step].map { path.count == 1 ? [$0] : jsonQuery($0, path.dropFirst()) } ?? []
        return direct + object.keys.sorted().filter { $0 != step }.flatMap { jsonQuery(object[$0]!, path) }
    case .array(let array): return array.flatMap { jsonQuery($0, path) }
    default: return []
    }
}

func jsonQuery(_ data: JSON, _ path: String) -> [JSON] { jsonQuery(data, path.split(separator: "/").map(String.init)[...]) }

/// SearXNG's json_engine.
func jsonSearch(url: @escaping @Sendable (String, Int) -> String, results: String, link: String, title: String, content: String,
                prefix: String = "") -> @Sendable (EngineRequest) async throws -> EngineOutput {
    { request in
        let json = try await request.http.get(url(request.query.percentEncoded, request.pageno)).json()
        return parseJSONResults(json, results: results, link: link, title: title, content: content, prefix: prefix)
    }
}

func parseJSONResults(_ json: JSON, results: String, link: String, title: String, content: String, prefix: String) -> EngineOutput {
    EngineOutput(results: (jsonQuery(json, results).first?.array ?? []).compactMap { item in
        guard let url = jsonQuery(item, link).first?.string, let name = jsonQuery(item, title).first?.string else { return nil }
        return SearchResult(url: prefix + url, title: htmlToText(name), content: htmlToText(jsonQuery(item, content).first?.text ?? ""))
    })
}

/// SearXNG's mediawiki engine. `{language}` in the base URL becomes the search language.
func mediawiki(_ base: String, api: String = "w/api.php", sort: String = "relevance", pageSize: Int = 5) -> @Sendable (EngineRequest) async throws -> EngineOutput {
    { request in
        let base = base.replacing("{language}", with: request.languageOrEnglish)
        let args = formEncode([
            "action": "query", "list": "search", "format": "json", "srsearch": request.query, "sroffset": String((request.pageno - 1) * pageSize),
            "srlimit": String(pageSize), "srwhat": "text", "srprop": "sectiontitle|snippet|timestamp|categorysnippet", "srsort": sort, "srenablerewrites": "1",
        ])
        let json = try await request.http.get("\(base)\(api)?\(args)", headers: ["User-Agent": HTTPClient.honest]).json()
        if !json["error"].isNull { throw EngineError.api }
        return parseMediawiki(json, base: base)
    }
}

func parseMediawiki(_ json: JSON, base: String) -> EngineOutput {
    EngineOutput(results: json["query"]["search"].array.compactMap { item in
        guard let title = item["title"].string, !item["snippet"].text.hasPrefix("#REDIRECT") else { return nil }
        let path = { (s: String) in s.replacing(" ", with: "_").percentEncoded.replacing("%2F", with: "/").replacing("%3A", with: ":") }
        var result = SearchResult(url: base + "wiki/" + path(title), title: title, content: htmlToText(item["snippet"].text))
        if let section = item["sectiontitle"].string { result.url += "#" + path(section); result.title += " / " + section }
        result.metadata = htmlToText(item["categorysnippet"].text)
        result.publishedDate = parseDate(item["timestamp"].string)
        return result
    })
}

func imageResult(url: String, title: String, image: String, thumbnail: String, content: String = "", resolution: String = "",
                 format: String = "", source: String = "", author: String = "", filesize: String = "") -> SearchResult {
    var result = SearchResult(url: url, title: title, content: content, template: "images.html", imgSrc: image)
    result.author = author
    let guessed = ParsedURL(image).path.split(separator: ".").last.map { $0.uppercased() } ?? ""
    let known = ["PNG", "SVG", "JPG", "JPEG", "BMP", "ICO", "TIF", "GIF", "WEBP", "AVIF"].contains(guessed)
    result.extra = [
        "thumbnail_src": .string(thumbnail), "resolution": .string(resolution), "source": .string(source), "filesize": .string(filesize),
        "img_format": .string(format.isEmpty && known ? guessed.replacing("JPEG", with: "JPG") : format), "formats": [],
    ]
    return result
}

func videoResult(url: String, title: String, content: String = "", iframe: String = "", thumbnail: String = "", length: String = "") -> SearchResult {
    var result = SearchResult(url: url, title: title, content: content, template: "videos.html")
    result.iframeSrc = iframe
    result.thumbnail = thumbnail
    result.length = length
    if iframe.isEmpty, let id = url.wholeMatch(of: /https:\/\/(?:www\.)?youtube\.com\/watch\?v=([\w-]+).*/)?.1 {
        result.iframeSrc = "https://www.youtube-nocookie.com/embed/\(id)"
    }
    return result
}

func paperResult(url: String, title: String, content: String, authors: [String] = [], journal: String = "", doi: String = "", issn: String = "",
                 tags: [String] = [], type: String = "", comments: String = "", pdf: String = "", html: String = "", date: Date? = nil) -> SearchResult {
    var result = SearchResult(url: url, title: title, content: content, template: "paper.html")
    result.publishedDate = date
    result.extra = [
        "authors": .strings(authors), "journal": .string(journal), "doi": .string(doi), "issn": .strings(issn.isEmpty ? [] : [issn]), "isbn": [],
        "tags": .strings(tags), "type": .string(type), "comments": .string(comments), "pdf_url": .string(pdf), "html_url": .string(html),
        "editor": "", "publisher": "", "volume": "", "number": "", "pages": "",
    ]
    return result
}

func torrentResult(url: String, title: String, magnet: String, seed: String, leech: String, filesize: String, date: Date?) -> SearchResult {
    var result = SearchResult(url: url, title: title, template: "torrent.html")
    result.publishedDate = date
    result.extra = ["magnetlink": .string(magnet), "seed": .string(seed), "leech": .string(leech), "filesize": .string(filesize)]
    return result
}
