import Foundation

/// One entry of the main result list. Fields that only some templates have (seed, authors, geojson, ...) are in `extra`.
public struct SearchResult: Sendable {
    public enum Priority: String, Sendable { case normal = "", high, low }

    public var url: String
    public var title: String
    public var content = ""
    public var template = "default.html"
    public var imgSrc = "", iframeSrc = "", audioSrc = "", thumbnail = ""
    public var publishedDate: Date?
    public var length = "", views = "", author = "", metadata = ""
    public var extra: [String: JSON] = [:]

    // set by the container
    public var engine = "", category = ""
    public var engines: [String] = []
    public var positions: [Int] = []
    public var priority = Priority.normal
    public var score = 0.0

    var parsedURL: ParsedURL { ParsedURL(url) }

    /// Results are duplicates if template, URL without scheme, and image are equal.
    var key: String {
        let u = parsedURL
        return "\(template)|\(u.netloc)|\(u.path)|\(u.query)|\(u.fragment)|\(imgSrc)"
    }

    mutating func normalize() {
        let parsed = parsedURL
        if parsed.scheme.isEmpty, !parsed.netloc.isEmpty { url = "http:" + url }
        title = Self.normalizeText(title, limit: 1024)
        content = Self.normalizeText(content, limit: 8192)
        if content == title { content = "" }
    }

    private static func normalizeText(_ text: String, limit: Int) -> String {
        let text = text.collapsed
        guard text.count > limit else { return text }
        let cut = text.prefix(limit)
        return cut[..<(cut.lastIndex(of: " ") ?? cut.endIndex)] + " …"
    }

    /// Takes over what a duplicate knows better.
    mutating func merge(_ other: SearchResult) {
        if other.content.count > content.count { content = other.content }
        if other.title.count > title.count { title = other.title }
        for field in [\SearchResult.iframeSrc, \.audioSrc, \.thumbnail, \.length, \.views, \.author, \.metadata] where self[keyPath: field].isEmpty {
            self[keyPath: field] = other[keyPath: field]
        }
        publishedDate = publishedDate ?? other.publishedDate
        extra.merge(other.extra) { mine, _ in mine }
        if !engines.contains(other.engine) { engines.append(other.engine) }
        let mine = parsedURL.scheme, theirs = other.parsedURL.scheme
        if !mine.hasSuffix("s"), theirs.hasSuffix("s") { url = theirs + url.dropFirst(mine.count) }
    }

    var json: JSON {
        var object: [String: JSON] = [
            "url": .string(url), "parsed_url": parsedURL.json, "template": .string(template), "title": .string(title),
            "content": .string(content), "img_src": .string(imgSrc), "iframe_src": .string(iframeSrc), "audio_src": .string(audioSrc),
            "thumbnail": .string(thumbnail), "publishedDate": publishedDate.map { .string(formatDate($0, "yyyy-MM-dd'T'HH:mm:ss", zone: .gmt)) } ?? .null,
            "pubdate": .string(publishedDate.map { formatDate($0, "yyyy-MM-dd HH:mm:ss", zone: .gmt) } ?? ""),
            "length": length.isEmpty ? .null : .string(length), "views": .string(views), "author": .string(author), "metadata": .string(metadata),
            "engine": .string(engine), "engines": .strings(engines), "category": .string(category), "priority": .string(priority.rawValue),
            "positions": .array(positions.map(JSON.int)), "score": .double(score),
        ]
        object.merge(extra) { mine, _ in mine }
        return .object(object)
    }
}

public struct Answer: Sendable {
    public var answer: String
    public var url = ""
    public var engine = ""
    /// `translations` and `weather` answers have structured data, all others are plain text.
    public var template = "answer/legacy.html"
    public var extra: [String: JSON] = [:]

    var json: JSON {
        var object: [String: JSON] = [
            "answer": .string(answer), "url": url.isEmpty ? .null : .string(url), "engine": .string(engine),
            "parsed_url": url.isEmpty ? .null : ParsedURL(url).json, "template": .string(template),
        ]
        object.merge(extra) { mine, _ in mine }
        return .object(object)
    }
}

public struct Infobox: Sendable {
    public struct Link: Sendable { public var title: String, url: String, entity = "" }
    public struct Attribute: Sendable { public var label: String, value: String, entity = "" }

    public var title: String
    public var id: String
    public var content = "", imgSrc = ""
    public var urls: [Link] = []
    public var attributes: [Attribute] = []
    public var engine = ""
    public var engines: [String] = []

