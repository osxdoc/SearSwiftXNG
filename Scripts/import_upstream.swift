#!/usr/bin/env swift
// Refresh Sources/SearSwiftXNGKit/Assets/ from a SearXNG checkout: swift Scripts/import_upstream.swift <searxng-dir>
//
// Everything written here is taken from SearXNG (AGPL-3.0-or-later).
import Foundation

guard CommandLine.arguments.count == 2 else { fatalError("usage: swift Scripts/import_upstream.swift <searxng-dir>") }
typealias Object = [String: Any]
let files = FileManager.default
let checkout = URL(filePath: CommandLine.arguments[1]), src = checkout.appending(path: "searx"), data = src.appending(path: "data")
let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent(), out = root.appending(path: "Sources/SearSwiftXNGKit/Assets")

func text(_ path: String) throws -> String { try String(contentsOf: src.appending(path: path), encoding: .utf8) }
func load(_ name: String) throws -> Object { try JSONSerialization.jsonObject(with: Data(contentsOf: data.appending(path: name))) as! Object }
func dump(_ name: String, _ value: Any) throws {
    try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]).write(to: out.appending(path: name))
}
func copy(_ from: URL, _ to: URL) throws {
    try files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? files.removeItem(at: to)
    try files.copyItem(at: from, to: to)
}
func english(_ value: Any) -> String? { (value as? String ?? (value as? Object)?["en"] as? String).flatMap { $0.isEmpty ? nil : $0 } }

// the readable source of the minified JavaScript and CSS is in client/simple of this commit
let git = Process(), pipe = Pipe()
git.executableURL = URL(filePath: "/usr/bin/env")
git.arguments = ["git", "-C", checkout.path, "log", "-1", "--format=%H %cs"]
git.standardOutput = pipe
try git.run()
let commit = String(decoding: try pipe.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
git.waitUntilExit()
guard git.terminationStatus == 0, !commit.isEmpty else { fatalError("not a git checkout: \(checkout.path)") }
try "https://github.com/searxng/searxng/tree/\(commit)\n".write(to: out.appending(path: "UPSTREAM.txt"), atomically: true, encoding: .utf8)

// theme: CSS, JS and images, without source maps, the right-to-left variant and SearXNG's logo. Ours is in Assets/brand.
let theme = src.appending(path: "static/themes/simple")
let logos: Set = ["img/searxng.png", "img/searxng.svg", "img/favicon.png", "img/favicon.svg", "img/192.png", "img/512.png"]
let themeFiles = try files.subpathsOfDirectory(atPath: theme.path)
try? files.removeItem(at: out.appending(path: "static"))
for path in themeFiles where !path.contains("-rtl") && !path.contains("rss") && !path.hasSuffix(".map") && !logos.contains(path) {
    let file = theme.appending(path: path)
    if try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true { try copy(file, out.appending(path: "static/themes/simple/" + path)) }
}
try copy(checkout.appending(path: "LICENSE"), root.appending(path: "LICENSE"))
try copy(data.appending(path: "external_bangs.json"), out.appending(path: "external_bangs.json"))

let icons = try text("templates/simple/icons.html").matches(of: #/(?m)^\s*'([\w-]+)' ?: ?'(<svg.*?</svg>)'/#).map { (String($0.1), String($0.2)) }
try dump("icons.json", Dictionary(icons) { $1 })

// lines like ('de-AT', 'Deutsch', 'Österreich', 'German', '\U0001f1e6\U0001f1f9'),
let locales = try text("sxng_locales.py").matches(of: #/(?m)^    \('([^']*)', '([^']*)', '([^']*)', '([^']*)', '([^']*)'\),$/#).map { line in
    let flag = line.5.split(separator: "\\U").compactMap { UInt32($0, radix: 16).flatMap(Unicode.Scalar.init) }.map(String.init).joined()
    return [line.1, line.2, line.3, line.4].map(String.init) + [flag]
}
guard icons.count > 20, locales.count > 50 else { fatalError("SearXNG has changed the format of icons.html or sxng_locales.py") }
try dump("locales.json", locales)

let traits = try load("engine_traits.json"), keep: Set = ["all_locale", "languages", "regions", "custom"]
let used = ["duckduckgo", "startpage", "bing", "wikipedia", "dailymotion", "sepiasearch"]
try dump("traits.json", Dictionary(uniqueKeysWithValues: used.map { ($0, (traits[$0] as! Object).filter { keep.contains($0.key) }) }))

let currencies = try load("currencies.json")
try dump("currencies.json", [
    // Wikidata is open to everyone: somebody has entered an account number as the name of a currency
    "names": (currencies["names"] as! Object).filter { $0.key.count(where: \.isNumber) < 10 }.mapValues { ($0 as? [Any])?.last ?? $0 },
    "iso4217": Dictionary(uniqueKeysWithValues: (currencies["iso4217"] as! [String: Object]).map { ($0, $1["en"] ?? $0) }),
])

try dump("wikidata_labels.json", load("wikidata_properties.json").compactMapValues(english))
// the unit converter takes the last match, so the order counts. JSONDecoder reads the factors exactly, JSONSerialization does not.
struct Unit: Decodable { var symbol: String?, si_name: String?, to_si_factor: Double? }
let units = try JSONDecoder().decode([String: Unit].self, from: Data(contentsOf: data.appending(path: "wikidata_units.json")))
try dump("wikidata_units.json", units.sorted { $0.key < $1.key }.compactMap { _, unit -> [Any]? in
    guard let symbol = unit.symbol, !symbol.isEmpty, let factor = unit.to_si_factor, factor != 0 else { return nil }
    return [symbol, unit.si_name ?? NSNull(), factor]
})
try dump("osm_labels.json", (load("osm_keys_tags.json")["keys"] as! Object).compactMapValues { $0 is Object ? english($0) : nil })

let descriptions = try load("engine_descriptions.json") as! [String: Object]
try dump("engine_descriptions.json", descriptions["en"]!.mapValues { value -> Any in
    var value = value
    // ["wikipedia:de", "ref"] points to the text in another language
    if let pair = value as? [String], pair[1] == "ref" {
        let target = pair[0].split(separator: ":").map(String.init)
        value = descriptions[target[1]]![target[0]]!
    }
    return value is String ? [value, "wikipedia"] : value
})
