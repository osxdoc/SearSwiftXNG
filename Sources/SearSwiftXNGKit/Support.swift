import CryptoKit
import Foundation

// MARK: - Bundled data

/// Files imported from SearXNG by Scripts/import_upstream.swift.
enum Assets {
    static func data(_ path: String) -> Data? {
        Bundle.module.resourceURL.flatMap { try? Data(contentsOf: $0.appending(path: "Assets/" + path)) }
    }

    static func json(_ name: String) -> JSON {
        guard let data = data(name), let json = JSON(data: data) else {
            fatalError("missing or broken resource \(name)")
        }
        return json
    }
}

// MARK: - JSON

/// A JSON value: engines read responses with it, results keep their template specific fields in it.
public enum JSON: Sendable, Equatable {
    case null, bool(Bool), int(Int), double(Double), string(String), array([JSON]), object([String: JSON])

    public init?(data: Data) {
        guard let any = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else { return nil }
        self.init(any: any)
    }

    init?(text: some StringProtocol) { self.init(data: Data(text.utf8)) }

    private init(any: Any) {
        switch any {
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): self = .bool(n.boolValue)
        case let n as NSNumber: self = CFNumberIsFloatType(n) ? .double(n.doubleValue) : .int(n.intValue)
        case let s as String: self = .string(s)
        case let a as [Any]: self = .array(a.map(JSON.init(any:)))
        case let o as [String: Any]: self = .object(o.mapValues(JSON.init(any:)))
        default: self = .null
        }
    }

    public subscript(key: String) -> JSON { if case .object(let o) = self { o[key] ?? .null } else { .null } }
    public subscript(index: Int) -> JSON { array.indices.contains(index) ? array[index] : .null }

    public var array: [JSON] { if case .array(let a) = self { a } else { [] } }
    public var object: [String: JSON] { if case .object(let o) = self { o } else { [:] } }
    var isNull: Bool { self == .null }
    var isTrue: Bool { self == .bool(true) }

    /// Scalars as text, nil for null, empty strings and containers.
    public var string: String? {
        switch self {
        case .string(let s): s.isEmpty ? nil : s
        case .int(let i): String(i)
        case .double(let d): String(d)
        case .bool(let b): String(b)
        default: nil
        }
    }

    var text: String { string ?? "" }

    public var double: Double? {
        switch self {
        case .int(let i): Double(i)
        case .double(let d): d
        case .string(let s): Double(s)
        default: nil
        }
    }

    public var int: Int? { double.flatMap { Int(exactly: $0.rounded()) } }

    var any: Any {
        switch self {
        case .null: NSNull()
        case .bool(let b): b
        case .int(let i): i
        case .double(let d): d.isFinite ? d : NSNull()
        case .string(let s): s
        case .array(let a): a.map(\.any)
        case .object(let o): o.mapValues(\.any)
        }
    }

    var data: Data {
        (try? JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    var serialized: String { String(decoding: data, as: UTF8.self) }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(arrayLiteral elements: JSON...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSON)...) { self = .object(Dictionary(elements) { $1 }) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    static func strings(_ values: some Sequence<String>) -> JSON { .array(values.map(JSON.string)) }
}

// MARK: - URLs

/// Splits a URL like Python's urlparse: lossless and without rejecting odd input.
struct ParsedURL: Sendable, Equatable {
    var scheme = "", netloc = "", path = "", query = "", fragment = ""

    init(_ url: String) {
        var rest = Substring(url)
        if let i = rest.firstIndex(of: "#") { fragment = String(rest[rest.index(after: i)...]); rest = rest[..<i] }
        if let i = rest.firstIndex(of: "?") { query = String(rest[rest.index(after: i)...]); rest = rest[..<i] }
        if let i = rest.firstIndex(of: ":"), let first = rest.first, first.isASCII, first.isLetter,
           rest[..<i].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }) {
            scheme = rest[..<i].lowercased(); rest = rest[rest.index(after: i)...]
        }
        if rest.hasPrefix("//") {
            rest = rest.dropFirst(2)
            let end = rest.firstIndex(of: "/") ?? rest.endIndex
            netloc = String(rest[..<end]); rest = rest[end...]
        }
        path = String(rest)
    }

    var string: String {
        (scheme.isEmpty ? "" : scheme + ":") + (netloc.isEmpty ? "" : "//" + netloc) + path
            + (query.isEmpty ? "" : "?" + query) + (fragment.isEmpty ? "" : "#" + fragment)
    }

    var json: JSON { .strings([scheme, netloc, path, "", query, fragment]) }
}

private let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

