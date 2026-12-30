import CryptoKit
import Foundation

/// Everything a page needs to know about the current request.
struct PageContext: Sendable {
    var preferences: Preferences
    /// `http://127.0.0.1:8888/`
    var baseURL: String
    var form: [String: String] = [:]
    var cookies: [String: String] = [:]
    var errors: [String] = []

    var language: String { form["language"] ?? preferences["language"] }
    var method: String { preferences["method"] }
}

/// The HTML of SearXNG's "simple" theme. Element ids and classes must stay as they are, its CSS and JavaScript rely on them.
struct Pages {
    private static let icons = Assets.json("icons.json")
    private static let secret = SymmetricKey(size: .bits256)

    let context: PageContext
    private var preferences: Preferences { context.preferences }

    init(_ context: PageContext) { self.context = context }

    // MARK: Helpers

    private func e(_ text: String) -> String { text.htmlEscaped }

    static func icon(_ name: String, _ size: String = "") -> String {
        icons[name].text.replacing("__jinja_class_placeholder__", with: "sxng-icon-set" + (size.isEmpty ? "" : "-" + size))
    }

    private func big(_ name: String) -> String { Self.icon(name, "big") }
    private func small(_ name: String) -> String { Self.icon(name, "small") }

    private var linkTarget: String { preferences.isOn("results_on_new_tab") ? "target=\"_blank\" rel=\"noopener noreferrer\"" : "rel=\"noreferrer\"" }

