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

// MARK: - Building blocks for small engines

typealias EngineSearch = @Sendable (EngineRequest) async throws -> EngineOutput

/// An engine that is off until the user switches it on, like most of SearXNG's.
func optional(_ name: String, _ shortcut: String, _ categories: [String], _ website: String, paging: Bool = false, timeRange: Bool = false, safesearch: Bool = false,
              languages: Bool = false, timeout: Double = 3, weight: Double = 1, network: String? = nil, _ search: @escaping EngineSearch) -> Engine {
    Engine(name: name, shortcut: shortcut, categories: categories, website: website, paging: paging, timeRange: timeRange, safesearch: safesearch, languages: languages,
           timeout: timeout, weight: weight, disabled: true, network: network, search: search)
}

/// For engines that give out a token for the page after the current one, `name` is its key in `engineData`.
/// The tokens are also kept, so that going back to a page works.
func withPageToken(_ engine: String, _ name: String, _ search: @escaping @Sendable (EngineRequest, String?) async throws -> EngineOutput) -> EngineSearch {
    { request in
        let key = { (page: Int) in "\(engine) \(request.query)|\(request.timeRange ?? "")|\(page)" }
        var token: String?
        if request.pageno > 1 {
            token = request.engineData[name]
            if token == nil { token = await EngineCache.shared.get(key(request.pageno)) }
            // without it the engine would show another page than the one asked for
            if token == nil { return EngineOutput() }
        }
        let output = try await search(request, token)
        if let next = output.engineData[name] { await EngineCache.shared.set(key(request.pageno + 1), next) }
        return output
    }
}

/// Asks a JSON API, `list` is the path to the array of results.
func fromJSON(_ url: @escaping @Sendable (EngineRequest) -> String, headers: [String: String] = [:], body: (@Sendable (EngineRequest) -> JSON)? = nil, allow: Set<Int> = [],
              list: [String] = [], _ make: @escaping @Sendable (JSON) -> SearchResult?) -> EngineSearch {
    { request in
        let json = try await request.http.get(url(request), headers: headers, json: body?(request), allow: allow).json()
        return EngineOutput(results: list.reduce(json) { $0[$1] }.array.compactMap(make))
    }
}

/// Reads a web page, `rows` finds the results.
func fromHTML(_ url: @escaping @Sendable (EngineRequest) -> String, headers: [String: String] = [:], allow: Set<Int> = [], rows: String,
              _ make: @escaping @Sendable (HTMLDocument.Node) -> SearchResult?) -> EngineSearch {
    { request in
        let doc = try await request.http.get(url(request), headers: headers, allow: allow).html()
        return EngineOutput(results: doc.nodes(rows).compactMap(make))
    }
}

/// SearXNG's xpath engine.
func xpathSearch(_ url: @escaping @Sendable (EngineRequest) -> String, rows: String, link: String, title: String, content: String, thumbnail: String? = nil, suggestion: String? = nil) -> EngineSearch {
    { request in
        let address = url(request)
        let doc = try await request.http.get(address).html()
        return EngineOutput(results: doc.nodes(rows).compactMap { row in
            guard let href = row.first(link)?.raw else { return nil }
            var result = SearchResult(url: absolute(href, address), title: row.text(title), content: row.text(content))
            if let thumbnail, let image = row.first(thumbnail)?.raw { result.thumbnail = absolute(image, address) }
            return result.title.isEmpty ? nil : result
        }, suggestions: suggestion.map { doc.nodes($0).map(\.text) } ?? [])
    }
}

/// Resolves a link relative to the page it was found on.
func absolute(_ link: String, _ page: String) -> String {
    let link = link.trimmingCharacters(in: .whitespacesAndNewlines), parsed = ParsedURL(link), base = ParsedURL(page)
    if !parsed.scheme.isEmpty || link.isEmpty { return link }
    if link.hasPrefix("//") { return base.scheme + ":" + link }
    return base.scheme + "://" + base.netloc + (link.hasPrefix("/") ? "" : "/") + link
}

/// The first balanced JSON array or object after a marker, for data in scripts that are not JSON as a whole.
func embeddedJSON(in text: String, after marker: String) -> JSON? {
    guard let start = marker.isEmpty ? text.startIndex : text.range(of: marker)?.upperBound, let open = text[start...].firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
    let bytes = text.utf8
    var depth = 0, quoted = false, escaped = false, end: String.Index?
    for i in bytes[open...].indices {
        let c = bytes[i]
        if escaped { escaped = false; continue }
        if quoted { if c == UInt8(ascii: "\\") { escaped = true } else if c == UInt8(ascii: "\"") { quoted = false }; continue }
        switch c {
        case UInt8(ascii: "\""): quoted = true
        case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
        case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1; if depth == 0 { end = i }
        default: break
        }
        if end != nil { break }
    }
    return end.flatMap { JSON(text: text[open...$0]) }
}

func packageResult(url: String, title: String, content: String = "", name: String? = nil, version: String = "", maintainer: String = "", tags: [String] = [], popularity: String = "",
                   license: String = "", homepage: String = "", source: String = "", thumbnail: String = "", date: Date? = nil) -> SearchResult {
    var result = SearchResult(url: url, title: title, content: content, template: "packages.html")
    result.thumbnail = thumbnail
    result.publishedDate = date
    result.extra = [
        "package_name": .string(name ?? title), "version": .string(version), "maintainer": .string(maintainer), "tags": .strings(tags.filter { !$0.isEmpty }),
        "popularity": .string(popularity), "license_name": .string(license), "homepage": .string(homepage), "source_code_url": .string(source),
    ]
    return result
}

extension SearchResult {
    /// Sets optional fields in one expression.
    func with(thumbnail: String = "", date: Date? = nil, metadata: String = "", author: String = "", views: String = "", iframe: String = "") -> SearchResult {
        var copy = self
        if !thumbnail.isEmpty { copy.thumbnail = thumbnail }
        if let date { copy.publishedDate = date }
        if !metadata.isEmpty { copy.metadata = metadata }
        if !author.isEmpty { copy.author = author }
        if !views.isEmpty { copy.views = views }
        if !iframe.isEmpty { copy.iframeSrc = iframe }
        return copy
    }
}

extension JSON {
    var date: Date? { parseDate(string) }
    /// Seconds since 1970
    var timestamp: Date? { double.map(Date.init(timeIntervalSince1970:)) }
    var texts: [String] { array.compactMap(\.string) }
    var https: String { text.replacing("http://", with: "https://") }
}

func joined(_ parts: String?..., by separator: String = " | ") -> String { parts.compactMap { $0?.nonEmpty }.joined(separator: separator) }

extension EngineRequest {
    var q: String { query.percentEncoded }
    /// Index of the first result of the page
    func offset(_ size: Int) -> Int { (pageno - 1) * size }
}
