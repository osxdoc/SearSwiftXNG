import CryptoKit
import Foundation

/// What a plugin may know about the client.
struct PluginContext: Sendable { var address = "", userAgent = "" }

struct Plugin: Sendable {
    let id, name, description, section: String
    var keywords: [String] = [], examples: [String] = []
    var active = true
}

/// Port of SearXNG's plugins that are active by default, plus infinite scroll.
/// `calculator` and `infiniteScroll` run in the browser, their code is part of SearXNG's JavaScript.
enum Plugins {
    static let all = [
        Plugin(id: "calculator", name: "Calculator", description: "Parses and solves mathematical expressions.", section: "query"),
        Plugin(id: "infiniteScroll", name: "Infinite scroll", description: "Automatically loads the next page when scrolling to bottom of the current page", section: "ui", active: false),
        Plugin(id: "hash_plugin", name: "Hash plugin", description: "Converts strings to different hash digests. Available functions: md5, sha1, sha224, sha256, sha384, sha512.",
               section: "query", keywords: ["md5", "sha1", "sha224", "sha256", "sha384", "sha512"], examples: ["sha512 The quick brown fox jumps over the lazy dog"]),
        Plugin(id: "self_info", name: "Self Information", description: "Displays your IP if the query is \"ip\" and your user agent if the query is \"user-agent\".",
               section: "query", keywords: ["ip", "user-agent"]),
        Plugin(id: "unit_converter", name: "Unit converter plugin", description: "Convert between units", section: "general"),
        Plugin(id: "time_zone", name: "Timezones plugin", description: "Display the current time on different time zones.", section: "query",
               keywords: ["time", "timezone", "now", "clock", "timezones"], examples: ["time Berlin", "clock Los Angeles"]),
        Plugin(id: "tracker_url_remover", name: "Tracker URL remover", description: "Remove trackers arguments from the returned URL", section: "privacy"),
    ]

    static func answers(_ query: SearchQuery, enabled: Set<String>, context: PluginContext) async -> [Answer] {
        guard query.pageno == 1, let keyword = query.query.split(separator: " ").first.map(String.init) else { return [] }
        var answers: [Answer] = []
        for plugin in all where enabled.contains(plugin.id) && (plugin.keywords.isEmpty || plugin.keywords.contains(keyword)) {
            let text: String? = switch plugin.id {
            case "hash_plugin": hash(query.query)
            case "self_info": keyword == "ip" ? "Your IP is: \(context.address)" : "Your user-agent is: \(context.userAgent)"
            case "unit_converter": UnitConverter.answer(query.query)
            case "time_zone": await TimeZones.answer(query.query, keywords: plugin.keywords)
            default: nil
            }
            if let text { answers.append(Answer(answer: text, engine: "plugin: \(plugin.id)")) }
        }
        return answers
    }

    static func hash(_ query: String) -> String? {
        let parts = query.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, case let data = Data(parts[1].trimmingCharacters(in: .whitespaces).utf8), !data.isEmpty else { return nil }
        let digest: String? = switch parts[0] {
        case "md5": hex(Insecure.MD5.hash(data: data))
        case "sha1": hex(Insecure.SHA1.hash(data: data))
        case "sha224": SHA224.hash(data)
        case "sha256": hex(SHA256.hash(data: data))
        case "sha384": hex(SHA384.hash(data: data))
        case "sha512": hex(SHA512.hash(data: data))
        default: nil
        }
        return digest.map { "\(parts[0]) hash digest: \($0)" }
    }
}

import CommonCrypto

private enum SHA224 {
    static func hash(_ data: Data) -> String {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA224_DIGEST_LENGTH))
        data.withUnsafeBytes { _ = CC_SHA224($0.baseAddress, CC_LONG(data.count), &digest) }
        return hex(digest)
    }
}

/// `5 km to mi`
enum UnitConverter {
    private struct Unit { let symbol, si, origin: String, toSI: @Sendable (Double) -> Double?, fromSI: @Sendable (Double) -> Double? }

