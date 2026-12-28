import Foundation

struct EngineRef: Hashable, Sendable { var name: String, category: String }

/// Languages offered for searching.
struct SearchLocale: Sendable {
    let tag, name, country, english, flag: String

    static let all: [SearchLocale] = Assets.json("locales.json").array.map {
        SearchLocale(tag: $0[0].text, name: $0[1].text, country: $0[2].text, english: $0[3].text, flag: $0[4].text)
    }

    static func isValidCode(_ code: String) -> Bool { code.wholeMatch(of: /[a-z]{2,3}(-[a-zA-Z]{2})?/) != nil }
}

/// Parses the search syntax: `!engine`, `!category`, `:language`, `<timeout`, `!!bang` and `!!` (port of searx/query.py).
struct RawTextQuery {
    private(set) var engineRefs: [EngineRef] = []
    private(set) var languages: [String] = []
    private(set) var timeout: Double?
    private(set) var externalBang: String?
    private(set) var redirectToFirstResult = false
    /// True if the query names engines or categories.
    private(set) var specific = false
    private(set) var completions: [String] = []

    private var syntaxParts: [String] = []
    private var userParts: [String] = []
    private var lastPartIsSyntax = false
    private let disabled: Set<EngineRef>

    init(_ query: String, disabled: Set<EngineRef> = []) {
        self.disabled = disabled
        let parts = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let completesLast = query.last?.isWhitespace == false
        for (i, part) in parts.enumerated() {
            lastPartIsSyntax = parse(part, complete: completesLast && i == parts.count - 1)
            if lastPartIsSyntax { syntaxParts.append(part) } else { userParts.append(part) }
        }
    }

    var query: String { userParts.joined(separator: " ") }
    var fullQuery: String { (syntaxParts + userParts).joined(separator: " ") }

    /// The full query with other search terms but the same syntax parts.
    func fullQuery(replacingTerms terms: String) -> String {
        (syntaxParts + terms.split(whereSeparator: \.isWhitespace).map(String.init)).joined(separator: " ")
    }

    /// The full query with the last part completed.
    func fullQuery(completing text: String) -> String {
        var copy = self
        if lastPartIsSyntax { copy.syntaxParts[syntaxParts.count - 1] = text } else { copy.userParts[userParts.count - 1] = text }
        return copy.fullQuery
    }

    private mutating func parse(_ part: String, complete: Bool) -> Bool {
        if part.hasPrefix("<") { return parseTimeout(part.dropFirst(), complete) }
        if part.hasPrefix(":") { return parseLanguage(part.dropFirst().lowercased().replacing("_", with: "-"), complete) }
        if part == "!!" { redirectToFirstResult = true; return true }
        if part.hasPrefix("!!") { return parseExternalBang(part.dropFirst(2).lowercased(), complete) }
        if part.hasPrefix("!") { return parseBang(String(part.dropFirst()), complete) }
        return false
    }

    private mutating func suggest(_ text: String) { if !completions.contains(text) { completions.append(text) } }

    private mutating func parseTimeout(_ value: Substring, _ complete: Bool) -> Bool {
        if value.isEmpty { if complete { completions += ["<3", "<850"] }; return false }
        guard value.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Double(value) else { return false }
        timeout = number < 100 ? number : number / 1000
        return true
    }

    private mutating func parseLanguage(_ value: String, _ complete: Bool) -> Bool {
        var found = false
        if !value.isEmpty {
            for l in SearchLocale.all where !languages.contains(value) {
                let tag = l.tag.lowercased()
                guard value == tag || value == l.name.lowercased() || value == l.english.lowercased()
                        || value.replacing("-", with: " ") == l.country.lowercased() else { continue }
                found = true
                languages.append(l.tag)
                if value == tag { break }
            }
            if SearchLocale.isValidCode(value) || value == "auto" {
                let parts = value.split(separator: "-")
                let code = parts.count > 1 ? parts[0] + "-" + parts[1].uppercased() : value
                if !languages.contains(code) { languages.append(code); found = true }
            }
        }
        if complete, !found {
            if value.isEmpty { completions += [":en", ":en_us", ":english", ":united_kingdom"]; return false }
            for l in SearchLocale.all {
                let tag = l.tag.lowercased(), country = l.country.lowercased()
                if tag.hasPrefix(value) { suggest(":" + (value.count <= 2 ? String(tag.prefix { $0 != "-" }) : tag)) }
                if l.name.lowercased().hasPrefix(value) || l.english.lowercased().hasPrefix(value) { suggest(":" + l.name.lowercased()) }
                if !country.isEmpty, country.hasPrefix(value.replacing("-", with: " ")) { suggest(":" + country.replacing(" ", with: "_")) }
            }
        }
        return found
    }

