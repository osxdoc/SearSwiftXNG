import Foundation

/// User settings, stored in cookies like SearXNG does. Nothing is kept on the server.
struct Preferences: Sendable, Equatable {
    static let defaults = [
        "language": "auto", "autocomplete": "duckduckgo", "image_proxy": "0", "method": "GET", "safesearch": "0", "results_on_new_tab": "0", "simple_style": "auto",
        "center_alignment": "0", "query_in_title": "0", "search_on_category_select": "1", "hotkeys": "default", "url_formatting": "pretty",
    ]
    private static let booleans = Set(["image_proxy", "results_on_new_tab", "center_alignment", "query_in_title", "search_on_category_select"])
    private static let choices: [String: [String]] = [
        "autocomplete": [""] + Autocomplete.backends.map(\.name), "method": ["GET", "POST"], "safesearch": ["0", "1", "2"],
        "simple_style": ["", "auto", "light", "dark", "black"], "hotkeys": ["default", "vim"], "url_formatting": ["pretty", "full", "host"],
    ]

    private(set) var values = Preferences.defaults
    private(set) var categories = ["general"]
    /// `name__category` like in SearXNG's cookies
    private(set) var engines: [String: Bool] = Preferences.defaultEngines
    private(set) var plugins: [String: Bool] = Preferences.defaultPlugins
    /// Cookies only have what differs from these
    private var baseEngines = Preferences.defaultEngines, basePlugins = Preferences.defaultPlugins

    private static let defaultPlugins = Dictionary(uniqueKeysWithValues: Plugins.all.map { ($0.id, $0.active) })
    private static let defaultEngines = Dictionary(uniqueKeysWithValues: EngineRegistry.all.flatMap { engine in
        engine.categories.filter { (EngineRegistry.tabs + [EngineRegistry.other]).contains($0) }.map { ("\(engine.name)__\($0)", !engine.disabled) }
    })

    subscript(name: String) -> String { values[name] ?? "" }

    mutating func set(engine: String, on: Bool) { for key in engines.keys where key.hasPrefix(engine + "__") { engines[key] = on } }
    mutating func set(plugin: String, on: Bool) { if plugins[plugin] != nil { plugins[plugin] = on } }

    /// The same choices as a starting point for the visitors of the server, who can change them for themselves.
    var asDefaults: Preferences {
        var copy = self
        (copy.baseEngines, copy.basePlugins) = (engines, plugins)
        return copy
    }

    func isOn(_ name: String) -> Bool { values[name] == "1" }

    var enabledPlugins: Set<String> { Set(plugins.filter(\.value).keys) }

    var disabledEngines: Set<EngineRef> {
        Set(engines.filter { !$0.value }.keys.map { let p = $0.components(separatedBy: "__"); return EngineRef(name: p[0], category: p[1]) })
    }

    /// Tabs with at least one active engine.
    var visibleCategories: [String] {
        let active = engines.filter(\.value).keys.map { $0.components(separatedBy: "__")[1] }
        return EngineRegistry.tabs.filter(active.contains)
    }

    func selectedCategories(_ form: [String: String]) -> [String] {
        SearchQuery.categories(in: form).nonEmpty ?? categories.nonEmpty ?? ["general"]
    }

    /// Reads cookies or request parameters. Returns false if a value was invalid, valid ones still apply.
    @discardableResult
    mutating func parse(_ input: [String: String]) -> Bool {
        var valid = true
        for (name, value) in input where Self.defaults[name] != nil {
            if name == "language" {
                let code = value.replacing("_", with: "-")
                if ["all", "auto"].contains(code) || SearchLocale.all.contains(where: { $0.tag == code }) { values[name] = code }
            } else if Self.booleans.contains(name) {
                if let on = ["1": "1", "on": "1", "True": "1", "0": "0", "off": "0", "False": "0"][value] { values[name] = on } else { valid = false }
            } else if Self.choices[name]?.contains(value) == true { values[name] = value } else { valid = false }
        }
        if let list = input["categories"] { categories = list.split(separator: ",").map(String.init).filter { EngineRegistry.inCategory($0) != nil } }
        Self.apply(input["disabled_engines"], false, to: &engines); Self.apply(input["enabled_engines"], true, to: &engines)
        Self.apply(input["disabled_plugins"], false, to: &plugins); Self.apply(input["enabled_plugins"], true, to: &plugins)
        return valid
    }

    private static func apply(_ list: String?, _ value: Bool, to choices: inout [String: Bool]) {
        for key in (list ?? "").split(separator: ",").map(String.init) where choices[key] != nil { choices[key] = value }
    }

    /// Reads the form of the preferences page, where missing checkboxes mean "off" and engine and plugin checkboxes mean "disabled".
    mutating func parse(form: [String: String]) {
        var form = form
        for name in Self.booleans where form[name] == nil { form[name] = "0" }
        form["categories"] = form.keys.filter { $0.hasPrefix("category_") }.map { String($0.dropFirst(9)) }.sorted().joined(separator: ",")
        parse(form)
        for key in engines.keys { engines[key] = form["engine_" + key.replacing(" ", with: "_")] == nil }
        for key in plugins.keys { plugins[key] = form["plugin_" + key] == nil }
    }

    var cookies: [String: String] {
        var cookies = values
        cookies["categories"] = categories.joined(separator: ",")
        let changed = { (now: [String: Bool], before: [String: Bool], on: Bool) in now.filter { $0.value == on && before[$0.key] != on }.keys.sorted().joined(separator: ",") }
        cookies["disabled_engines"] = changed(engines, baseEngines, false)
        cookies["enabled_engines"] = changed(engines, baseEngines, true)
        cookies["disabled_plugins"] = changed(plugins, basePlugins, false)
        cookies["enabled_plugins"] = changed(plugins, basePlugins, true)
        return cookies
    }