    private static let units: [Unit] = {
        let beaufort = [0.2, 1.5, 3.3, 5.4, 7.9, 10.7, 13.8, 17.1, 20.7, 24.4, 28.4, 32.6, 32.7, 41.1, 45.8, 50.8, 55.6]
        var units = Assets.json("wikidata_units.json").array.map { item in
            let factor = item[2].double ?? 1
            return Unit(symbol: item[0].text, si: item[1].text, origin: item[0].text, toSI: { $0 * factor }, fromSI: { $0 / factor })
        }
        units += [
            Unit(symbol: "°C", si: "Q11579", origin: "°C", toSI: { $0 + 273.15 }, fromSI: { $0 - 273.15 }),
            Unit(symbol: "°F", si: "Q11579", origin: "°F", toSI: { ($0 + 459.67) * 5 / 9 }, fromSI: { $0 * 9 / 5 - 459.67 }),
            Unit(symbol: "Bft", si: "Q182429", origin: "Bft", toSI: { (0...16).contains($0) ? beaufort[Int($0.rounded())] : nil },
                 fromSI: { value in value < 0 ? nil : beaufort.firstIndex { $0 >= value }.map(Double.init) }),
        ]
        let aliases = ["°C": "C", "°F": "F", "mi": "L", "Bft": "bft"]
        return units + units.compactMap { u in aliases[u.symbol].map { Unit(symbol: $0, si: u.si, origin: u.origin, toSI: u.toSI, fromSI: u.fromSI) } }
    }()

    static func answer(_ query: String) -> String? {
        guard let m = match(#"\s*([-+]?)\s*([\d.,]+)([eE][-+]?\d+)?\s*(\S+)\s+(?:in|to|as)\s+(\S.*?)\s*$"#, query),
              let value = parseNumber((m[1] ?? "") + (m[2] ?? "") + (m[3] ?? "")), let from = m[4], let to = m[5] else { return nil }
        // the last match counts, there the definitions of the temperatures replace the plain factors from Wikidata
        for source in units.reversed() where source.symbol == from {
            for target in units.reversed() where target.symbol == to && target.si == source.si {
                guard let si = source.toSI(value), let result = target.fromSI(si), result.isFinite else { return nil }
                let text = m[3] == nil ? formatDecimal(result) : result.formatted(.number.notation(.scientific).locale(Locale(identifier: "en_US")))
                return "\(text) \(target.origin)"
            }
        }
        return nil
    }
}

/// `time Berlin`
private enum TimeZones {
    static func answer(_ query: String, keywords: [String]) async -> String? {
        let place = query.split(separator: " ").filter { !keywords.contains($0.lowercased()) }.joined(separator: " ")
        guard !place.isEmpty else { return formatDate(.now, "MMM d, y, h:mm:ss a") }
        let url = "https://geocoding-api.open-meteo.com/v1/search?" + formEncode(["name": place, "count": "1"])
        guard let json = try? await withTimeout(3, { try await HTTPClient().get(url).json() }), let name = json["results"][0]["timezone"].string, let zone = TimeZone(identifier: name) else { return nil }
        return "\(name.replacing("_", with: " ")): \(formatDate(.now, "MMM d, y, h:mm:ss a", zone: zone)) (\(zone.abbreviation() ?? ""))"
    }
}

/// Removes tracking parameters with the ClearURLs rules, which SearXNG downloads as well.
actor TrackerPatterns {
    struct Rule: @unchecked Sendable { // NSRegularExpression is immutable and thread safe
        let url: NSRegularExpression, exceptions: [NSRegularExpression], parameters: [NSRegularExpression]
    }

    static let shared = TrackerPatterns()
    private var loaded: [Rule] = []
    private var nextAttempt = Date.distantPast

    /// Never waits for the download, the first search after launch may go out without rules.
    var rules: [Rule] {
        if loaded.isEmpty, .now >= nextAttempt { nextAttempt = .now + 60; Task { await load() } }
        return loaded
    }

    func load() async {
        for url in ["https://rules2.clearurls.xyz/data.minify.json", "https://rules1.clearurls.xyz/data.minify.json"] {
            guard loaded.isEmpty, let json = try? await HTTPClient().get(url).json() else { continue }
            loaded = Self.parse(json)
        }
    }

    static func parse(_ json: JSON) -> [Rule] {
        json["providers"].object.sorted { $0.key < $1.key }.compactMap { _, provider in
            let regexes = { (list: JSON) in list.array.compactMap { try? NSRegularExpression(pattern: $0.text, options: .caseInsensitive) } }
            guard let url = try? NSRegularExpression(pattern: provider["urlPattern"].text) else { return nil }
            return Rule(url: url, exceptions: regexes(provider["exceptions"]), parameters: regexes(provider["rules"]))
        }
    }

    static func clean(_ result: inout SearchResult, _ rules: [Rule]) {
        for field in [\SearchResult.url, \.iframeSrc, \.audioSrc, \.imgSrc, \.thumbnail] { result[keyPath: field] = clean(result[keyPath: field], rules) }
    }

    static func clean(_ url: String, _ rules: [Rule]) -> String {
        var parsed = ParsedURL(url)
        let matches = { (regex: NSRegularExpression, text: String, whole: Bool) in
            let all = NSRange(text.startIndex..., in: text)
            guard let m = regex.firstMatch(in: text, options: .anchored, range: all) else { return false }
            return !whole || m.range.length == all.length
        }
        for rule in rules where !parsed.query.isEmpty {
            let current = parsed.string
            guard matches(rule.url, current, false), !rule.exceptions.contains(where: { matches($0, current, false) }) else { continue }
            let kept = parsed.query.split(separator: "&").filter { pair in
                let name = String(pair.prefix { $0 != "=" }).percentDecoded
                return !rule.parameters.contains { matches($0, name, true) }
            }
            parsed.query = kept.joined(separator: "&")
        }
        return parsed.string
    }
}

/// Instant answers that make asking the engines unnecessary (port of searx/answerers).
enum Answerers {
    struct Info { let name, description: String, keywords, examples: [String] }

