import Foundation
import Network
import Synchronization

/// Answers all requests, the counterpart of searx/webapp.py.
struct Routes: Sendable {
    /// What applies to visitors who have not changed anything
    final class Defaults: Sendable { let preferences = Mutex(Preferences()) }

    var activity: (@Sendable (SearchActivity) -> Void)?
    var defaults = Defaults()

    /// Without this check any website could read our answers through DNS rebinding: its own domain would point to us.
    /// IP addresses and names that can not be registered on the internet are safe.
    static func isLocal(host: String) -> Bool {
        guard let parts = host.lowercased().wholeMatch(of: /(?:\[([0-9a-f:.]+)\]|([a-z0-9.-]+))(?::\d{1,5})?/) else { return false }
        if let address = parts.1 { return IPv6Address(String(address)) != nil }
        let name = String(parts.2 ?? "")
        return IPv4Address(name) != nil || !name.contains(".") || [".local", ".internal", ".home.arpa"].contains(where: name.hasSuffix)
    }

    /// Whether the page of another website is behind this request.
    private static func isForeign(_ request: HTTPRequest, host: String) -> Bool {
        if request.headers["sec-fetch-site"] == "cross-site" { return true }
        // our own pages send "null" because of the referrer policy
        guard let origin = request.headers["origin"], origin != "null" else { return false }
        return ParsedURL(origin).netloc != host
    }

    /// Whether our own page or the user is behind a change of the settings. Browsers only send `Sec-Fetch-Site` to this Mac
    /// and over HTTPS. Without it nothing tells a link on another website from a typed address, so that needs the token of our page.
    private static func isTrusted(_ request: HTTPRequest, _ form: [String: String], host: String) -> Bool {
        if isForeign(request, host: host) { return false }
        return ["same-origin", "none"].contains(request.headers["sec-fetch-site"]) || form["token"] == Pages.settingsToken
            || request.headers["origin"].map { ParsedURL($0).netloc == host } == true
    }

    func respond(to request: HTTPRequest) async -> HTTPResponse {
        guard let host = request.headers["host"], Self.isLocal(host: host) else { return HTTPResponse(421, "") }
        let foreign = Self.isForeign(request, host: host)
        // Other websites may link to us, but not make searches in the background or change settings.
        if foreign, request.headers["sec-fetch-mode"] != "navigate" || request.headers["sec-fetch-dest"] != "document"
            || request.path == "/clear_cookies" || (request.path == "/preferences" && request.method == "POST") {
            return HTTPResponse(403, "")
        }
        guard ["GET", "HEAD", "POST"].contains(request.method) else { return HTTPResponse(405, "") }

        let form = request.form
        var context = PageContext(preferences: defaults.preferences.withLock { $0.asDefaults }, baseURL: "http://\(host)/", form: form, cookies: request.cookies)
        if !context.preferences.parse(request.cookies) { context.errors.append("Invalid settings, please edit your preferences") }
        if request.path != "/preferences" || request.method != "POST" {
            let valid = if let hash = form["preferences"], !hash.isEmpty { context.preferences.parse(encoded: hash) } else { context.preferences.parse(form) }
            if !valid { context.errors.append("Invalid settings") }
        }
        let pages = Pages(context)

        switch request.path {
        case "/":
            guard let q = form["q"], !q.isEmpty else { return HTTPResponse(pages.index()) }
            let args = request.query.map { "\($0.0.percentEncoded)=\($0.1.percentEncoded)" }.joined(separator: "&")
            return .redirect("/search" + (args.isEmpty ? "" : "?" + args), status: 308)
        case "/search": return await search(request, context)
        case "/autocompleter": return await autocomplete(request, context.preferences)
        case "/preferences": return await preferences(request, context, trusted: Self.isTrusted(request, form, host: host))
        case "/clear_cookies":
            guard Self.isTrusted(request, form, host: host) else { return .redirect("/preferences") }
            var response = HTTPResponse.redirect("/")
            for name in request.cookies.keys.sorted() { response.headers.append(("Set-Cookie", "\(name.percentEncoded)=; Max-Age=0; Path=/")) }
            return response
        case "/about": return .redirect("/info/en/about")
        case "/info/en/about", "/info/en/search-syntax": return HTTPResponse(pages.info(String(request.path.dropFirst(9))) ?? "")
        case "/stats":
            let engine = form["engine"].flatMap { EngineRegistry.byName[$0]?.name }
            return HTTPResponse(pages.stats(await EngineStatus.shared.stats, sort: form["sort"] ?? "name", engine: engine))
        case "/stats/errors":
            let errors = await EngineStatus.shared.stats.mapValues { s in
                JSON.array(s.errors.sorted { $0.key < $1.key }.map { ["message": .string($0.key), "percentage": .int(100 * $0.value / max(1, s.sent))] })
            }
            return json(.object(errors))
        case "/config": return json(config)
        case "/image": return await image(form)
        case "/engine_descriptions.json":
            return json(.object(Assets.json("engine_descriptions.json").object.filter { EngineRegistry.byName[$0.key] != nil }))
        case "/opensearch.xml": return HTTPResponse(type: "application/opensearchdescription+xml", openSearch(context))
        case "/manifest.json": return json(manifest(context.baseURL))
        case "/healthz": return HTTPResponse(type: "text/plain; charset=utf-8", "OK")
        case "/robots.txt": return HTTPResponse(type: "text/plain; charset=utf-8", "User-agent: *\nAllow: /info/en/about\nDisallow: /stats\nDisallow: /image\nDisallow: /preferences\nDisallow: /*?*q=*\n")
        case "/favicon.ico": return file("brand/icon-192.png")
        default: return request.path.hasPrefix("/static/") || request.path.hasPrefix("/brand/") ? file(String(request.path.dropFirst())) : HTTPResponse(404, pages.notFound())
        }
    }