    // MARK: `preferences` URL parameter: urlencoded, zlib compressed, base64

    var encoded: String {
        let text = cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.percentEncoded)" }.joined(separator: "&")
        let data = Data(text.utf8)
        guard let deflated = try? (data as NSData).compressed(using: .zlib) else { return "" }
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        let checksum = withUnsafeBytes(of: (b << 16 | a).bigEndian) { Data($0) }
        return (Data([0x78, 0x9C]) + (deflated as Data) + checksum).base64EncodedString().replacing("+", with: "-").replacing("/", with: "_")
    }

    mutating func parse(encoded: String) -> Bool {
        let base64 = encoded.replacing("-", with: "+").replacing("_", with: "/")
        // the size limit keeps a crafted link from expanding to gigabytes
        guard base64.count < 16384, let data = Data(base64Encoded: base64), data.count > 6,
              let text = try? (Data(data.dropFirst(2).dropLast(4)) as NSData).decompressed(using: .zlib) as Data else { return false }
        return parse(Dictionary(formDecode(String(decoding: text, as: UTF8.self))) { $1 })
    }
}

extension Array { var nonEmpty: Self? { isEmpty ? nil : self } }

/// Suggestions while typing (port of searx/autocomplete.py).
enum Autocomplete {
    typealias Backend = (name: String, url: @Sendable (String, String) -> String, parse: @Sendable (String) -> [String])

    /// Most services answer with OpenSearch suggestions: ["query", ["suggestion", ...]]
    private static let openSearch: @Sendable (String) -> [String] = { JSON(text: $0)?[1].array.map(\.text) ?? [] }

    static let backends: [Backend] = [
        ("360search", { q, _ in "https://sug.so.360.cn/suggest?format=json&word=\(q)" }, { JSON(text: $0)?["result"].array.map(\.["word"].text) ?? [] }),
        ("baidu", { q, _ in "https://www.baidu.com/sugrec?ie=utf-8&json=1&prod=pc&wd=\(q)" }, { JSON(text: $0)?["g"].array.map(\.["q"].text) ?? [] }),
        ("bing", { q, _ in "https://www.bing.com/AS/Suggestions?csr=1&cvid=\(UUID().uuidString.replacing("-", with: ""))&qry=\(q)" },
         { JSON(text: $0)?["s"].array.map { $0["q"].text.replacing("\u{e000}", with: "").replacing("\u{e001}", with: "") } ?? [] }),
        ("brave", { q, _ in "https://search.brave.com/api/suggest?q=\(q)" }, openSearch),
        ("duckduckgo", { q, l in "https://duckduckgo.com/ac/?type=list&q=\(q)&kl=\(DuckDuckGo.traits.region(l) ?? "wt-wt")" }, openSearch),
        ("google", { q, l in "https://www.google.com/complete/search?client=gws-wiz&hl=\(l == "all" ? "en" : l)&q=\(q)" }, { text in
            guard let a = text.firstIndex(of: "["), let b = text.lastIndex(of: "]") else { return [] }
            return JSON(text: text[a...b])?[0].array.map { htmlToText($0[0].text) } ?? []
        }),
        ("mwmbl", { q, _ in "https://api.mwmbl.org/search/complete?q=\(q)" }, { openSearch($0).filter { !$0.hasPrefix("go: ") && !$0.hasPrefix("search: ") } }),
        ("qwant", { q, l in "https://api.qwant.com/v3/suggest?version=2&locale=\(l.contains("-") ? l.replacing("-", with: "_") : "en_US")&q=\(q)" },
         { JSON(text: $0)?["data"]["items"].array.map(\.["value"].text) ?? [] }),
        ("startpage", { q, _ in "https://www.startpage.com/suggestions?format=opensearch&segment=startpage.defaultffx&lui=english&q=\(q)" }, openSearch),
        ("wikipedia", { q, l in "https://\(Wikipedia.site(l).host)/w/api.php?action=opensearch&format=json&formatversion=2&namespace=0&limit=10&search=\(q)" }, openSearch),
        ("yandex", { q, _ in "https://suggest.yandex.com/suggest-ff.cgi?part=\(q)" }, openSearch),
    ]

    static func complete(_ query: String, backend: String, locale: String) async -> [String] {
        guard let backend = backends.first(where: { $0.name == backend }) else { return [] }
        let key = "complete \(backend.name) \(locale) \(query)"
        if let known = await EngineCache.shared.get(key) { return known.split(separator: "\n").map(String.init) }
        // Wikimedia asks API clients to name themselves
        let headers = backend.name == "wikipedia" ? ["User-Agent": HTTPClient.honest] : [:]
        let host = EngineRegistry.byName[backend.name]?.host ?? backend.name
        guard await EngineStatus.shared.allowsSuggestions(host) else { return [] }
        let answer: String
        do {
            answer = try await withTimeout(3) { try await HTTPClient().get(backend.url(query.percentEncoded, locale), headers: headers).text }
        } catch {
            if !Task.isCancelled { await EngineStatus.shared.suggestionsFailed(host, EngineError(error)) }
            return []
        }
        let words = backend.parse(answer).map(\.collapsed).filter { !$0.isEmpty }
        // Suggestions reveal what was typed, so they stay in memory only.
        if !words.isEmpty { await EngineCache.shared.set(key, words.joined(separator: "\n"), seconds: 600, persistent: false) }
        return words
    }
}