    private static let randomTypes = ["string", "int", "float", "sha256", "uuid", "color"]
    private static let functions = ["min", "max", "avg", "sum", "prod", "range"]
    static let all = [
        Info(name: "Random value generator", description: "Generate different random values", keywords: ["random"], examples: randomTypes.map { "random \($0)" }),
        Info(name: "Statistics functions", description: "Compute \(functions.joined(separator: "/")) of the arguments", keywords: functions, examples: ["avg 123 548 2.04 24.2"]),
    ]

    static func ask(_ query: String) -> [Answer] {
        let parts = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let keyword = parts.first, parts.count > 1, let text = keyword == "random" ? random(parts) : statistics(parts) else { return [] }
        return [Answer(answer: text, engine: "answerer: \(keyword)")]
    }

    private static func random(_ parts: [String]) -> String? {
        guard parts.count == 2 else { return nil }
        let characters = { String((0..<Int.random(in: 8...32)).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".randomElement()! }) }
        return switch parts[1] {
        case "string": characters()
        case "int": String(Int.random(in: -(1 << 31)...(1 << 31)))
        case "float": String(Double.random(in: 0..<1))
        case "sha256": hex(SHA256.hash(data: Data(characters().utf8)))
        case "uuid": UUID().uuidString.lowercased()
        case "color": String(format: "#%06X", Int.random(in: 0...0xFFFFFF))
        default: nil
        }
    }

    private static func statistics(_ parts: [String]) -> String? {
        let numbers = parts.dropFirst().map { parseNumber($0.hasSuffix(",") ? String($0.dropLast()) : $0) } // "avg 1, 2, 3"
        let args = numbers.compactMap { $0 }
        guard functions.contains(parts[0]), args.count == numbers.count, let low = args.min(), let high = args.max() else { return nil }
        let result = switch parts[0] {
        case "min": low
        case "max": high
        case "avg": args.reduce(0, +) / Double(args.count)
        case "sum": args.reduce(0, +)
        case "prod": args.reduce(1, *)
        default: high - low
        }
        return "[en] \(parts[0])(\(args.map { formatDecimal($0, digits: 3) }.joined(separator: ", "))) = \(formatDecimal(result, digits: 3))"
    }
}