    private mutating func parseExternalBang(_ value: String, _ complete: Bool) -> Bool {
        let (definition, others) = ExternalBangs.lookup(value)
        if definition != nil { externalBang = value }
        if complete { for bang in others.isEmpty ? ["g", "ddg", "bing"] : others { suggest("!!" + bang) } }
        return definition != nil
    }

    private mutating func parseBang(_ raw: String, _ complete: Bool) -> Bool {
        let value = raw.replacing("-", with: " ").replacing("_", with: " ").lowercased()
        let found = !value.isEmpty && resolveBang(value)
        if found { specific = true }
        if complete {
            if value.isEmpty {
                completions += ["!images", "!wikipedia", "!osm"]
            } else {
                let names = EngineRegistry.categories.map(\.name) + EngineRegistry.all.map(\.name) + EngineRegistry.all.map(\.shortcut)
                for name in names where name.hasPrefix(value) { suggest("!" + name.replacing(" ", with: "_")) }
            }
        }
        return found
    }

    private mutating func resolveBang(_ value: String) -> Bool {
        let engine = EngineRegistry.byShortcut[value] ?? EngineRegistry.byName[value]
        if let engine { engineRefs.append(EngineRef(name: engine.name, category: "none")); return true }
        guard let engines = EngineRegistry.inCategory(value) else { return false }
        engineRefs += engines.map { EngineRef(name: $0.name, category: value) }.filter { !disabled.contains($0) }
        return true
    }
}

/// `!!g cats` style redirects, data from DuckDuckGo's bang list (port of searx/external_bang.py).
enum ExternalBangs {
    private static let trie = Assets.json("external_bangs.json")["trie"]
    private static let leaf = "\u{10}"

    /// The definition stored for a bang and the bangs that continue it.
    static func lookup(_ bang: String) -> (definition: String?, others: [String]) {
        var node = trie, before = "", after = ""
        for letter in bang {
            after.append(letter)
            if case .object(let children) = node, let next = children[after] { node = next; before += after; after = "" }
        }
        if !after.isEmpty { return (nil, best(node.object.filter { $0.key.hasPrefix(after) }, prefix: before)) }
        if case .string(let definition) = node { return (definition, []) }
        return (node[leaf].string, best(node.object.filter { $0.key != leaf }, prefix: before))
    }

    /// All bangs below some nodes, the most used first.
    private static func best(_ nodes: [String: JSON], prefix: String) -> [String] {
        var found: [(bang: String, rank: Int)] = []
        func visit(_ node: JSON, _ bang: String) {
            if case .string(let definition) = node {
                found.append((bang, Int(definition.split(separator: "\u{1}").last ?? "") ?? 0))
            } else {
                for (key, child) in node.object { visit(child, key == leaf ? bang : bang + key) }
            }
        }
        for (key, node) in nodes { visit(node, prefix + key) }
        return found.sorted { ($1.rank, $0.bang) < ($0.rank, $1.bang) }.prefix(20).map(\.bang)
    }

    static func url(_ bang: String, query: String) -> String? {
        guard let template = lookup(bang).definition?.split(separator: "\u{1}").first else { return nil }
        let url = template.hasPrefix("//") ? "https:" + template : String(template)
        if !query.isEmpty { return url.replacing("\u{2}", with: query.percentEncoded.replacing("%20", with: "+")) }
        let parsed = ParsedURL(url)
        return parsed.scheme + "://" + parsed.netloc
    }
}

/// A parameter of the query is not valid, for example an unknown language.
public struct ParameterError: Error, Equatable, LocalizedError {
    public let message: String
    public var errorDescription: String? { message }