    private func link(_ url: String, _ html: String, _ cssClass: String = "") -> String {
        let url = safeLink(url)
        return url.isEmpty ? html : "<a href=\"\(e(url))\" \(cssClass.isEmpty ? "" : "class=\"\(cssClass)\" ")\(linkTarget)>\(html)</a>"
    }

    static func signature(_ url: String) -> String { hex(HMAC<SHA256>.authenticationCode(for: Data(url.utf8), using: secret)) }

    /// Shows that a change of the settings comes from our own page, other websites can not read it.
    static let settingsToken = signature("settings")

    static func isSigned(_ url: String, _ signature: String) -> Bool {
        guard signature.utf8.count == 64 else { return false }
        let bytes = stride(from: 0, to: signature.utf8.count - 1, by: 2).compactMap { UInt8(signature.dropFirst($0).prefix(2), radix: 16) }
        return HMAC<SHA256>.isValidAuthenticationCode(bytes, authenticating: Data(url.utf8), using: secret)
    }

    /// Image address for the page, through our own server if the user wants that.
    private func image(_ url: String) -> String {
        let url = safeImage(url)
        guard preferences.isOn("image_proxy"), !url.isEmpty, !url.hasPrefix("data:") else { return e(url) }
        return e("/image?url=\(url.percentEncoded)&h=\(Self.signature(url))")
    }

    private func hidden(_ name: String, _ value: String) -> String { "<input type=\"hidden\" name=\"\(e(name))\" value=\"\(e(value))\">" }

    private func select(_ name: String, _ options: [(value: String, label: String)], selected: String, attributes: String = "") -> String {
        "<select name=\"\(name)\" \(attributes)>" + options.map {
            "<option value=\"\(e($0.value))\"\($0.value == selected ? " selected=\"selected\"" : "")>\(e($0.label))</option>"
        }.joined() + "</select>"
    }

    private func languageOptions(auto: String) -> [(value: String, label: String)] {
        [("all", "Default language [all]"), ("auto", auto)] + SearchLocale.all.sorted { $0.name < $1.name }.map {
            ($0.tag, "\($0.name)\($0.country.isEmpty ? "" : "-" + $0.country) [\($0.tag)] \($0.flag)")
        }
    }

    // MARK: Frame

    private func frame(_ endpoint: String, title: String = "", head: String = "", header: Bool = false, _ content: String) -> String {
        let settings: JSON = [
            "plugins": .strings(preferences.enabledPlugins.sorted()), "autocomplete": .string(preferences["autocomplete"]), "autocomplete_min": 4,
            "method": .string(context.method), "translations": Self.translations, "search_on_category_select": .bool(preferences.isOn("search_on_category_select")),
            "hotkeys": .string(preferences["hotkeys"]), "url_formatting": .string(preferences["url_formatting"]), "theme_static_path": "/static/themes/simple",
            "results_on_new_tab": .bool(preferences.isOn("results_on_new_tab")), "favicon_resolver": "", "query_in_title": .bool(preferences.isOn("query_in_title")),
            "safesearch": .int(Int(preferences["safesearch"]) ?? 0), "theme": "simple", "doi_resolver": "",
        ]
        let errors = context.errors.isEmpty ? "" : """
        <div class="dialog-error" role="alert"><a href="#" class="close" aria-label="close" title="close">×</a><ul>\(context.errors.map { "<li>\(e($0))</li>" }.joined())</ul></div>
        """
        let style = preferences["simple_style"].isEmpty ? "auto" : preferences["simple_style"]
        return """
        <!DOCTYPE html>
        <html class="no-js theme-\(style) center-alignment-\(preferences.isOn("center_alignment") ? "yes" : "no")" lang="en">
        <head>
          <meta charset="UTF-8">
          <meta name="endpoint" content="\(endpoint)">
          <meta name="description" content="SearSwiftXNG — a privacy-respecting, open metasearch engine">
          <meta name="generator" content="SearSwiftXNG/\(SearXNG.version)">
          <meta name="referrer" content="no-referrer">
          <meta name="robots" content="noarchive">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>\(title.isEmpty ? "" : e(title) + " - ")SearSwiftXNG</title>
          <script type="module" src="/static/themes/simple/sxng-core.min.js" client_settings="\(settings.data.base64EncodedString())"></script>
          \(head)
          <link rel="stylesheet" href="/static/themes/simple/sxng-ltr.min.css" type="text/css" media="screen">
          <noscript><link rel="stylesheet" href="/static/themes/simple/sxng-noscript.min.css" type="text/css"></noscript>
          <link title="SearSwiftXNG" type="application/opensearchdescription+xml" rel="search" href="/opensearch.xml">
          <link rel="icon" href="/brand/icon-192.png" sizes="192x192">
          <link rel="icon" href="/brand/icon.svg" type="image/svg+xml">
          <link rel="manifest" href="/manifest.json">
        </head>
        <body class="\(endpoint)_endpoint">
          <main id="main_\(endpoint)" class="\(header ? "page_with_header" : "")">
            \(errors)
            <nav id="links_on_top">
              \(endpoint == "info" ? "" : "<a href=\"/info/en/about\" class=\"link_on_top_about\">\(big("information-circle"))<span>About</span></a>")
              \(endpoint == "preferences" ? "" : "<a href=\"/preferences\" class=\"link_on_top_preferences\">\(big("settings"))<span>Preferences</span></a>")
            </nav>
            \(header ? "<a href=\"/\"><img class=\"logo\" src=\"/brand/icon.svg\" alt=\"SearSwiftXNG\"></a>" : "")
            \(content)
          </main>
          <footer><p>
            <a href="/info/en/about">SearSwiftXNG</a> - \(SearXNG.version) — a privacy-respecting, open metasearch engine<br>
            <a href="\(SearXNG.sourceURL)">Source code</a> | <a href="/stats">Engine stats</a> | <a href="/info/en/about">About and licenses</a>
          </p></footer>
        </body>
        </html>
        """
    }

    private static let translations: JSON = [
        "no_item_found": "No item found", "Source": "Source", "error_loading_next_page": "Error loading the next page", "close": "close",
        "hotkeys_navigation_title": "How to navigate SearSwiftXNG with hotkeys", "hotkeys_category_control": "Control", "hotkeys_category_results": "Results",
        "hotkeys_category_navigation": "Navigation", "hotkeys_category_other": "Other", "hotkeys_remove_focus": "remove focus from the focused input",
        "hotkeys_copy_url": "copy url of the selected result to the clipboard", "hotkeys_toggle_help": "toggle help window", "hotkeys_focus_search": "focus on the search input",
        "hotkeys_next_page": "go to next page", "hotkeys_open_result": "open search result", "hotkeys_previous_page": "go to previous page",
        "hotkeys_reload_page": "reload page from the server", "hotkeys_open_new_tab": "open the result in a new tab", "hotkeys_select_previous": "select previous search result",
        "hotkeys_select_next": "select next search result", "hotkeys_page_up": "scroll one page up", "hotkeys_half_page_down": "scroll half a page down",
        "hotkeys_page_down": "scroll one page down", "hotkeys_scroll_top": "scroll to the top of the page", "hotkeys_half_page_up": "scroll half a page up",
        "hotkeys_scroll_bottom": "scroll to the bottom of the page",
    ]

    // MARK: Search form

    private func searchBox(_ query: String, button: String = "") -> String {
        """
        <div id="search_view"><div class="search_box">
          <input id="q" name="q" type="text" placeholder="Search for..." tabindex="1" autocomplete="off" autocapitalize="none" spellcheck="false" autocorrect="off" dir="auto" value="\(e(query))">
          <button id="clear_search" type="reset" aria-label="clear" class="hide_if_nojs"><span>\(big("close"))</span></button>
          <button id="send_search" type="submit" \(button) aria-label="search"><span class="hide_if_nojs">\(big("search"))</span><span class="show_if_nojs">search</span></button>
          <div class="autocomplete hide_if_nojs"><ul></ul></div>
        </div></div>
        """
    }

    private var timeoutField: String { context.form["timeout_limit"].map { hidden("timeout_limit", $0) } ?? "" }

    func index() -> String {
        let categories = preferences.selectedCategories(context.form)
        return frame("index", """
        <div class="index">
          <div style="text-align:center;margin:4rem auto 1.5rem"><img src="/brand/icon.svg" alt="" width="96" height="96"><h1 style="display:block;visibility:visible;font-size:2rem;margin:.75rem 0 0">SearSwiftXNG</h1></div>
          <form id="search" method="\(context.method)" action="/search" role="search">
            <div id="search_header">\(searchBox(""))</div>
            \(categories.map { hidden("category_" + $0, "1") }.joined())
            \(hidden("language", context.language))\(hidden("time_range", ""))\(hidden("safesearch", preferences["safesearch"]))\(hidden("theme", "simple"))\(timeoutField)
          </form>
        </div>
        """)
    }

    private static let categoryIcons = [
        "files": "file-tray-full", "general": "search", "images": "image", "it": "layers", "map": "location", "music": "musical-notes", "news": "newspaper",
        "science": "school", "social media": "people", "videos": "play",
    ]

    private func categories(selected: [String], buttons: Bool) -> String {
        let items = preferences.visibleCategories.map { category in
            let id = category.replacing(" ", with: "_"), icon = big(Self.categoryIcons[category] ?? "globe"), on = selected.contains(category)
            return buttons
                ? "<button type=\"submit\" name=\"category_\(category)\" class=\"category category_button \(on ? "selected" : "")\">\(icon)<div class=\"category_name\">\(category)</div></button>"
                : "<div class=\"category category_checkbox\"><input type=\"checkbox\" id=\"checkbox_\(id)\" name=\"category_\(category)\"\(on ? " checked=\"checked\"" : "")><label for=\"checkbox_\(id)\" class=\"tooltips\">\(icon)<div class=\"category_name\">\(category)</div></label></div>"
        }.joined(separator: "\n")
        return "<div id=\"categories\" class=\"search_categories\"><div id=\"categories_container\">\(items)\(buttons ? "<input name=\"categories\" id=\"selected-categories\" type=\"hidden\">" : "")</div></div>"
    }

    // MARK: Results

    func results(_ query: SearchQuery, _ container: ResultContainer) -> String {
        let results = container.ordered(), typed = context.form["q"] ?? "", raw = RawTextQuery(typed)
        let templates = Set(results.map(\.template)), only = templates.count == 1 ? "only_template_" + results[0].template.replacing(".html", with: "") : ""
        let buttons = preferences.isOn("search_on_category_select")
        let common = query.categories.map { hidden("category_" + $0, "1") }.joined() + hidden("language", query.selectedLocale) + hidden("time_range", query.timeRange ?? "")
            + hidden("safesearch", String(query.safesearch)) + hidden("theme", "simple") + timeoutField
        let form = { (cssClass: String, inner: String) in "<form method=\"\(context.method)\" action=\"/search\" class=\"\(cssClass)\">\(inner)\(common)</form>" }

        var list = "", previous: String?
        for (i, result) in results.enumerated() {
            if only.isEmpty, result.template != previous {
                list += (previous == nil ? "" : "</div>") + "<div class=\"template_group_\(result.template.replacing(".html", with: ""))\">"
                previous = result.template
            }
            list += article(result, index: i + 1, query: query.query)
        }
        if previous != nil { list += "</div>" }
        if results.isEmpty, container.answers.isEmpty { list = noResults(query, container) }

        let suggestions = container.suggestions.isEmpty ? "" : """
        <div id="suggestions" role="complementary" aria-labelledby="suggestions-title"><details class="sidebar-collapsible"><summary class="title" id="suggestions-title">Suggestions</summary><ul class="wrapper">
        \(container.suggestions.map { "<li>" + form("", hidden("q", raw.fullQuery(replacingTerms: $0)) + "<input type=\"submit\" class=\"suggestion\" role=\"link\" value=\"\(e($0))\">") + "</li>" }.joined())</ul></details></div>
        """
        let infoboxes = container.infoboxes.isEmpty ? "" : """
        <div id="infoboxes"><details open class="sidebar-collapsible"><summary class="title">Info</summary>\(container.orderedInfoboxes.map(infobox).joined())</details></div>
        """
        let answers = container.answers.isEmpty ? "" : """
        <div id="answers" role="complementary" aria-labelledby="answers-title"><h4 class="title" id="answers-title">Answers : </h4>\(container.answers.map { "<div class=\"answer\">\(answer($0))</div>" }.joined())</div>
        """
        let rss = context.baseURL + "search?" + formEncode(["q": typed, "categories": query.categories.joined(separator: ","), "pageno": String(query.pageno),
                                                            "time_range": query.timeRange ?? "", "language": query.selectedLocale, "safesearch": String(query.safesearch), "format": "rss"])

        return frame("results", title: preferences.isOn("query_in_title") ? typed : "",
                     head: "<link rel=\"alternate\" type=\"application/rss+xml\" title=\"SearSwiftXNG search: \(e(typed))\" href=\"\(e(rss))\">", """
        <form id="search" method="\(context.method)" action="/search" role="search">
          <div id="search_header">
            <a id="search_logo" href="/" tabindex="0" title="Display the front page"><img src="/brand/icon.svg" alt="SearSwiftXNG" width="32" height="32"></a>
            \(searchBox(typed, button: buttons && !query.categories.isEmpty ? "name=\"category_\(e(query.categories[0].replacing(" ", with: "_")))\"" : ""))
            \(categories(selected: query.categories, buttons: buttons))
          </div>
          <div class="search_filters">
            \(select("language", languageOptions(auto: "Auto-detect (\(query.locale))"), selected: query.selectedLocale, attributes: "class=\"language\" id=\"language\" aria-label=\"Search language\""))
            \(select("time_range", [("", "Anytime"), ("day", "Last day"), ("week", "Last week"), ("month", "Last month"), ("year", "Last year")], selected: query.timeRange ?? "", attributes: "class=\"time_range\" id=\"time_range\" aria-label=\"Time range\""))
            \(select("safesearch", [("2", "SafeSearch: Strict"), ("1", "SafeSearch: Moderate"), ("0", "SafeSearch: None")], selected: String(query.safesearch), attributes: "class=\"safesearch\" id=\"safesearch\" aria-label=\"SafeSearch\""))
          </div>
          \(hidden("theme", "simple"))\(timeoutField)
        </form>
        <div id="results" class="\(only)">
          \(answers)
          <div id="sidebar">
            \(infoboxes)\(suggestions)\(engineMessages(results.isEmpty && container.answers.isEmpty, container))
            \(context.method == "POST" ? searchURL(typed, query) : "")
            <div id="apis" role="complementary" aria-labelledby="apis-title"><details class="sidebar-collapsible"><summary class="title" id="apis-title">Download results</summary><div class="wrapper">
            \(["csv", "json", "rss"].map { "<div class=\"left\">" + form("", hidden("q", typed) + hidden("pageno", String(query.pageno)) + hidden("format", $0) + "<input type=\"submit\" role=\"link\" value=\"\($0)\">") + "</div>" }.joined())
            </div></details></div>
            <div id="sidebar-end-collapsible"></div>
          </div>
          <div id="urls" role="main">\(list)</div>
          <div id="backToTop"><a href="#" aria-label="Back to top">\(small("navigate-up"))</a></div>
          \(container.paging ? pagination(typed, query, hasResults: !results.isEmpty, data: container.engineData, form: form) : "")
        </div>
        """)
    }

    private func pagination(_ typed: String, _ query: SearchQuery, hasResults: Bool, data: [String: [String: String]], form: (String, String) -> String) -> String {
        let data = data.sorted { $0.key < $1.key }.flatMap { engine, values in values.sorted { $0.key < $1.key }.map { hidden("engine_data-\(engine)-\($0.key)", $0.value) } }.joined()
        // engines mean the next page with it
        let page = { (n: Int) in hidden("q", typed) + hidden("pageno", String(n)) + (n == query.pageno + 1 ? data : "") }
        let first = query.pageno > 5 ? query.pageno - 4 : 1
        return """
        <nav id="pagination" role="navigation">
        \(query.pageno > 1 ? form("previous_page", page(query.pageno - 1) + "<div class=\"left\"><button role=\"link\" type=\"submit\">\(small("navigate-left")) Previous page</button></div>") : "")
        \(hasResults ? form("next_page", page(query.pageno + 1) + "<div class=\"right\"><button role=\"link\" type=\"submit\">Next page \(small("navigate-right"))</button></div>") : "")
        <div class="numbered_pagination">
        \((first..<first + 10).map { n in form("page_number", page(n) + (n == query.pageno ? "<input role=\"link\" class=\"page_number_current\" type=\"button\" value=\"\(n)\">" : "<input role=\"link\" class=\"page_number\" type=\"submit\" value=\"\(n)\">")) }.joined())
        </div></nav>
        """
    }

    private func noResults(_ query: SearchQuery, _ container: ResultContainer) -> String {
        let page = query.pageno, noTimeRange = container.noEngineFits && query.timeRange != nil && page == 1
        let tips = noTimeRange
            ? ["Choose \"Anytime\" (above).", "Turn on engines with a time range in the preferences: <a href=\"/preferences\">/preferences</a>"]
            : page == 1
            ? ["Refresh the page.", "Search for another query or select another category (above).", "Change the search engine used in the preferences: <a href=\"/preferences\">/preferences</a>"]
            : ["Search for another query or select another category.", "Go back to the previous page using the previous page button."]
        return """
        <div class="dialog-error-block" role="alert"><p><strong>\(page == 1 ? "Sorry!" : "")</strong></p>
        <p>\(noTimeRange ? "None of the active search engines here can filter by time." : page == 1 ? "No results were found." : "There are no more results.") You can try to:</p><ul>\(tips.map { "<li>\($0)</li>" }.joined())</ul></div>
        """
    }

    private func engineMessages(_ empty: Bool, _ container: ResultContainer) -> String {
        let timings = container.timings.sorted { $0.total > $1.total }, slowest = timings.first?.total ?? 0
        let link = { (name: String) in "<td class=\"engine-name\"><a href=\"/stats?engine=\(name.percentEncoded)\">\(e(name))</a></td>" }
        let rows = container.unresponsive.map { "<tr>\(link($0.engine))<td class=\"response-error\">\(e($0.message))</td></tr>" } + timings.map {
            "<tr>\(link($0.engine))<td class=\"response-time\"><div class=\"bar-chart-value\">\(String(format: "%.1f", $0.total))</div><div class=\"bar-chart-graph\" aria-hidden=\"true\"><div class=\"bar-chart-bar bar\(Int((100 * $0.total / max(slowest, 0.001)).rounded()))\"></div></div></td></tr>"
        }
        let open = empty || timings.isEmpty
        return """
        <div id="engines_msg"><details class="sidebar-collapsible"\(open ? " open" : "")><summary class="title" id="engines_msg-title">\(open ? "Messages from the search engines" : "Response time: \(String(format: "%.1f", slowest)) seconds")</summary>
        <table class="engine-stats" id="engines_msg-table">\(rows.joined())</table></details></div>
        """
    }

    private func searchURL(_ typed: String, _ query: SearchQuery) -> String {
        let args = formEncode(["q": typed, "language": query.selectedLocale, "time_range": query.timeRange ?? "", "safesearch": String(query.safesearch),
                               "pageno": query.pageno > 1 ? String(query.pageno) : nil, "categories": query.categories.joined(separator: ",").nonEmpty])
        return """
        <div id="search_url" role="complementary" aria-labelledby="search_url-title"><details class="sidebar-collapsible"><summary class="title" id="search_url-title">Search URL</summary>
        <button id="copy_url" type="button" class="button" data-copied-text="Copied">Copy</button><div class="selectable_url"><pre>\(e(context.baseURL + "search?" + args))</pre></div></details></div>
        """
    }

    private func answer(_ answer: Answer) -> String {
        let source = { (label: String) in answer.url.isEmpty ? "<span class=\"answer-url\">\(e(label))</span>" : link(answer.url, e(label), "answer-url") }
        switch answer.template {
        case "answer/translations.html":
            let items = answer.extra["translations"]?.array ?? []
            let lists = { (item: JSON) in
                [("Examples", "examples"), ("Definitions", "definitions"), ("Synonyms", "synonyms")].map { title, key in
                    item[key].array.isEmpty ? "" : "<div>\(title)</div><ul>\(item[key].array.map { "<li>\(e($0.text))</li>" }.joined())</ul>"
                }.joined()
            }
            return "<details class=\"answer-translations\"><summary>\(e(answer.answer))</summary><dl>\(items.map { "<dt>\(e($0["text"].text))</dt><dd>\(lists($0))</dd>" }.joined())</dl></details>\(source(answer.engine))"
        case "answer/weather.html":
            let table = { (data: JSON) in
                """
                <table><colgroup><col span="1" class="title"><col span="1" class="measured"><col span="1" class="title"><col span="1" class="measured"></colgroup><tbody>
                <tr><td>Temperature:</td><td>\(e(data["temperature"].text))</td><td>Feels Like:</td><td>\(e(data["feels_like"].text))</td></tr>
                <tr><td>Wind:</td><td>\(e(data["wind"].text))</td><td>Pressure:</td><td>\(e(data["pressure"].text))</td></tr>
                <tr><td>Humidity:</td><td>\(e(data["humidity"].text))</td><td></td><td></td></tr></tbody></table>
                """
            }
            let now = answer.extra["current"] ?? .null
            let forecasts = (answer.extra["forecasts"]?.array ?? []).map { "<div class=\"summary\">\(e($0["title"].text)) \(e($0["condition"].text))</div>\(table($0))" }.joined()
            return "<details class=\"weather\"><summary><div class=\"summary\">\(e(now["title"].text)): \(e(now["condition"].text))</div>\(table(now))</summary><div class=\"weather-forecast\"><div class=\"answer-weather-forecasts\">\(forecasts)</div></div></details>\(source(answer.extra["service"]?.text ?? ""))"
        default:
            return "<span>\(e(answer.answer))</span>" + (answer.url.isEmpty ? "" : link(answer.url, e(ParsedURL(answer.url).netloc), "answer-url"))
        }
    }

    private func infobox(_ box: Infobox) -> String {
        let image = box.imgSrc.isEmpty ? "" : "<img src=\"\(image(box.imgSrc))\" title=\"\(e(box.title))\" alt=\"\(e(box.title))\">"
        let attributes = box.attributes.isEmpty ? "" : "<div class=\"attributes\">\(box.attributes.map { "<dl><dt><bdi>\(e($0.label)) :</bdi></dt><dd><bdi>\(e($0.value))</bdi></dd></dl>" }.joined())</div>"
        let urls = box.urls.isEmpty ? "" : "<div class=\"urls\"><ul>\(box.urls.map { "<li class=\"url\"><bdi>\(link($0.url, e($0.title)))</bdi></li>" }.joined())</ul></div>"
        return "<aside class=\"infobox\" aria-label=\"\(e(box.title))\"><h2 class=\"title\"><bdi>\(e(box.title))</bdi></h2>\(image)<p><bdi>\(e(box.content))</bdi></p>\(attributes)\(urls)</aside>"
    }

    // MARK: Single results

    /// Marks the search words. Works on plain text so that it can not break an entity or tag.
    static func highlight(_ text: String, _ query: String) -> String {
        let words = query.split(whereSeparator: \.isWhitespace).map { $0.filter { !"'\"".contains($0) } }.filter { !$0.isEmpty }
        let pattern = words.map { word in
            let cjk = word.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }
            let literal = NSRegularExpression.escapedPattern(for: word)
            return cjk ? literal : "\\b\(literal)(?!\\w)"
        }.joined(separator: "|")
        guard !pattern.isEmpty, let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text.htmlEscaped }
        var html = "", position = text.startIndex
        for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(m.range, in: text), range.lowerBound >= position, !range.isEmpty else { continue }
            html += String(text[position..<range.lowerBound]).htmlEscaped + "<span class=\"highlight\">" + String(text[range]).htmlEscaped + "</span>"
            position = range.upperBound
        }
        return html + String(text[position...]).htmlEscaped
    }

    static func prettyURL(_ url: String, style: String) -> [String] {
        let parsed = ParsedURL(url)
        if style == "full" { return [url] }
        if style == "host" { return [parsed.netloc] }
        var path = (parsed.path.hasSuffix("/") ? String(parsed.path.dropLast()) : parsed.path).replacing("/", with: " › ").percentDecoded
        if !parsed.query.isEmpty, !parsed.query.contains("=") { path += (parsed.query.count > 24 ? " › .." : " › ") + parsed.query.suffix(24) }
        return [parsed.scheme + "://" + parsed.netloc, path]
    }

    static func age(_ date: Date, now: Date = .now) -> String {
        let seconds = now.timeIntervalSince(date)
        guard seconds >= 0, seconds < 86400 else {
            return formatDate(date, formatDate(date, "MM-dd HH:mm:ss", zone: .gmt) == "01-01 00:00:00" ? "y" : "MMM d, y", zone: .gmt)
        }
        let minutes = Int(seconds) / 60
        return minutes < 60 ? "\(minutes) minute(s) ago" : "\(minutes / 60) hour(s), \(minutes % 60) minute(s) ago"
    }

    private func thumbnail(_ r: SearchResult) -> String {
        guard !r.thumbnail.isEmpty, case let src = image(r.thumbnail), !src.isEmpty else { return "" }
        return link(r.url, "<img class=\"thumbnail_bg\" src=\"\(src)\" alt=\"\" aria-hidden=\"true\"><img class=\"thumbnail\" src=\"\(src)\" alt=\"\" loading=\"lazy\">\(r.length.isEmpty ? "" : "<span class=\"thumbnail_length\">\(e(r.length))</span>")", "thumbnail_link")
    }

    private func subHeader(_ r: SearchResult) -> String {
        let date = r.publishedDate.map { "<time class=\"published_date\" datetime=\"\(formatDate($0, "yyyy-MM-dd HH:mm:ss", zone: .gmt))\">\(Self.age($0))</time>" } ?? ""
        return date + (r.length.isEmpty || !r.thumbnail.isEmpty ? "" : "<div class=\"result_length\">Length: \(e(r.length))</div>")
            + (r.views.isEmpty ? "" : "<div class=\"result_views\">Views: \(e(r.views))</div>")
            + (r.author.isEmpty ? "" : "<div class=\"result_author\">Author: \(e(r.author))</div>")
            + (r.metadata.isEmpty ? "" : "<div class=\"highlight\">\(e(r.metadata))</div>")
    }

    private func attributes(_ rows: [(String, String)], _ classes: [String] = []) -> String {
        "<div class=\"attributes\">" + rows.enumerated().map { i, row in
            row.1.isEmpty ? "" : "<div\(i < classes.count ? " class=\"\(classes[i])\"" : "")><span>\(row.0):</span><span>\(row.1)</span></div>"
        }.joined() + "</div>"
    }

    private func toggle(_ target: String, _ noun: String, _ icon: String) -> String {
        "<p class=\"altlink\"><a class=\"btn-collapse collapsed media-loader disabled_if_nojs\" data-target=\"#\(target)\" data-btn-text-collapsed=\"show \(noun)\" data-btn-text-not-collapsed=\"hide \(noun)\">\(small(icon)) show \(noun)</a></p>"
    }

    private func article(_ r: SearchResult, index: Int, query: String) -> String {
        if r.template == "images.html" { return imageArticle(r) }
        let highlighted = r.content.isEmpty ? "" : Self.highlight(r.content.truncated(to: 1024), query)
        let content = highlighted.isEmpty ? "" : "<p class=\"content\">\(highlighted)</p>"
        let contentOrNote = content.isEmpty ? "<p class=\"content empty_element\">This site did not provide any description.</p>" : content
        let x = { (key: String) in r.extra[key] ?? .null }
        let joined = { (key: String) in e(x(key).array.map(\.text).filter { !$0.isEmpty }.joined(separator: ", ")) }
        let iframe = safeLink(r.iframeSrc), media = "result-media-\(index)", video = "result-video-\(index)", map = "osm-map-\(index)"
        let allow = iframe.hasPrefix("https://www.youtube-nocookie.com/") ? " allow=\"picture-in-picture\" referrerpolicy=\"origin\"" : ""
        let frame = "<iframe data-src=\"\(e(iframe))\" frameborder=\"0\" allowfullscreen\(allow)></iframe>"
        var body = subHeader(r), after = ""

        switch r.template {
        case "videos.html":
            body += (iframe.isEmpty ? "" : toggle(video, "video", "film")) + thumbnail(r) + contentOrNote
            if !iframe.isEmpty { after = "<div id=\"\(video)\" class=\"embedded-video invisible\">\(frame)</div>" }
        case "torrent.html":
            let badge = { (icon: String, text: String) in "\(big(icon)) <span class=\"badge\">\(e(text))</span>" }
            body += "<p class=\"altlink\">\(link(x("magnetlink").text, big("magnet") + "magnet link", "magnetlink"))</p>"
                + "<p class=\"stat\">\(badge("seeder", x("seed").text + " Seeder")) \(badge("leecher", x("leech").text + " Leecher"))</p>"
                + "<p class=\"stat\">\(x("filesize").isNull ? "" : badge("save", x("filesize").text + " Filesize"))</p>" + content
        case "map.html":
            body += content + mapTable(r) + "<small> <a class=\"btn-collapse collapsed searxng_init_map hide_if_nojs\" data-target=\"#result-map-\(index)\" data-btn-text-collapsed=\"show map\" data-btn-text-not-collapsed=\"hide map\" data-leaflet-target=\"\(map)\" data-map-lon=\"\(x("longitude").text)\" data-map-lat=\"\(x("latitude").text)\" data-map-boundingbox=\"\(e(x("boundingbox").serialized))\" \(x("geojson").isNull ? "" : "data-map-geojson=\"\(e(x("geojson").serialized))\"")>\(small("globe")) show map</a></small>"
            after = "<div id=\"result-map-\(index)\" class=\"invisible\"><div id=\"\(map)\" class=\"osm-map-box\"></div></div>"
        case "packages.html":
            let license = x("license_name").text.isEmpty ? "" : link(x("license_url").text, e(x("license_name").text))
            let project = [link(x("homepage").text, "Project homepage"), link(x("source_code_url").text, "Source code")].filter { $0.hasPrefix("<a") }.joined(separator: " | ")
            body = content + attributes([
                ("Name", "<code>\(e(x("package_name").text))</code>"), ("Version", x("version").text.isEmpty ? "" : "<strong>\(e(x("version").text))</strong>"), ("Maintainer", e(x("maintainer").text)), ("Updated at", r.publishedDate.map { Self.age($0) } ?? ""), ("Tags", joined("tags")),
                ("Popularity", e(x("popularity").text)), ("License", license), ("Project", project),
            ], ["result_package_name", "result_version", "result_maintainer", "result_pubdate", "result_tags", "result_popularity", "result_license", "result_project"])
        case "paper.html":
            let doi = x("doi").text, links = [(x("pdf_url").text, "PDF"), (x("html_url").text, "HTML"), (doi.isEmpty ? "" : "https://www.altmetric.com/details/doi/" + doi, "Altmetric")]
            body = attributes([
                ("Published date", r.publishedDate.map { formatDate($0, "MMMM d, y", zone: .gmt) } ?? ""), ("Author", joined("authors")), ("Journal", e(x("journal").text)), ("Type", e(x("type").text)),
                ("Tags", joined("tags")), ("DOI", doi.isEmpty ? "" : link("https://doi.org/" + doi, e(doi))), ("ISSN", joined("issn")),
            ]) + content + (x("comments").text.isEmpty ? "" : "<p class=\"comments\">\(e(x("comments").text))</p>")
                + "<p class=\"altlink\">\(links.filter { !safeLink($0.0).isEmpty }.map { link($0.0, $0.1) }.joined())</p>"
        case "products.html":
            body += (x("price").text.isEmpty ? "" : "<div class=\"result_price\">\(e(x("price").text))</div>") + content
        case "file.html":
            let embedded = e(safeLink(x("embedded").text)), type = x("mtype").text
            body += content + attributes([("Filename", e(x("filename").text)), ("Filesize", e(x("size").text)), ("Type", e(x("mimetype").text))])
            if ["audio", "video"].contains(type) {
                body += toggle(media, "media", "play") + "<div id=\"\(media)\" class=\"embedded-\(type) invisible\"><\(type) controls preload=\"metadata\"><source src=\"\(embedded)\" type=\"\(e(x("mimetype").text))\"></\(type)></div>"
            } else if !embedded.isEmpty {
                body += "<p class=\"altlink\"><a href=\"\(embedded)\" target=\"_blank\" rel=\"noopener noreferrer\" download>Download</a></p>"
            }
        default:
            body += (iframe.isEmpty ? "" : toggle(media, "media", "play")) + contentOrNote
            if !iframe.isEmpty { after = "<div id=\"\(media)\" class=\"embedded-content invisible\">\(frame)</div>" }
            let audio = safeLink(r.audioSrc)
            if !audio.isEmpty { after += "<div id=\"\(media)-audio\" class=\"audio-control\"><audio controls preload=\"none\"><source src=\"\(e(audio))\"></audio></div>" }
        }

        let pretty = Self.prettyURL(r.url, style: preferences["url_formatting"]).enumerated().map { "<span class=\"url_o\($0 + 1)\"><span class=\"url_i\($0 + 1)\">\(e($1))</span></span>" }.joined()
        return """
        <article class="result result-\(r.template.replacing(".html", with: "")) category-\(e(r.category))">\(r.template == "videos.html" ? "" : thumbnail(r))<div class="result_inner">
        \(link(r.url, "<div class=\"url_wrapper\">\(pretty)</div>", "url_header"))
        <h3>\(link(r.url, Self.highlight(r.title, query)))</h3>
        \(body)
        </div><div class="engines">\(r.engines.map { "<span>\(e($0))</span>" }.joined())\(small("ellipsis-vertical"))\(link("https://web.archive.org/web/" + r.url, "cached", "cache_link"))</div><div class="break"></div>
        \(after)</article>
        """
    }

    private func mapTable(_ r: SearchResult) -> String {
        let a = r.extra["address"] ?? .null
        let street = [a["house_number"].text, a["road"].text].filter { !$0.isEmpty }.joined(separator: ", ")
        let town = [a["locality"].text, a["postcode"].text].filter { !$0.isEmpty }.joined(separator: ", ")
        let address = [street, town, a["country"].text].filter { !$0.isEmpty }.map(e).joined(separator: "<br>")
        let row = { (label: String, html: String) in "<tr><th scope=\"row\">\(e(label))</th><td>\(html)</td></tr>" }
        return "<table>" + (address.isEmpty ? "" : row("address", address)) + (r.extra["data"]?.array ?? []).map { row($0["label"].text, e($0["value"].text)) }.joined()
            + (r.extra["links"]?.array ?? []).map { row($0["label"].text, link($0["url"].text, e($0["url_label"].text), "text-info cursor-pointer")) }.joined() + "</table>"
    }

    private func imageArticle(_ r: SearchResult) -> String {
        let x = { (key: String) in r.extra[key]?.text ?? "" }
        let label = { (name: String, value: String) in value.isEmpty ? "&nbsp;" : "<span>\(name):</span>\(e(value))" }
        let full = e(safeLink(r.imgSrc)), title = e(r.title)
        // most icons are black, which the dark theme would hide
        let paper = r.imgSrc.lowercased().hasSuffix(".svg") ? " style=\"background:#fff\"" : ""
        return """
        <article class="result result-images category-\(e(r.category))">
          <a \(linkTarget) href="\(full)"><img class="image_thumbnail" src="\(image(x("thumbnail_src").isEmpty ? r.imgSrc : x("thumbnail_src")))" alt="\(title)" loading="lazy" width="200" height="200"\(paper)>\(x("resolution").isEmpty ? "" : "<span class=\"image_resolution\">\(e(x("resolution")))</span>")<span class="title">\(title)</span><span class="source">\(e(r.parsedURL.netloc))</span></a>
          <div class="detail swipe-horizontal">
            <a class="result-detail-close" href="#">\(Self.icon("close"))</a><a class="result-detail-previous" href="#">\(Self.icon("navigate-left"))</a><a class="result-detail-next" href="#">\(Self.icon("navigate-right"))</a>
            <a class="result-images-source" \(linkTarget) href="\(full)"><img src="" data-src="\(image(r.imgSrc))" alt="\(title)"\(paper)></a>
            <div class="result-images-labels"><h4>\(title)</h4><p class="result-content">\(r.content.isEmpty ? "&nbsp;" : e(r.content))</p><hr>
              <p class="result-author">\(label("Author", r.author))</p><p class="result-resolution">\(label("Resolution", x("resolution")))</p>
              <p class="result-format"><span>Image formats:</span><a \(linkTarget) href="\(full)">\(e(x("img_format").nonEmpty ?? "original format"))</a></p>
              <p class="result-filesize">\(label("Filesize", x("filesize")))</p><p class="result-source">\(label("Source", x("source")))</p><p class="result-engines">\(label("Engines", r.engines.joined(separator: ", ")))</p>
              <p class="result-url"><span>View source:</span>\(link(r.url, e(r.url)))</p></div>
          </div>
        </article>
        """
    }

    // MARK: Preferences

    private func field(_ id: String, _ legend: String, _ control: String, _ description: String) -> String {
        "<fieldset><legend id=\"pref_\(id)\">\(legend)</legend><div class=\"value\">\(control)</div><div class=\"description\">\(description)</div></fieldset>"
    }

    private func pick(_ name: String, _ legend: String, _ options: [(value: String, label: String)], _ description: String) -> String {
        field(name, legend, select(name, options, selected: preferences[name], attributes: "aria-labelledby=\"pref_\(name)\""), description)
    }

    private func onOff(_ name: String, _ legend: String, _ description: String) -> String {
        field(name, legend, "<input type=\"checkbox\" name=\"\(name)\" aria-labelledby=\"pref_\(name)\" class=\"checkbox-onoff\"\(preferences.isOn(name) ? " checked" : "")>", description)
    }

    /// Engine and plugin switches are sent when they are off.
    private func reversed(_ name: String, off: Bool, label: String = "") -> String {
        "<input type=\"checkbox\" name=\"\(e(name))\" id=\"\(e(name))\" \(label.isEmpty ? "" : "aria-labelledby=\"\(label)\" ")class=\"checkbox-onoff reversed-checkbox\"\(off ? " checked" : "")>"
    }

    private func plugins(_ section: String) -> String {
        Plugins.all.filter { $0.section == section }.map { p in
            "<fieldset><legend>\(e(p.name))</legend><div class=\"value\">\(reversed("plugin_" + p.id, off: preferences.plugins[p.id] == false, label: "plugin_labelledby" + p.id))</div><div class=\"description\" id=\"plugin_labelledby\(p.id)\">\(e(p.description))</div></fieldset>"
        }.joined()
    }

    private func tab(_ group: String, _ id: String, _ label: String, checked: Bool = false, _ content: String) -> String {
        """
        <input type="radio" name="\(group)" id="tab-\(id)"\(checked ? " checked=\"checked\"" : "")><label id="tab-label-\(id)" for="tab-\(id)" role="tab" aria-controls="tab-content-\(id)">\(label)</label>
        <section id="tab-content-\(id)" role="tabpanel" aria-hidden="false">\(content)</section>
        """
    }

    func preferencesPage(stats: [String: EngineStatus.Stats]) -> String {
        let hash = preferences.encoded
        let special = Answerers.all.map { "<tr><td class=\"checkbox-col\"></td><td>\($0.keywords.joined(separator: ", "))</td><td>\($0.name)</td><td>\($0.description)</td><td>\($0.examples.joined(separator: ", "))</td></tr>" }.joined()
        let queryPlugins = Plugins.all.filter { $0.section == "query" }.map { p in
            "<tr><td class=\"checkbox-col\">\(reversed("plugin_" + p.id, off: preferences.plugins[p.id] == false, label: "plugin_labelledby" + p.id))</td><td>\(p.keywords.joined(separator: ", "))</td><td>\(e(p.name))</td><td id=\"plugin_labelledby\(p.id)\">\(e(p.description))</td><td>\(p.examples.joined(separator: ", "))</td></tr>"
        }.joined()
        let cookies = context.cookies.isEmpty ? "<div class=\"alert alert-info fade in\" role=\"alert\"><strong class=\"lead\">Information!</strong> currently, there are no cookies defined.</div>"
            : "<table class=\"cookies\"><tr><th>Cookie name</th><th>Value</th></tr>\(context.cookies.sorted { $0.key < $1.key }.map { "<tr><td>\(e($0.key))</td><td>\(e($0.value))</td></tr>" }.joined())</table>"

        let general = "<fieldset><legend>Default categories</legend>\(categories(selected: preferences.categories, buttons: false))</fieldset>"
            + pick("language", "Search language", languageOptions(auto: "Auto-detect [auto]"), "What language do you prefer for search? Choose Auto-detect to use the language of your browser.")
            + pick("autocomplete", "Autocomplete", [("", "-")] + Autocomplete.backends.map { ($0.name, $0.name) }, "Show possible queries as you type")
            + pick("safesearch", "SafeSearch", [("2", "Strict"), ("1", "Moderate"), ("0", "None")], "Filter content") + plugins("general")
        let interface = pick("simple_style", "Theme style", [("auto", "Auto"), ("light", "Light"), ("dark", "Dark"), ("black", "Black")], "Choose auto to follow your browser settings")
            + onOff("center_alignment", "Center Alignment", "Display results in the center of the page (Oscar layout).")
            + onOff("results_on_new_tab", "Results in new tabs", "Open result links in new browser tabs")
            + onOff("search_on_category_select", "Search on category select", "Perform a search immediately if a category is selected. Disable to select multiple categories")
            + pick("hotkeys", "Hotkeys", [("default", "Default"), ("vim", "Vim-like")], "Navigate search results with hotkeys (JavaScript required). Press \"h\" key on main or result page to get help.")
            + pick("url_formatting", "URL formatting", [("pretty", "Pretty"), ("full", "Full"), ("host", "Host")], "Change result URL formatting") + plugins("ui")
        let privacy = pick("method", "HTTP Method", [("POST", "POST"), ("GET", "GET")], "Change how forms are submitted")
            + onOff("image_proxy", "Image proxy", "Load the images of results through this server")
            + onOff("query_in_title", "Query in the page's title", "When enabled, the result page's title contains your query. Your browser can record this title") + plugins("privacy")
        let enginesTab = "<p>Currently used search engines</p><div class=\"tabs\" role=\"tablist\">" + (EngineRegistry.tabs + [EngineRegistry.other]).enumerated().map { i, category in
            tab("enginetab", "category_" + category.replacing(" ", with: "_"), category, checked: i == 0, engineTable(category, stats))
        }.joined() + "</div>"
        let cookieTab = """
        <p class="text-muted">This is the list of cookies and their values SearSwiftXNG is storing on your computer.<br>With this list, you can assess the transparency of SearSwiftXNG.<br></p>\(cookies)
        <h4>Search URL of the currently saved preferences:</h4><div class="selectable_url"><pre>\(context.baseURL)?preferences=\(hash)&amp;q=%s</pre></div>
        <p class="small_font">Note: specifying custom settings in the search URL can reduce privacy by leaking data to the clicked result sites.</p>
        <h4>URL to restore your preferences in another browser:</h4><div class="selectable_url"><pre>\(context.baseURL)preferences?preferences=\(hash)</pre></div>
        <h4>Copy preferences hash:</h4><div id="copy-hash-container"><div class="selectable_url"><pre>\(hash)</pre></div><button id="copy-hash" type="button" class="button" data-hash="\(hash)" data-copied-text="Copied">Copy</button></div>
        <h4>Insert copied preferences hash (without URL) to restore:</h4><input type="text" id="pref-hash-input" name="preferences" placeholder="Preferences hash">
        """
        let queries = """
        <div class="scrollx"><table class="striped"><tr><th>Allow</th><th>Keywords (first word in query)</th><th>Name</th><th>Description</th><th>Examples</th></tr>
        <tr class="pref-group"><th scope="colgroup" colspan="5">This is the list of the instant answering modules.</th></tr>\(special)
        <tr class="pref-group"><th scope="colgroup" colspan="5">This is the list of plugins.</th></tr>\(queryPlugins)</table></div>
        """
        let preview = context.form["preferences_preview_only"] == "true" ? "<div class=\"dialog-warning-block\"><p>This is a preview of the settings from the address or page that brought you here. They are not saved yet.</p><ul><li>Press save to copy these preferences to your browser.</li><li>Click here to view your browser preferences instead: <a href=\"/preferences\">/preferences</a></li></ul></div>" : ""

        return frame("preferences", header: true, """
        <h1>Preferences</h1>\(preview)
        <form id="search_form" method="post" action="/preferences" autocomplete="off">\(hidden("token", Self.settingsToken))<div class="tabs" role="tablist">
        \(tab("maintab", "general", "General", checked: true, general))\(tab("maintab", "ui", "User interface", interface))\(tab("maintab", "privacy", "Privacy", privacy))
        \(tab("maintab", "engines", "Engines", enginesTab))\(tab("maintab", "query", "Special Queries", queries))\(tab("maintab", "cookies", "Cookies", cookieTab))</div>
        <p class="small_font">These settings are stored in your cookies. This allows us not to store this data about you.<br>These cookies serve your sole convenience; we don't use them to track you.</p>
        <input type="submit" value="Save"><div class="right preferences_back"><a href="/clear_cookies?token=\(Self.settingsToken)">Reset defaults</a></div><div class="right preferences_back"><a href="/">Back</a></div>
        </form>
        """)
    }

    private func engineTable(_ category: String, _ stats: [String: EngineStatus.Stats]) -> String {
        let engines = (EngineRegistry.inCategory(category) ?? []).sorted { $0.name < $1.name }
        let groups = Dictionary(grouping: engines) { $0.categories.first { !(EngineRegistry.tabs + [EngineRegistry.other]).contains($0) } ?? "" }
        let check = { (on: Bool) in "<td><input type=\"checkbox\" value=\"None\"\(on ? " checked" : "") disabled></td>" }
        let bangs = { (names: [String]) in names.map { "<span class=\"bang\">!\(e($0.replacing(" ", with: "_")))</span>" }.joined() }
        let rows = groups.sorted { ($0.key.isEmpty ? 1 : 0, $0.key) < ($1.key.isEmpty ? 1 : 0, $1.key) }.map { group, engines in
            let head = groups.count < 2 ? "" : "<tr class=\"pref-group\"><th colspan=\"2\">\(group.isEmpty ? "without further subgrouping" : e(group))</th><th colspan=\"8\">\(group.isEmpty ? "" : bangs([group]))</th></tr>"
            return head + engines.map { engine in
                let id = "engine_\(engine.name.replacing(" ", with: "_"))__\(category.replacing(" ", with: "_"))", s = stats[engine.name]
                let time = s?.percentile(0.5).map { "<span class=\"stacked-bar-chart-value\">\(String(format: "%.1f", $0))</span>" } ?? ""
                return """
                <tr><td>\(reversed(id, off: preferences.engines["\(engine.name)__\(category)"] == false))</td>
                <th class="name" data-engine-name="\(e(engine.name))"><label for="\(id)"> \(e(engine.name))</label><div class="engine-tooltip" role="tooltip"><p class="engine-description"></p><p><a href="\(engine.website)" rel="noreferrer">\(engine.website)</a></p>
                <p><span class="right">!bang for this engine</span>\(bangs([engine.name, engine.shortcut]))</p><p><span class="right">!bang for its categories</span>\(bangs(engine.categories))</p></div></th>
                <td class="shortcut"><span class="bang">!\(engine.shortcut)</span></td>\(check(engine.safesearch))\(check(engine.timeRange))<td>\(engine.weight)</td><td>\(time)</td><td class="\(engine.timeout > 3 ? "danger" : "")">\(engine.timeout)</td><td>\(s?.reliability.map(String.init) ?? "")</td></tr>
                """
            }.joined()
        }.joined()
        return """
        \(category == EngineRegistry.other ? "<p>This tab does not exist in the user interface, but you can search with these engines via !bangs. <a href=\"/info/en/search-syntax\">&#9432;</a></p>" : "")
        <div class="hide_if_nojs" id="toggle-all-engines-container"><button type="button" class="button enable-all-engines">Enable all</button> <button type="button" class="button disable-all-engines">Disable all</button></div>
        <div class="scrollx"><table class="striped table_engines"><tr><th class="checkbox-col">Allow</th><th class="name">Engine name</th><th class="shortcut">!bang</th><th>SafeSearch</th><th>Time range</th><th>Weight</th><th>Response time</th><th>Max time</th><th>Reliability</th></tr>\(rows)</table></div>
        """
    }

    // MARK: Statistics and info

    func stats(_ all: [String: EngineStatus.Stats], sort: String, engine selected: String?) -> String {
        let shown = all.filter { $0.value.sent > 0 && (selected == nil || $0.key == selected) }
        let key = { (s: EngineStatus.Stats) -> Double in
            switch sort {
            case "score": s.score
            case "result_count": Double(s.results)
            case "time": -(s.percentile(0.5) ?? 1e9)
            case "reliability": Double(s.reliability ?? 0)
            default: 0
            }
        }
        let rows = shown.sorted { (-key($0.value), $0.key) < (-key($1.value), $1.key) }
        let maxTime = max(shown.values.compactMap { $0.percentile(0.5) }.max() ?? 0, 0.001), maxCount = Double(max(shown.values.map { $0.results / max(1, $0.successful) }.max() ?? 0, 1))
        let head = { (id: String, label: String) in id == sort ? "\(big("navigate-down")) \(label)" : "<a href=\"/stats?sort=\(id)\">\(label)</a>" }
        let bar = { (value: String, share: Double) in "<div class=\"bar-chart-value\">\(value)</div><div class=\"bar-chart-graph\" aria-hidden=\"true\"><div class=\"bar-chart-bar bar\(Int((100 * share).rounded()))\"></div></div>" }
        let table = rows.map { name, s in
            let count = s.results / max(1, s.successful), time = s.percentile(0.5)
            return "<tr><td class=\"engine-name\"><a href=\"/stats?engine=\(name.percentEncoded)\">\(e(name))</a></td><td class=\"engine-score\"><span>\(s.results == 0 ? "" : String(format: "%.1f", s.score / Double(s.results)))</span></td><td class=\"engine-result-count\">\(bar(String(count), Double(count) / maxCount))</td><td class=\"response-time\">\(time.map { bar(String(format: "%.1f", $0), $0 / maxTime) } ?? "")</td><td class=\"engine-reliability\">\(s.reliability ?? 0)</td></tr>"
        }.joined()
        let errors = selected.flatMap { all[$0] }.map { s in
            s.errors.isEmpty ? "" : "<div class=\"engine-errors\"><h2>Errors and exceptions</h2>" + s.errors.sorted { $0.value > $1.value }.map {
                "<table class=\"engine-error\"><tbody><tr><th scope=\"row\" class=\"engine-error-type\">Message</th><td>\(e($0.key))</td><th scope=\"row\" class=\"engine-error-type\">Percentage</th><td class=\"engine-error-type\">\(100 * $0.value / max(1, s.sent))</td></tr></tbody></table>"
            }.joined() + "</div>"
        } ?? ""
        let title = selected.map { "<a href=\"/stats\">Engine stats</a> - \(e($0))" } ?? "Engine stats"
        return frame("stats", header: true, "<h1>\(title)</h1>" + (rows.isEmpty ? "There is currently no data available. " : """
        <table class="engine-stats"><tr><th scope="col" class="engine-name">\(head("name", "Engine name"))</th><th scope="col" class="engine-score">\(head("score", "Scores"))</th><th scope="col" class="result-count">\(head("result_count", "Result count"))</th><th scope="col" class="response-time">\(head("time", "Response time"))</th><th scope="col" class="engine-reliability">\(head("reliability", "Reliability"))</th></tr>\(table)</table>
        """) + errors)
    }

    func info(_ page: String) -> String? {
        let search = { (q: String) in "<li><a href=\"/search?q=\(q.percentEncoded)\"><code>\(e(q))</code></a></li>" }
        let content: String
        switch page {
        case "about": content = """
            <h1>About SearSwiftXNG</h1>
            <p>SearSwiftXNG is a native macOS port of <a href="https://docs.searxng.org/">SearXNG</a>, a metasearch engine that aggregates the results of other <a href="/preferences">search engines</a> while not storing information about its users. It is not an official product of the SearXNG project.</p>
            <h2>How does it work?</h2>
            <p>The app runs a small web server that only this Mac can reach. Every browser on this Mac can use it at <a href="/">\(e(context.baseURL))</a>. Your queries go from this Mac directly to the search engines, without a server in between, so the engines see your IP address.</p>
            <h2>How do I set it as the default search engine?</h2>
            <p>Open <a href="/">\(e(context.baseURL))</a> in your browser and add it as a search engine (<a href="https://support.mozilla.org/en-US/kb/add-or-remove-search-engine-firefox">Firefox</a>, <a href="https://support.google.com/chrome/answer/95426">Chrome</a>). The search address is <code>\(e(context.baseURL))search?q=%s</code>. The app has to be running.</p>
            <h2>Search API</h2>
            <p><code>GET \(e(context.baseURL))search?q=weather&amp;format=json</code> returns the results as JSON, <code>csv</code> and <code>rss</code> work as well. The parameters are those of <a href="https://docs.searxng.org/dev/search_api.html">SearXNG's search API</a>.</p>
            <h2>License</h2>
            <p>Search logic, theme, icons and data come from <a href="https://github.com/searxng/searxng">SearXNG</a>, © its contributors. SearSwiftXNG is free software under the same license, the <a href="https://www.gnu.org/licenses/agpl-3.0.html">GNU Affero General Public License, version 3 or later</a>. Get its <a href="\(SearXNG.sourceURL)">source code</a>.</p>
            """
        case "search-syntax": content = """
            <h1>Search syntax</h1>
            <p>SearSwiftXNG comes with a search syntax by which you can modify the categories, engines, languages, and more. See the <a href="/preferences">preferences</a> for the list of engines and categories.</p>
            <h2><code>!</code> Select engine and category</h2><p>Abbreviations of the engines are also accepted. Engine and category modifiers can be combined.</p><ul>\(["!wp paris", "!wikipedia paris", "!map paris", "!images Wau Holland", "!ddg !wp paris"].map(search).joined())</ul>
            <h2><code>:</code> Select language</h2><ul>\(search(":fr !wp Wau Holland"))</ul>
            <h2><code>!!&lt;bang&gt;</code> External bangs</h2><p>SearSwiftXNG supports the external bangs from <a href="https://duckduckgo.com/bang">DuckDuckGo</a>. Your search will be performed directly in the external search engine, SearSwiftXNG cannot protect your privacy with this.</p><ul>\(search("!!wfr Wau Holland"))</ul>
            <h2><code>!!</code> Automatic redirect</h2><p>Include <code>!!</code> as a separate word and you will be redirected to the first result.</p><ul>\(search("!! Wau Holland"))</ul>
            <h2><code>&lt;</code> Timeout</h2><p>Values below 100 are seconds, others milliseconds.</p><ul>\(search("<3 paris"))</ul>
            <h2>Special queries</h2><ul>\(["random uuid", "avg 123 548 2.04 24.2", "sha512 lorem ipsum", "time Berlin", "10 km to mi", "10 usd to eur", "en-de house", "!wttr Berlin"].map(search).joined())</ul>
            """
        default: return nil
        }
        let tabs = [("about", "About"), ("search-syntax", "Search syntax")].map { "<li><a href=\"/info/en/\($0.0)\"\($0.0 == page ? " class=\"active\"" : "")>\($0.1)</a></li>" }.joined()
        return frame("info", title: page == "about" ? "About" : "Search syntax", header: true, "<ul class=\"tabs\">\(tabs)</ul><div class=\"info-page \(page)\">\(content)</div>")
    }

    func notFound() -> String { frame("404", header: true, "<div class=\"center\"><h1>Page not found</h1><p>Go to <a href=\"/\">search page</a>.</p></div>") }
}