    private func json(_ value: JSON) -> HTTPResponse { HTTPResponse(type: "application/json", value.data) }

    private func file(_ path: String) -> HTTPResponse {
        let types = ["js": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8", "png": "image/png", "svg": "image/svg+xml", "json": "application/json"]
        guard !path.split(separator: "/").contains(".."), let type = types[(path as NSString).pathExtension], let data = Assets.data(path) else { return HTTPResponse(404, "") }
        var response = HTTPResponse(type: type, data)
        response.headers.append(("Cache-Control", "max-age=3600"))
        return response
    }

    // MARK: Search

    private func search(_ request: HTTPRequest, _ context: PageContext) async -> HTTPResponse {
        let format = ["html", "json", "csv", "rss"].contains(context.form["format"] ?? "") ? context.form["format"]! : "html"
        let query: SearchQuery
        if (context.form["q"] ?? "").isEmpty {
            return format == "html" ? HTTPResponse(Pages(context).index()) : failure(format, "No query", context)
        }
        do {
            query = try SearchQuery(form: context.form, preferences: context.preferences, clientLocale: Self.clientLocale(request.headers["accept-language"]))
        } catch { return failure(format, error.message, context) }

        let client = PluginContext(address: request.client, userAgent: request.headers["user-agent"] ?? "")
        var search = SearchActivity(client: client.address, userAgent: client.userAgent, format: format, query: query.query, categories: query.categories, page: query.pageno)
        activity?(search)
        let container = await Search.run(query, plugins: context.preferences.enabledPlugins, client: client) { step in
            search.add(step)
            activity?(search)
        }
        search.finish()
        activity?(search)
        if let target = container.redirect { return .redirect(target) }

        switch format {
        case "json":
            return json([
                "query": .string(query.query), "results": .array(container.ordered().map(\.json)), "answers": .array(container.answers.map(\.json)), "corrections": [],
                "infoboxes": .array(container.orderedInfoboxes.map(\.json)), "suggestions": .strings(container.suggestions),
                "unresponsive_engines": .array(container.unresponsive.map { [.string($0.engine), .string($0.message)] }),
            ])
        case "csv":
            var response = HTTPResponse(type: "application/csv", Self.csv(container))
            response.headers.append(("Content-Disposition", "attachment; filename=\"searx_-_\(query.query.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == " ") }).csv\""))
            return response
        case "rss": return HTTPResponse(type: "text/xml; charset=utf-8", rss(context, container.ordered(), error: nil))
        default:
            if query.redirectToFirstResult, let first = container.ordered().first.map({ safeLink($0.url) }), !first.isEmpty { return .redirect(first) }
            return HTTPResponse(Pages(context).results(query, container))
        }
    }

    private func failure(_ format: String, _ message: String, _ context: PageContext) -> HTTPResponse {
        switch format {
        case "json": return HTTPResponse(400, type: "application/json", (["error": .string(message)] as JSON).data)
        case "csv": return HTTPResponse(400, type: "application/csv", "")
        case "rss": return HTTPResponse(400, type: "text/xml; charset=utf-8", rss(context, [], error: message))
        default:
            var context = context
            context.errors.append(message)
            return HTTPResponse(400, Pages(context).index())
        }
    }

    /// The preferred language of the browser, if it is one we know.
    static func clientLocale(_ header: String?) -> String? {
        let ranked = (header ?? "").split(separator: ",").map { entry -> (String, Double) in
            let parts = entry.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            return (parts.first ?? "", parts.dropFirst().first.flatMap { Double($0.dropFirst(2)) } ?? 1)
        }
        guard let best = ranked.max(by: { $0.1 < $1.1 })?.0.split(separator: "-"), let language = best.first?.lowercased() else { return nil }
        let tags = [best.count > 1 ? "\(language)-\(best.last!.uppercased())" : language, language]
        return tags.first { tag in SearchLocale.all.contains { $0.tag == tag } }
    }

    static func csv(_ container: ResultContainer) -> String {
        let quote = { (s: String) in s.contains { ",\"\r\n".contains($0) || $0.isNewline } ? "\"" + s.replacing("\"", with: "\"\"") + "\"" : s }
        var rows = [["title", "url", "content", "host", "engine", "score", "type"]]
        rows += container.ordered().map { [$0.title, $0.url, $0.content, $0.parsedURL.netloc, $0.engine, String($0.score), "result"] }
        rows += container.answers.map { ["", $0.url, "", ParsedURL($0.url).netloc, $0.engine, "", "answer"] }
        rows += container.suggestions.map { [$0, "", "", "", "", "", "suggestion"] }
        return rows.map { $0.map(quote).joined(separator: ",") + "\r\n" }.joined()
    }

    private func rss(_ context: PageContext, _ results: [SearchResult], error: String?) -> String {
        let q = (context.form["q"] ?? "").htmlEscaped
        let items = results.map { r in
            "<item><title>\(r.title.htmlEscaped)</title><type>result</type><link>\(r.url.htmlEscaped)</link><description>\(r.content.htmlEscaped)</description>\(r.publishedDate.map { "<pubDate>\(formatDate($0, "EEE, dd MMM yyyy HH:mm:ss 'GMT'", zone: .gmt))</pubDate>" } ?? "")</item>"
        }.joined(separator: "\n")
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:opensearch="http://a9.com/-/spec/opensearch/1.1/" xmlns:atom="http://www.w3.org/2005/Atom">
        <channel>
        <title>SearSwiftXNG search: \(q)</title>
        <link>\(context.baseURL)search?q=\((context.form["q"] ?? "").percentEncoded)</link>
        <description>Search results for "\(q)" - SearSwiftXNG</description>
        <opensearch:startIndex>1</opensearch:startIndex>
        <atom:link rel="search" type="application/opensearchdescription+xml" href="\(context.baseURL)opensearch.xml"/>
        <opensearch:Query role="request" searchTerms="\(q)" startPage="1"/>
        \(error.map { "<item><title>Error</title><description>\($0.htmlEscaped)</description></item>" } ?? "")\(items)
        </channel>
        </rss>
        """
        // control characters are not allowed in XML, not even escaped
        return xml.filter { $0.isNewline || $0 == "\t" || $0.unicodeScalars.allSatisfy { $0.value >= 32 } }
    }

    // MARK: Other routes

    private func autocomplete(_ request: HTTPRequest, _ preferences: Preferences) async -> HTTPResponse {
        let text = request.form["q"] ?? "", raw = RawTextQuery(text, disabled: preferences.disabledEngines), terms = raw.query
        var results = Answerers.ask(terms).map(\.answer)
        if raw.completions.isEmpty, !terms.isEmpty {
            let language = raw.languages.last ?? preferences["language"]
            let locale = language == "auto" ? Self.clientLocale(request.headers["accept-language"]) ?? "all" : language
            results += await Autocomplete.complete(terms, backend: preferences["autocomplete"], locale: locale).filter { $0 != terms }.map(raw.fullQuery(replacingTerms:))
        }
        results += raw.completions.map(raw.fullQuery(completing:))
        if request.headers["x-requested-with"] == "XMLHttpRequest" { return json(.strings(results)) }
        let relevance = JSON.array(results.indices.map { .int(600 - $0) })
        return HTTPResponse(type: "application/x-suggestions+json", ([.string(terms), .strings(results), [], [], ["google:suggestrelevance": relevance]] as JSON).data)
    }

    private func preferences(_ request: HTTPRequest, _ context: PageContext, trusted: Bool) async -> HTTPResponse {
        var preferences = context.preferences
        let hash = context.form["preferences"] ?? ""
        if hash.isEmpty || context.form["preferences_preview_only"] == "true" {
            guard request.method == "POST" else { return HTTPResponse(Pages(context).preferencesPage(stats: await EngineStatus.shared.stats)) }
            preferences.parse(form: context.form)
        } else if !preferences.parse(encoded: hash) {
            return HTTPResponse(400, Pages(context).preferencesPage(stats: [:]))
        }
        guard trusted else {
            var preview = context
            preview.preferences = preferences
            preview.form["preferences_preview_only"] = "true"
            return HTTPResponse(Pages(preview).preferencesPage(stats: await EngineStatus.shared.stats))
        }
        var response = HTTPResponse.redirect("/")
        for (name, value) in preferences.cookies.sorted(by: { $0.key < $1.key }) {
            response.headers.append(("Set-Cookie", "\(name)=\(value.percentEncoded); Max-Age=157680000; Path=/; SameSite=Lax"))
        }
        return response
    }

    private func image(_ form: [String: String]) async -> HTTPResponse {
        guard let url = form["url"], Pages.isSigned(url, form["h"] ?? "") else { return HTTPResponse(400, "") }
        do {
            let (response, type) = try await HTTPClient().image(url)
            var answer = HTTPResponse(type: type, response)
            // an SVG opened on its own could run scripts in our origin
            answer.headers += [("Cache-Control", "max-age=3600"), ("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; sandbox")]
            return answer
        } catch { return HTTPResponse(400, "") }
    }

    private var config: JSON {
        [
            "categories": .strings(EngineRegistry.categories.map(\.name)),
            "engines": .array(EngineRegistry.all.map { e in
                [
                    "name": .string(e.name), "categories": .strings(e.categories), "shortcut": .string(e.shortcut), "enabled": .bool(!e.disabled), "paging": .bool(e.paging),
                    "language_support": .bool(e.languages), "languages": [], "regions": [], "safesearch": .bool(e.safesearch), "time_range_support": .bool(e.timeRange), "timeout": .double(e.timeout),
                ]
            }),
            "plugins": .array(Plugins.all.map { ["name": .string($0.id), "enabled": .bool($0.active)] }), "instance_name": "SearSwiftXNG", "locales": ["en": "English"], "default_locale": "",
            "autocomplete": .string(Preferences.defaults["autocomplete"]!), "safe_search": 0, "default_theme": "simple", "version": .string(SearXNG.version),
            "brand": ["PRIVACYPOLICY_URL": false, "CONTACT_URL": false, "GIT_URL": .string(SearXNG.sourceURL), "GIT_BRANCH": "main", "DOCS_URL": "https://docs.searxng.org/"],
            "limiter": ["enabled": false, "botdetection.ip_limit.link_token": false, "botdetection.ip_lists.pass_searxng_org": false],
            "doi_resolvers": [], "default_doi_resolver": "", "public_instance": false,
        ]
    }

    private func manifest(_ base: String) -> JSON {
        let img = base + "brand/"
        return [
            "name": "SearSwiftXNG", "short_name": "SearSwiftXNG", "start_url": "/", "display": "standalone", "theme_color": "#3050ff", "background_color": "#fff",
            "icons": [["src": .string(img + "icon.svg"), "sizes": "any", "type": "image/svg+xml"], ["src": .string(img + "icon-512.png"), "sizes": "512x512", "type": "image/png"]],
        ]
    }

    private func openSearch(_ context: PageContext) -> String {
        let base = context.baseURL
        return """
        <?xml version="1.0" encoding="utf-8"?>
        <OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/" xmlns:moz="http://www.mozilla.org/2006/browser/search/">
          <ShortName>SearSwiftXNG</ShortName>
          <LongName>SearSwiftXNG metasearch</LongName>
          <Description>SearSwiftXNG is a metasearch engine that respects your privacy.</Description>
          <InputEncoding>UTF-8</InputEncoding>
          <Image type="image/png">\(base)brand/icon-192.png</Image>
          <Url rel="results" type="text/html" method="GET" template="\(base)search?q={searchTerms}"/>
          \(context.preferences["autocomplete"].isEmpty ? "" : "<Url rel=\"suggestions\" type=\"application/x-suggestions+json\" method=\"GET\" template=\"\(base)autocompleter?q={searchTerms}\"/>")
          <Url rel="self" type="application/opensearchdescription+xml" template="\(base)opensearch.xml"/>
          <Query role="example" searchTerms="weather"/>
          <moz:SearchForm>\(base)search</moz:SearchForm>
        </OpenSearchDescription>
        """
    }
}