    init(_ name: String, _ value: String) {
        message = value.isEmpty ? "Empty \(name) parameter" : "Invalid value \(value) for parameter \(name)"
    }
}

struct SearchQuery: Sendable {
    var query: String
    var engines: [EngineRef]
    /// `all`, a language like `de` or a region like `de-CH`.
    var locale: String
    /// What the user chose, which may be `auto`.
    var selectedLocale: String
    var safesearch: Int
    var pageno: Int
    var timeRange: String?
    var timeout: Double?
    var externalBang: String?
    var redirectToFirstResult: Bool
    var engineData: [String: [String: String]]
    var categories: [String]

    /// Port of get_search_query_from_webapp in searx/webadapter.py.
    init(form: [String: String], preferences: Preferences, clientLocale: String?) throws(ParameterError) {
        guard let q = form["q"], !q.isEmpty else { throw ParameterError("q", "") }
        let disabled = preferences.disabledEngines
        let raw = RawTextQuery(q, disabled: disabled)
        query = raw.query
        externalBang = raw.externalBang
        redirectToFirstResult = raw.redirectToFirstResult

        let page = form["pageno"] ?? "1"
        // the limit keeps the offsets that engines calculate from overflowing
        guard let number = Int(page), (1...100_000).contains(number) else { throw ParameterError("pageno", page) }
        pageno = number

        let safe = form["safesearch"] ?? preferences["safesearch"]
        guard let level = Int(safe), (0...2).contains(level) else { throw ParameterError("safesearch", safe) }
        safesearch = level

        let range = form["time_range"] ?? ""
        guard ["", "None", "day", "week", "month", "year"].contains(range) else { throw ParameterError("time_range", range) }
        timeRange = range == "None" ? nil : range.nonEmpty

        if let value = raw.timeout {
            timeout = value
        } else if let value = form["timeout_limit"], !value.isEmpty, value != "None" {
            guard let seconds = Double(value), seconds.isFinite, seconds > 0 else { throw ParameterError("timeout_limit", value) }
            timeout = seconds
        }

        selectedLocale = raw.languages.last ?? form["language"] ?? preferences["language"]
        guard selectedLocale == "auto" || SearchLocale.isValidCode(selectedLocale) else { throw ParameterError("language", selectedLocale) }
        locale = selectedLocale == "auto" ? clientLocale ?? "all" : selectedLocale

        var data: [String: [String: String]] = [:]
        for (key, value) in form where key.hasPrefix("engine_data-") {
            let parts = key.split(separator: "-", maxSplits: 2).map(String.init)
            if parts.count == 3 { data[parts[1], default: [:]][parts[2]] = value }
        }
        engineData = data

        var refs = raw.engineRefs
        if !raw.specific {
            var selected = Self.categories(in: form)
            let named = (form["engines"] ?? "").split(separator: ",").compactMap { EngineRegistry.byName[$0.trimmingCharacters(in: .whitespaces)] }
            refs = named.map { EngineRef(name: $0.name, category: $0.categories[0]) }
            if named.isEmpty, selected.isEmpty { selected = preferences.categories.isEmpty ? ["general"] : preferences.categories }
            for category in selected {
                refs += (EngineRegistry.inCategory(category) ?? []).map { EngineRef(name: $0.name, category: category) }.filter { !disabled.contains($0) }
            }
        }
        var seen = Set<String>()
        engines = refs.filter { seen.insert($0.name).inserted }
        var used: [String] = []
        for ref in refs where ref.category != "none" && !used.contains(ref.category) { used.append(ref.category) }
        categories = used.isEmpty ? preferences.selectedCategories(form) : used
    }

    /// Categories from `categories=a,b` and `category_a=1` parameters.
    static func categories(in form: [String: String]) -> [String] {
        var selected = (form["categories"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        for (name, value) in form.sorted(by: { $0.key < $1.key }) where name.hasPrefix("category_") {
            let category = String(name.dropFirst(9)).replacing("_", with: " ")
            if value == "off" { selected.removeAll { $0 == category } } else if !selected.contains(category) { selected.append(category) }
        }
        return selected.filter { EngineRegistry.inCategory($0) != nil }
    }
}