extension String {
    var percentEncoded: String { addingPercentEncoding(withAllowedCharacters: unreserved) ?? "" }
    var percentDecoded: String { removingPercentEncoding ?? self }
    var htmlEscaped: String {
        var out = ""
        out.reserveCapacity(utf8.count)
        for c in unicodeScalars {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&#34;"
            case "'": out += "&#39;"
            default: out.unicodeScalars.append(c)
            }
        }
        return out
    }
    var collapsed: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    var nonEmpty: String? { isEmpty ? nil : self }

    /// The text between two markers.
    func between(_ start: String, _ end: String) -> Substring? {
        guard let a = range(of: start), let b = self[a.upperBound...].range(of: end) else { return nil }
        return self[a.upperBound..<b.lowerBound]
    }

    func truncated(to count: Int) -> String { String(prefix(count)) }
}

func formEncode(_ items: KeyValuePairs<String, String?>) -> String {
    items.compactMap { key, value in value.map { "\(key.percentEncoded)=\($0.percentEncoded)" } }.joined(separator: "&")
}

func formDecode(_ text: some StringProtocol) -> [(String, String)] {
    text.split(separator: "&").map { pair in
        let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            .map { String($0).replacing("+", with: " ").percentDecoded }
        return (parts[0], parts.count > 1 ? parts[1] : "")
    }
}

/// Only these schemes may reach an href: engine data is untrusted and `javascript:` links must not get through.
func safeLink(_ url: String) -> String {
    ["http", "https", "magnet", "mailto", "tel", "fax", "ftp"].contains(ParsedURL(url).scheme) ? url : ""
}

func safeImage(_ url: String) -> String {
    if url.hasPrefix("//") { return "https:" + url }
    return url.hasPrefix("data:image/") || ["http", "https"].contains(ParsedURL(url).scheme) ? url : ""
}

// MARK: - Formatting

private func humanize(_ value: Double, base: Double, units: [String], digits: Int) -> String {
    var value = value, unit = 0
    while value >= base, unit < units.count - 1 { value /= base; unit += 1 }
    return String(format: "%.\(digits)f", value) + units[unit]
}

/// Reads `5.5`, `5,5`, `1,000`, `1,234.56` and `1.234,56`. Nil if it is not clear which number is meant.
func parseNumber(_ text: String) -> Double? {
    guard let comma = text.lastIndex(of: ",") else { return Double(text) }
    if let point = text.lastIndex(of: ".") {
        return Double(point > comma ? text.replacing(",", with: "") : text.replacing(".", with: "").replacing(",", with: "."))
    }
    let hasThousands = text.wholeMatch(of: /[+-]?[1-9]\d{0,2}(?:,\d{3})+(?:[eE][+-]?\d+)?/) != nil
    return Double(text.replacing(",", with: hasThousands ? "" : "."))
}

func humanizeBytes(_ size: Double) -> String { humanize(size, base: 1024, units: [" B", " KB", " MB", " GB", " TB", " PB"], digits: 2) }
func humanizeNumber(_ value: Double) -> String { humanize(value, base: 1000, units: ["", "K", "M", "G", "T"], digits: 0) }

/// Seconds as h:mm:ss, like Python's str(timedelta).
func durationText(_ seconds: Double?) -> String {
    guard let seconds, seconds > 0, seconds < 1e9 else { return "" }
    let s = Int(seconds)
    return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
}

func formatDecimal(_ value: Double, digits: Int = 10) -> String {
    value.formatted(.number.precision(.fractionLength(0...digits)).locale(Locale(identifier: "en_US")))
}

func formatDate(_ date: Date, _ format: String, zone: TimeZone = .current) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = zone
    f.dateFormat = format
    return f.string(from: date)
}

private let dateFormats = [
    "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", "yyyy-MM-dd'T'HH:mm:ssXXXXX",
    "yyyy-MM-dd'T'HH:mm:ss.SSSSSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd",
    "yyyy-MM-dd HH:mm", "yyyy/MM/dd HH:mm", "MMMM d, yyyy", "MMM d, yyyy h:mm a zzz", "M/d/yyyy", "yyyy-MM", "yyyy",
    "EEE, d MMM yyyy HH:mm:ss zzz", "EEE,d MMM yyyy HH:mm:ss Z", "yyyy/MM/dd HH:mm:ss Z", "d MMM yyyy", "MMM d, yyyy",
]

func parseDate(_ text: String?) -> Date? {
    guard let text, !text.isEmpty else { return nil }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = .gmt
    for format in dateFormats {
        f.dateFormat = format
        if let date = f.date(from: text) { return date }
    }
    return nil
}

func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

/// Case-insensitive regex on the start of the text, groups as strings (nil when a group did not take part).
func match(_ pattern: String, _ text: String, anchored: Bool = true) -> [String?]? {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
          let m = regex.firstMatch(in: text, options: anchored ? .anchored : [], range: NSRange(text.startIndex..., in: text))
    else { return nil }
    return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
}