    mutating func merge(_ other: Infobox, otherIsHeavier: Bool) {
        if otherIsHeavier { engine = other.engine }
        engines += other.engines.filter { !engines.contains($0) }
        for link in other.urls where !urls.contains(where: { $0.url == link.url || (!link.entity.isEmpty && $0.entity == link.entity) }) {
            urls.append(link)
        }
        if imgSrc.isEmpty || (otherIsHeavier && !other.imgSrc.isEmpty) { imgSrc = other.imgSrc }
        attributes += other.attributes.filter { new in !attributes.contains { $0.label == new.label } }
        if other.content.count > content.count { content = other.content }
    }

    var json: JSON {
        [
            "infobox": .string(title), "id": .string(id), "content": .string(content), "img_src": imgSrc.isEmpty ? .null : .string(imgSrc),
            "urls": .array(urls.map { ["title": .string($0.title), "url": .string($0.url)] }),
            "attributes": .array(attributes.map { ["label": .string($0.label), "value": .string($0.value), "entity": .string($0.entity)] }),
            "engine": .string(engine), "engines": .strings(engines),
        ]
    }
}

/// What one engine returns.
struct EngineOutput: Sendable {
    var results: [SearchResult] = []
    var answers: [Answer] = []
    var infoboxes: [Infobox] = []
    var suggestions: [String] = []
    /// Values the engine wants back with the next page, sent along in the pagination forms.
    var engineData: [String: String] = [:]
}

/// Collects, merges, scores and orders the results of all engines (port of searx/results.py).
struct ResultContainer: Sendable {
    private(set) var results: [String: SearchResult] = [:]
    private var order: [String] = []
    private(set) var infoboxes: [Infobox] = []
    private(set) var suggestions: [String] = []
    private(set) var answers: [Answer] = []
    private(set) var engineData: [String: [String: String]] = [:]
    var unresponsive: [(engine: String, message: String)] = []
    var timings: [(engine: String, total: Double)] = []
    var paging = false
    /// Nobody was asked, for example because no active engine can filter by time.
    var noEngineFits = false
    var redirect: String?

    mutating func add(answers new: [Answer]) {
        for answer in new where !answers.contains(where: { $0.answer == answer.answer }) { answers.append(answer) }
    }

    mutating func extend(_ engine: Engine, _ output: EngineOutput) {
        for (index, raw) in output.results.enumerated() {
            var result = raw
            result.normalize()
            result.engine = engine.name
            result.category = engine.categories[0]
            result.engines = [engine.name]
            result.positions = [index + 1]
            if results[result.key]?.merge(result) != nil {
                results[result.key]?.positions.append(index + 1)
            } else {
                results[result.key] = result
                order.append(result.key)
            }
        }
        for raw in output.infoboxes {
            var box = raw
            box.engine = engine.name
            box.engines = [engine.name]
            if let i = infoboxes.firstIndex(where: { $0.id == box.id }) {
                infoboxes[i].merge(box, otherIsHeavier: engine.weight > (EngineRegistry.byName[infoboxes[i].engine]?.weight ?? 1))
            } else {
                infoboxes.append(box)
            }
        }
        add(answers: output.answers.map { var a = $0; a.engine = engine.name; return a })
        suggestions += output.suggestions.filter { !suggestions.contains($0) }
        if !output.engineData.isEmpty { engineData[engine.name] = output.engineData }
        if engine.paging { paging = true }
    }

    static func score(_ result: SearchResult) -> Double {
        let weight = result.engines.reduce(1) { $0 * (EngineRegistry.byName[$1]?.weight ?? 1) } * Double(result.positions.count)
        return switch result.priority {
        case .low: 0
        case .high: weight * Double(result.positions.count)
        case .normal: result.positions.reduce(0) { $0 + weight / Double($1) }
        }
    }

    /// Sorted by score, then similar results are pulled together in groups.
    func ordered() -> [SearchResult] {
        let scored = order.compactMap { results[$0] }.map { var r = $0; r.score = Self.score(r); return r }
        let sorted = scored.enumerated().sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }.map(\.element)

        var grouped: [SearchResult] = []
        var groups: [String: (index: Int, free: Int)] = [:]
        for result in sorted {
            let key = "\(result.category):\(result.template):\(result.thumbnail.isEmpty && result.imgSrc.isEmpty ? "" : "img_src")"
            if let group = groups[key], group.free > 0, grouped.count - group.index < 20 {
                grouped.insert(result, at: group.index)
                for k in groups.keys where groups[k]!.index >= group.index { groups[k]!.index += 1 }
                groups[key]!.free -= 1
            } else {
                grouped.append(result)
                groups[key] = (grouped.count, 8)
            }
        }
        return grouped
    }

    var orderedInfoboxes: [Infobox] { infoboxes.filter { !$0.imgSrc.isEmpty } + infoboxes.filter { $0.imgSrc.isEmpty } }
}
