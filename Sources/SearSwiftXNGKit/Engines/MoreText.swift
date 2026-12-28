import Foundation

/// Web, news, knowledge, science, IT and files. All off by default, except solidtorrents.
let moreTextEngines: [Engine] = [
    // MARK: Web
    optional("abcnyheter", "abc", ["general"], "https://abcnyheter.no", paging: true, xpathSearch({ "https://startsiden.abcnyheter.no/sok/?q=\($0.q)&page=\($0.pageno)" },
        rows: "//ul[contains(@class, 'results__list')]/li[contains(@class, 'result')]", link: "./a/@href", title: "./a/h3", content: "./div")),
    optional("crowdview", "cv", ["general"], "https://crowdview.ai/",
             jsonSearch(url: { query, _ in "https://crowdview-next-js.onrender.com/api/search-v3?query=\(query)" }, results: "results", link: "link", title: "title", content: "snippet")),
    optional("encyclosearch", "es", ["general"], "https://encyclosearch.org", paging: true,
             jsonSearch(url: { "https://encyclosearch.org/encyclosphere/search?q=\($0)&page=\($1)&resultsPerPage=15" }, results: "Results", link: "SourceURL", title: "Title", content: "Description")),
    optional("fastbot", "fa", ["general"], "https://fastbot.de", xpathSearch({ "https://fastbot.de/search?q=\($0.q)" },
        rows: "//section[contains(@class, 'organic-results')]/div[contains(@class, 'result-item')]", link: "(./a/@href)[last()]", title: "(./a)[last()]",
        content: "./div[contains(@class, 'snippet')]", suggestion: "//section[contains(@class, 'related-searches')]//a/span[1]")),
    optional("keenable", "keen", ["general"], "https://keenable.ai", fromJSON({ _ in "https://api.keenable.ai/v1/search/public" }, headers: ["X-Keenable-Title": HTTPClient.honest], body: {
        ["query": .string($0.query), "mode": "pro", "snippet_max_length": 300]
    }, list: ["results"]) { item in
        guard let url = item["url"].string else { return nil }
        return SearchResult(url: url, title: item["title"].text, content: markdownToText(item["snippet"].text)).with(date: item["published_at"].date)
    }),
    optional("mwmbl", "mwm", ["general"], "https://mwmbl.org", fromJSON({ "https://api.mwmbl.org/api/v1/search/?s=\($0.q)" }, headers: ["User-Agent": HTTPClient.honest]) { item in
        let text = { (key: String) in item[key].array.map { $0["value"].text }.joined() }
        let title = text("title")
        return title.isEmpty ? nil : SearchResult(url: item["url"].text, title: title, content: text("extract"))
    }),
    optional("naver", "nvr", ["general", "web"], "https://search.naver.com", paging: true, timeRange: true, network: "naver",
             fromHTML({ Naver.url("web", $0) }, rows: "//div[contains(@class, 'fds-web-normal-doc-root')]") { row in
        guard let url = row.first(".//a[starts-with(@href, 'http') and not(contains(@href, 'keep.naver.com'))]/@href")?.raw else { return nil }
        let title = row.text(".//span[contains(@class, 'sds-comps-text-type-headline1')]")
        return title.isEmpty ? nil : SearchResult(url: url, title: title, content: row.text(".//span[contains(@class, 'sds-comps-text-type-body1')]"))
            .with(thumbnail: row.first(".//div[contains(@class, 'sds-comps-image') and not(contains(@class, 'sds-comps-image-circle'))]/img/@src")?.raw ?? "")
    }),
    optional("purili", "pur", ["general"], "https://puri.li", paging: true, fromJSON({ "https://puri.li/api/search?q=\($0.q)&page=\($0.pageno)" }, headers: ["User-Agent": HTTPClient.honest], list: ["results"]) { item in
        item["url"].string.map { SearchResult(url: $0, title: item["title"].text, content: item["description"].text) }
    }),
    optional("quark", "qk", ["general"], "https://quark.sm.cn/", paging: true, timeRange: true, network: "quark", Quark.search),
    optional("readerfunded", "rfd", ["general", "web"], "https://readerfunded.com", timeRange: true, languages: true, timeout: 6) { request in
        let args = formEncode(["q": request.query, "top": "20", "lang": request.language, "t": request.timeRange])
        let json = try await request.http.get("https://readerfunded.com/api/search?" + args, headers: ["User-Agent": HTTPClient.honest]).json()
        if json["timed_out"].isTrue { throw EngineError.timeout }
        return EngineOutput(results: json["results"].array.compactMap { item in
            guard let url = item["url"].string else { return nil }
            // the API is free for everyone who names the source with the results
            return SearchResult(url: url, title: item["title"].string ?? url, content: item["snippet"].text).with(date: item["published"].date, metadata: "Results from ReaderFunded (readerfunded.com)")
        }, suggestions: json["did_you_mean"].string.map { [$0] } ?? [])
    },
    optional("reloado", "rel", ["general"], "https://reloado.com", paging: true, xpathSearch({ "https://reloado.com/search?q=\($0.q)&page=\($0.pageno)" }, rows: "//div[contains(@class, 'result-item')]",
        link: ".//*[contains(@class, 'result-title')]/a/@href", title: ".//*[contains(@class, 'result-title')]/a", content: ".//div[contains(@class, 'result-excerpt')]")),
    optional("seznam", "szn", ["general", "web"], "https://www.seznam.cz/") { request in
        let response = try await request.http.get("https://search.seznam.cz/?q=\(request.q)&oq=\(request.q)")
        if response.url.path.hasPrefix("/verify") { throw EngineError.accessDenied }
        // class names are generated, so look for headings with links instead
        return EngineOutput(results: try response.html().nodes("//div[@id='searchpage-root']//div[@class='Layout--left']/div[.//h3/a]").compactMap { row in
            guard let link = row.first(".//h3/a"), let url = link.first("./@href")?.raw, url.hasPrefix("http"), !ParsedURL(url).netloc.hasSuffix("seznam.cz") else { return nil }
            let text = row.text.replacing(link.text, with: "")
            return SearchResult(url: url, title: link.text, content: text)
        })
    },
    optional("wiby", "wib", ["general", "blogs"], "https://wiby.me/", paging: true,
             fromJSON({ "https://wiby.me/json/?q=\($0.q)&p=\($0.pageno)" }) { item in
        guard let url = item["URL"].string else { return nil }
        return SearchResult(url: url, title: htmlToText(item["Title"].text), content: htmlToText(item["Snippet"].text))
    }),
    optional("yandex", "yd", ["general"], "https://yandex.com/", paging: true, timeRange: true, network: "yandex", Yandex.web),

    // MARK: News and authorities
    optional("ansa", "ans", ["news"], "https://www.ansa.it", paging: true, timeRange: true, fromHTML({ request in
        let days = request.timeRange.flatMap { ["day": 1, "week": 7, "month": 31, "year": 365][$0] }.map { "&periodo=\($0)" } ?? ""
        return "https://www.ansa.it/ricerca/ansait/search.shtml?any=\(request.q)&start=\(request.offset(12))&sort=data%3Adesc\(days)"
    }, rows: "//section[@class='search-results']//article") { row in
        guard let href = row.first(".//h2/a/@href")?.raw else { return nil }
        return SearchResult(url: absolute(href, "https://www.ansa.it"), title: row.text(".//h2/a"), content: row.text(".//p[@class='summary']"))
            .with(thumbnail: row.first(".//img/@src").map { absolute($0.raw, "https://www.ansa.it") } ?? "", date: row.first(".//time/@datetime")?.raw.nonEmpty.flatMap(parseDate))
    }),
    optional("bpb", "bpb", ["general"], "https://www.bpb.de", paging: true, fromJSON({
        "https://www.bpb.de/bpbapi/filter/search?" + formEncode(["query[term]": $0.query, "page": String($0.pageno - 1), "sort[direction]": "descending", "payload[nid]": "65350"])
    }, list: ["teaser"]) { item in
        let teaser = item["teaser"], more = item["extension"]
        return SearchResult(url: "https://www.bpb.de" + teaser["link"]["url"].text, title: teaser["title"].text, content: htmlToText(teaser["text"].text))
            .with(thumbnail: teaser["image"]["sources"].array.last.map { "https://www.bpb.de" + $0["url"].text } ?? "", date: more["publishingDate"].timestamp,
                  metadata: joined(more["overline"].string, more["authors"].array.map { $0["name"].text }.joined(separator: ", ")))
    }),
    optional("destatis", "destat", [], "https://www.destatis.de", paging: true, fromHTML({
        "https://www.destatis.de/SiteGlobals/Forms/Suche/Expertensuche_Formular.html?templateQueryString=\($0.q)&gtp=474_list%253D\($0.pageno)"
    }, rows: "//div[@class='c-result' or starts-with(@class, 'c-result ')]") { row in
        guard let href = row.first(".//a/@href")?.raw else { return nil }
        return SearchResult(url: absolute(href, "https://www.destatis.de"), title: row.text(".//a/text()"), content: row.text(".//div[contains(@class, 'column')]/p/text()"))
            .with(metadata: joined(row.text(".//div[contains(@class, 'c-result__doctype')]/p"), row.text(".//a/span[contains(@class, 'c-result__date')]"), by: ", "))
    }),
    optional("il post", "pst", ["news"], "https://www.ilpost.it", paging: true, timeRange: true, fromJSON({ request in
        let range = request.timeRange.map { ["month": ";pub_date:ultimi_30_giorni", "year": ";pub_date:ultimo_anno"][$0] ?? ";pub_date:ultimi_30_giorni" } ?? ""
        return "https://api.ilpost.org/search/api/site_search/?" + formEncode(["qs": request.query, "pg": String(request.pageno), "sort": "date_d", "filters": "ctype:articoli" + range])
    }, list: ["docs"]) { item in SearchResult(url: item["link"].text, title: item["title"].text, content: item["summary"].text).with(thumbnail: item["image"].text) }),
    optional("naver news", "nvrn", ["news"], "https://search.naver.com", timeRange: true, network: "naver",
             fromHTML({ Naver.url("news", $0) }, rows: "//div[contains(@class, 'sds-comps-base-layout') and contains(@class, 'sds-comps-full-layout')]") { row in
        let title = row.text(".//span[contains(@class, 'sds-comps-text-type-headline1')]"), content = row.text(".//span[contains(@class, 'sds-comps-text-type-body1')]")
        guard let url = row.first(".//a[@href and @nocr='1']/@href")?.raw, !title.isEmpty, !content.isEmpty else { return nil }
        return SearchResult(url: url, title: title, content: content).with(thumbnail: row.first(".//div[contains(@class, 'sds-rego-thumb-overlay')]//img/@src")?.raw ?? "")
    }),
    optional("qwant news", "qwn", ["news"], "https://www.qwant.com/", paging: true, safesearch: true, languages: true, network: "qwant", Qwant.search("news", size: 10) { item in
        SearchResult(url: item["url"].text, title: item["title"].text, content: item["desc"].text).with(thumbnail: item["media"][0]["pict"]["url"].text, date: Qwant.date(item))
    }),
    optional("tagesschau", "ts", ["news"], "https://tagesschau.de", paging: true, fromJSON({
        "https://www.tagesschau.de/api2u/search?searchText=\($0.q)&pageSize=10&resultPage=\($0.pageno - 1)"
    }, list: ["searchResults"]) { item in
        let thumbnail = item["teaserImage"]["imageVariants"]["16x9-256"].text, date = item["date"].date, content = item["firstSentence"].text
        if item["type"].text == "video" {
            let video = ["h264s", "h264m", "h264l", "h264xl"].lazy.compactMap { item["streams"][$0].string }.first
            return videoResult(url: video ?? "https://www.tagesschau.de/multimedia/video/\(item["sophoraId"].text).html", title: item["title"].text.replacing("_vapp.mxf", with: ""), content: content,
                               iframe: video ?? "", thumbnail: thumbnail).with(date: date)
        }
        guard let url = item["shareURL"].string else { return nil }
        return SearchResult(url: url, title: item["title"].text, content: content).with(thumbnail: thumbnail, date: date)
    }),

    // MARK: Knowledge
    optional("wikibooks", "wb", ["general", "wikimedia"], "https://www.wikibooks.org/", paging: true, weight: 0.5, mediawiki("https://{language}.wikibooks.org/")),
    optional("wikiquote", "wq", ["general", "wikimedia"], "https://www.wikiquote.org/", paging: true, weight: 0.5, mediawiki("https://{language}.wikiquote.org/")),
    optional("wikisource", "ws", ["general", "wikimedia"], "https://www.wikisource.org/", paging: true, weight: 0.5, mediawiki("https://{language}.wikisource.org/")),
    optional("wikispecies", "wsp", ["general", "science", "wikimedia"], "https://species.wikimedia.org/", paging: true, mediawiki("https://species.wikimedia.org/")),
    optional("wikiversity", "wv", ["general", "wikimedia"], "https://www.wikiversity.org/", paging: true, weight: 0.5, mediawiki("https://{language}.wikiversity.org/")),
    optional("wikivoyage", "wy", ["general", "wikimedia"], "https://www.wikivoyage.org/", paging: true, weight: 0.5, mediawiki("https://{language}.wikivoyage.org/")),
    optional("ddg definitions", "ddd", [], "https://duckduckgo.com/", weight: 2, network: "duckduckgo", Definitions.search),
    optional("duden", "du", ["dictionaries"], "https://www.duden.de", paging: true, fromHTML({
        "https://www.duden.de/suchen/dudenonline/\($0.q)" + ($0.pageno > 1 ? "?search_api_fulltext=&page=\($0.pageno - 1)" : "")
    }, allow: [404], rows: "//section[not(contains(@class, 'essay'))][.//h2/a]") { row in
        guard let href = row.first(".//h2/a/@href")?.raw else { return nil }
        // soft hyphens show where words can be divided
        return SearchResult(url: absolute(href, "https://www.duden.de"), title: row.text(".//h2/a").replacing("\u{AD}", with: ""), content: row.text(".//p").replacing("\u{AD}", with: ""))
    }),
    optional("emojipedia", "em", [], "https://emojipedia.org", timeout: 4, fromHTML({ "https://emojipedia.org/search?q=\($0.q)" }, rows: "//div[starts-with(@class, 'EmojisList')]/a") { row in
        row.first("./@href").map { SearchResult(url: "https://emojipedia.org" + $0.raw, title: row.text) }
    }),
    optional("jisho", "js", ["dictionaries"], "https://jisho.org", Jisho.search),
    // one result per meaning, SearXNG has one per synonym and mixes up the meanings
    optional("woxikon.de synonyme", "woxi", ["dictionaries"], "https://www.woxikon.de/", timeout: 5) { request in
        let page = "https://synonyme.woxikon.de/synonyme/\(request.q).php"
        let doc = try await request.http.get(page, allow: [404]).html()
        return EngineOutput(results: doc.nodes("//li[contains(@class, 'synonyms-list-item')]").compactMap { row in
            guard let group = row.first(".//div[@class='synonyms-list-content']/@id")?.raw else { return nil }
            let words = row.nodes(".//div[@class='upper-synonyms']/a").map(\.text)
            return words.isEmpty ? nil : SearchResult(url: "\(page)#\(group)", title: row.text(".//div[contains(@class, 'synonyms-list-group')]"), content: words.joined(separator: ", "))
        })
    },
    optional("openlibrary", "ol", ["general", "books"], "https://openlibrary.org", paging: true, timeout: 10, fromJSON({
        "https://openlibrary.org/search.json?q=\($0.q)&page=\($0.pageno)&limit=10&fields=key,title,author_name,first_publish_year,first_sentence,isbn,subject,place,lending_identifier_s,cover_i"
    }, headers: ["User-Agent": HTTPClient.honest], list: ["docs"]) { item in
        guard let key = item["key"].string else { return nil }
        var result = paperResult(url: "https://openlibrary.org" + key, title: item["title"].text, content: item["first_sentence"].texts.joined(separator: " / "), authors: item["author_name"].texts,
                                 tags: Array(item["subject"].texts.prefix(10) + item["place"].texts.prefix(10)), date: item["first_publish_year"].date)
        result.extra["isbn"] = .strings(item["isbn"].texts.prefix(5))
        result.thumbnail = item["cover_i"].string.map { "https://covers.openlibrary.org/b/id/\($0)-M.jpg" } ?? ""
        return result
    }),
    optional("openmeteo", "om", ["weather"], "https://open-meteo.com", OpenMeteo.search),
    optional("duckduckgo weather", "ddw", ["weather"], "https://duckduckgo.com/", languages: true, network: "duckduckgo", DuckDuckGoWeather.search),
    optional("geizhals", "geiz", ["shopping"], "https://geizhals.de", paging: true, fromHTML({ request in
        let sort = request.query.firstMatch(of: /sort:(\w+)/).flatMap { ["price": "p", "asc": "p", "desc": "-p"][String($0.1)] }
        let query = request.query.replacing(/sort:\w+/, with: "").collapsed
        return "https://geizhals.de/?" + formEncode(["fs": query, "pg": String(request.pageno), "toggle_all": "1", "sort": sort])
    }, rows: "//article[contains(@class, 'galleryview__item')]") { row in
        guard let link = row.first(".//h3/a"), let href = link.first("./@href")?.raw else { return nil }
        let image = row.first(".//img[@class='galleryview__image']")
        // the picture has the long name of the product
        var result = SearchResult(url: absolute(href, "https://geizhals.de"), title: link.text, content: image?.first("./@title")?.text ?? "", template: "products.html")
        result.metadata = joined(row.text(".//span[contains(@class, 'stars-rating-label-bottom')]"), row.text(".//div[contains(@class, 'galleryview__offercount')]"), by: ", ")
        result.thumbnail = image?.first("./@src")?.raw ?? ""
        result.extra["price"] = row.text(".//span[@class='price']").nonEmpty.map { .string("from " + $0) } ?? .null
        return result
    }),
    optional("steam", "stm", [], "https://store.steampowered.com/", fromJSON({ "https://store.steampowered.com/api/storesearch/?term=\($0.q)&cc=us&l=en" }, list: ["items"]) { item in
        let price = item["price"], platforms = item["platforms"].object.filter { $0.value.isTrue }.keys.sorted().joined(separator: ", ")
        return SearchResult(url: "https://store.steampowered.com/app/" + item["id"].text, title: item["name"].text,
                            content: joined(price.isNull ? nil : "Price: " + String(format: "%.2f ", (price["final"].double ?? 0) / 100) + price["currency"].text, "Platforms: " + platforms)).with(thumbnail: item["tiny_image"].text)
    }),

    // MARK: Science
    optional("crossref", "cr", ["science", "scientific publications"], "https://www.crossref.org/", paging: true, timeout: 30, fromJSON({
        "https://api.crossref.org/works?query=\($0.q)&offset=\($0.offset(20))"
    }, headers: ["User-Agent": HTTPClient.honest], list: ["message", "items"]) { item in
        guard item["type"].text != "component", let title = item["title"][0].string ?? item["container-title"][0].string else { return nil }
        let date = item["published"]["date-parts"][0].array.compactMap(\.int)
        var result = paperResult(url: item["resource"]["primary"]["URL"].string ?? item["URL"].text, title: htmlToText(title), content: htmlToText(item["abstract"].text),
                                 authors: item["author"].array.map { joined($0["given"].string, $0["family"].string, by: " ") }.filter { !$0.isEmpty }, journal: item["container-title"][0].text,
                                 doi: item["DOI"].text, tags: item["subject"].texts, type: item["type"].text,
                                 date: date.first.flatMap { parseDate(String(format: "%04d-%02d-%02d", $0, date.count > 1 ? date[1] : 1, date.count > 2 ? date[2] : 1)) })
        result.extra["publisher"] = item["publisher"]; result.extra["volume"] = item["volume"]; result.extra["pages"] = item["page"]
        return result
    }),
    optional("openalex", "oa", ["science", "scientific publications"], "https://openalex.org/", paging: true, languages: true, timeout: 5, OpenAlex.search),

    // MARK: IT
    optional("alpine linux packages", "alp", ["packages", "it"], "https://www.alpinelinux.org", paging: true, fromHTML({ request in
        let arch = request.query.firstMatch(of: /x86_64|x86|aarch64|armhf|ppc64le|s390x|armv7|riscv64/).map { String($0.0) }
        let name = arch.map { request.query.replacing($0, with: "").collapsed } ?? request.query
        return "https://pkgs.alpinelinux.org/packages?name=*\(name.percentEncoded)*&page=\(request.pageno)&arch=\(arch ?? "x86_64")"
    }, rows: "//table/tbody/tr[count(td) >= 9]") { row in
        let cell = { (name: String) in row.text("./td[contains(@class, '\(name)')]") }
        guard let href = row.first("./td[contains(@class, 'package')]/a/@href")?.raw else { return nil }
        return packageResult(url: "https://pkgs.alpinelinux.org" + href, title: cell("package"), version: cell("version"), maintainer: cell("maintainer"), tags: [cell("repo")], license: cell("license"),
                             homepage: row.first("./td[contains(@class, 'url')]/a/@href")?.raw ?? "", date: parseDate(cell("bdate")))
    }),
    optional("apk mirror", "apkm", ["it", "apps"], "https://www.apkmirror.com", paging: true, timeout: 4, fromHTML({
        "https://www.apkmirror.com/?post_type=app_release&searchtype=apk&page=\($0.pageno)&s=\($0.q)"
    }, rows: "//div[@id='content']//div[@class='listWidget']/div/div[@class='appRow']") { row in
        guard let href = row.first(".//h5/a/@href")?.raw else { return nil }
        return SearchResult(url: "https://www.apkmirror.com\(href)#downloads", title: row.text(".//h5/a")).with(thumbnail: row.first(".//img/@src").map { absolute($0.raw, "https://www.apkmirror.com") } ?? "")
    }),
    optional("apple app store", "aps", ["it", "apps"], "https://www.apple.com/app-store/", safesearch: true, fromJSON({
        "https://itunes.apple.com/search?term=\($0.q)&media=software&explicit=\($0.safesearch > 0 ? "No" : "Yes")"
    }, list: ["results"]) { item in
        SearchResult(url: item["trackViewUrl"].text, title: item["trackName"].text, content: item["description"].text)
            .with(thumbnail: item["artworkUrl100"].text, date: item["currentVersionReleaseDate"].date, author: item["sellerName"].text)
    }),
    optional("baidu kaifa", "bdk", ["it"], "https://kaifa.baidu.com/", paging: true, network: "baidu", fromJSON({
        "https://kaifa.baidu.com/rest/v1/search?" + formEncode(["wd": $0.query, "pageSize": "10", "pageNum": String($0.pageno), "paramList": "page_num=\($0.pageno),page_size=10", "position": "0"])
    }, list: ["data", "documents", "data"]) { item in
        let page = item["techDocDigest"]
        return SearchResult(url: page["url"].text, title: htmlToText(page["title"].text), content: htmlToText(page["summary"].text))
    }),
    optional("cachy os packages", "cos", ["packages", "it"], "https://packages.cachyos.org", paging: true, fromJSON({
        "https://packages.cachyos.org/api/search?search=\($0.q)&page_size=15&current_page=\($0.pageno)"
    }, list: ["packages"]) { item in
        let name = item["pkg_name"].text, repo = item["repo_name"].text, arch = item["pkg_arch"].text
        return packageResult(url: "https://packages.cachyos.org/package/\(repo)/\(arch)/\(name)", title: "\(name) (\(repo))", content: item["pkg_desc"].text, name: name, version: item["pkg_version"].text, tags: [arch],
                             date: item["pkg_builddate"].timestamp)
    }),
    optional("crates.io", "crates", ["it", "packages", "cargo"], "https://crates.io/", paging: true, timeout: 6, fromJSON({
        "https://crates.io/api/v1/crates?page=\($0.pageno)&q=\($0.q)&per_page=10"
    }, headers: ["User-Agent": HTTPClient.honest], list: ["crates"]) { item in
        packageResult(url: "https://crates.io/crates/" + item["name"].text, title: item["name"].text, content: item["description"].text, version: item["newest_version"].string ?? item["max_version"].text,
                      tags: item["keywords"].texts, homepage: item["homepage"].string ?? item["documentation"].text, source: item["repository"].text, date: item["updated_at"].date)
    }),
    optional("discuss.python", "dpy", ["it", "q&a"], "https://discuss.python.org", paging: true, timeRange: true, discourse("https://discuss.python.org")),
    optional("caddy.community", "caddy", ["it", "q&a"], "https://caddy.community", paging: true, timeRange: true, discourse("https://caddy.community")),
    optional("pi-hole.community", "pi", ["it", "q&a"], "https://discourse.pi-hole.net", paging: true, timeRange: true, discourse("https://discourse.pi-hole.net")),
    // finds exact names only. It has the package of every registry, which can be several MB without the limit
    optional("ecosystems", "ecosys", ["packages", "it"], "https://ecosyste.ms/", timeout: 6, fromJSON({ "https://packages.ecosyste.ms/api/v1/packages/lookup?name=\($0.q)&per_page=20" },
        headers: ["User-Agent": HTTPClient.honest]) { item in
        guard let url = item["registry_url"].string ?? item["homepage"].string ?? item["repository_url"].string else { return nil }
        return packageResult(url: url, title: "\(item["name"].text) (\(item["ecosystem"].text))", content: item["description"].text, name: item["name"].text, version: item["latest_release_number"].text,
                             popularity: item["downloads"].double.map { humanizeNumber($0) + " downloads" } ?? "", license: item["licenses"].text, homepage: item["homepage"].text,
                             source: item["repository_url"].text, date: item["latest_release_published_at"].date)
    }),
    optional("fdroid", "fd", ["it", "apps"], "https://f-droid.org/", paging: true, fromHTML({ "https://search.f-droid.org/?q=\($0.q)&page=\($0.pageno)&lang=" }, rows: "//a[@class='package-header']") { row in
        guard let url = row.first("./@href")?.raw else { return nil }
        return SearchResult(url: url, title: row.text("./div/h4[@class='package-name']"), content: joined(row.text("./div/div/span[@class='package-summary']"), row.text("./div/div/span[@class='package-license']"), by: " - "))
            .with(thumbnail: row.first("./img[@class='package-icon']/@src").map { absolute($0.raw, "https://search.f-droid.org") } ?? "")
    }),
    optional("gitea.com", "gitea", ["it", "repos"], "https://gitea.com", paging: true, fromJSON({
        "https://gitea.com/api/v1/repos/search?q=\($0.q)&limit=10&sort=updated&order=desc&page=\($0.pageno)"
    }, list: ["data"]) { item in
        guard let url = item["html_url"].string else { return nil }
        return packageResult(url: url, title: item["full_name"].text, content: joined(item["language"].string, item["description"].string, by: " / "), name: item["name"].text,
                             maintainer: item["owner"]["username"].text, tags: item["topics"].texts, popularity: item["stars_count"].text, homepage: item["website"].text,
                             source: item["clone_url"].text, thumbnail: item["avatar_url"].text.nonEmpty ?? item["owner"]["avatar_url"].text, date: item["updated_at"].date ?? item["created_at"].date)
    }),
    optional("gitlab", "gl", ["it", "repos"], "https://gitlab.com", paging: true, fromJSON({ "https://gitlab.com/api/v4/projects?search=\($0.q)&page=\($0.pageno)" }) { item in
        packageResult(url: item["web_url"].text, title: item["name"].text, content: item["description"].text, maintainer: item["namespace"]["name"].text, tags: item["tag_list"].texts,
                      popularity: item["star_count"].text, homepage: item["readme_url"].text, source: item["http_url_to_repo"].text, thumbnail: item["avatar_url"].text,
                      date: item["last_activity_at"].date ?? item["created_at"].date)
    }),
    optional("google play apps", "gpa", ["it", "apps"], "https://play.google.com/", network: "google play", fromHTML({ "https://play.google.com/store/search?q=\($0.q)&c=apps" },
        rows: "//c-wiz[@jsrenderer='RBsfwb']//div[@role='listitem'][.//span[@class='DdYX5']]") { row in
        guard let href = row.first(".//a/@href")?.raw else { return nil }
        return SearchResult(url: absolute(href, "https://play.google.com"), title: row.text(".//span[@class='DdYX5']"), content: row.text(".//span[@class='wMUdtb']"))
            .with(thumbnail: row.nodes(".//img/@src").last?.raw ?? "")
    }),
    optional("hackernews", "hn", ["it"], "https://news.ycombinator.com/", paging: true, timeRange: true, fromJSON({ request in
        let days = request.timeRange.flatMap { ["day": 1, "week": 7, "month": 30, "year": 365][$0] }, since = days.map { Int(Date.now.timeIntervalSince1970) - $0 * 86400 }
        return "https://hn.algolia.com/api/v1/\(since == nil ? "search" : "search_by_date")?" + formEncode([
            "query": request.query, "page": String(request.pageno - 1), "hitsPerPage": "30", "tags": "story", "advancedSyntax": "true", "numericFilters": since.map { "created_at_i>\($0)" },
        ])
    }, list: ["hits"]) { item in
        let points = item["points"].int ?? 0, comments = item["num_comments"].int ?? 0
        return SearchResult(url: "https://news.ycombinator.com/item?id=" + item["objectID"].text, title: item["title"].string ?? "author: " + item["author"].text,
                            content: item["url"].string ?? htmlToText(item["comment_text"].string ?? item["story_text"].text))
            .with(date: item["created_at_i"].timestamp, metadata: points + comments > 0 ? "points: \(points) | comments: \(comments)" : "", author: item["author"].text)
    }),
    optional("hex", "hex", ["it", "packages"], "https://hex.pm/", paging: true, fromJSON({
        "https://hex.pm/api/packages/?page=\($0.pageno)&per_page=10&sort=recent_downloads&search=\($0.q)"
    }, headers: ["User-Agent": HTTPClient.honest]) { item in
        let meta = item["meta"], links = meta["links"].object
        return packageResult(url: item["html_url"].text, title: item["name"].text, content: meta["description"].text, version: item["latest_version"].string ?? meta["latest_version"].text,
                             maintainer: meta["maintainers"].texts.joined(separator: ", "), license: meta["licenses"].texts.joined(separator: ", "), homepage: item["docs_html_url"].text,
                             source: links.first { $0.key.lowercased().contains("github") || $0.key.lowercased().contains("source") }?.value.text ?? "", date: item["updated_at"].date)
    }),
    optional("huggingface", "hf", ["it", "repos"], "https://huggingface.co/", network: "huggingface", huggingFace("models")),
    optional("huggingface datasets", "hfd", ["it", "repos"], "https://huggingface.co/datasets", network: "huggingface", huggingFace("datasets")),
    optional("huggingface spaces", "hfs", ["it", "repos"], "https://huggingface.co/spaces", network: "huggingface", huggingFace("spaces")),
    optional("lib.rs", "lrs", ["it", "packages"], "https://lib.rs", fromHTML({ "https://lib.rs/search?q=\($0.q)" }, rows: "/html/body/main/div/ol/li/a") { row in
        guard let href = row.first("./@href")?.raw else { return nil }
        return packageResult(url: absolute(href, "https://lib.rs"), title: row.text("./div[@class='h']/h4"), content: row.text("./div[@class='h']/p"), version: row.text("./div[@class='meta']/span[contains(@class, 'version')]"),
                             tags: row.nodes("./div[@class='meta']/span[contains(@class, 'k')]/text()").map(\.text), popularity: row.text("./div[@class='meta']/span[@class='downloads']"))
    }),
    optional("metacpan", "cpan", ["it", "packages"], "https://metacpan.org/", paging: true, fromJSON({ "https://fastapi.metacpan.org/v1/search/web?q=\($0.q)&size=20&page=\($0.pageno)" },
        headers: ["User-Agent": HTTPClient.honest], list: ["results"]) { item in
        let module = item["hits"][0]
        return module["documentation"].string.map { SearchResult(url: "https://metacpan.org/pod/" + $0, title: $0, content: module["abstract"].text).with(date: module["date"].date, author: module["author"].text) }
    }),
    optional("microsoft learn", "msl", ["it"], "https://learn.microsoft.com", paging: true, languages: true, fromJSON({
        "https://learn.microsoft.com/api/search?search=\($0.q)&locale=\($0.locale == "all" ? "en-us" : $0.locale)&%24top=10&%24skip=\($0.offset(10))&expandScope=true&partnerId=LearnSite"
    }, list: ["results"]) { item in SearchResult(url: item["url"].text, title: item["title"].text, content: item["description"].text) }),
    optional("national vulnerability database", "nvd", ["it"], "https://nvd.nist.gov", paging: true) { request in
        let url = "https://nvd.nist.gov/extensions/nudp/services/json/nvd/cve/search/results?resultType=records&keyword=\(request.q)&rowCount=10&offset=\(request.offset(10))"
        let json = try await request.http.get(url, headers: ["Referer": "https://nvd.nist.gov/vuln/search"]).json()
        return EngineOutput(results: json["response"][0]["grid"]["vulnerabilities"].array.compactMap { item in
            let cve = item["cve"], score = cve["metrics"]["cvssMetricV31"][0]["cvssData"]
            guard let id = cve["id"].string else { return nil }
            return SearchResult(url: "https://nvd.nist.gov/vuln/detail/" + id, title: id, content: cve["descriptions"][0]["value"].text)
                .with(date: cve["published"].date, metadata: score.isNull ? "" : "Severity: \(score["baseSeverity"].text) | CVSS Score: \(score["baseScore"].text)")
        })
    },
    optional("nixos wiki", "nixw", ["it", "software wikis"], "https://wiki.nixos.org/", paging: true, mediawiki("https://wiki.nixos.org/")),
    optional("npm", "npm", ["it", "packages"], "https://npms.io/", paging: true, timeout: 5, fromJSON({ "https://api.npms.io/v2/search?from=\($0.offset(25))&q=\($0.q)&size=25" }, list: ["results"]) { item in
        let package = item["package"], links = package["links"]
        return packageResult(url: links["npm"].text, title: package["name"].text, content: package["description"].text, version: package["version"].text, maintainer: package["author"]["name"].text,
                             tags: item["flags"].object.keys.sorted() + package["keywords"].texts, homepage: links["homepage"].text, source: links["repository"].text, date: package["date"].date)
    }),
    optional("nuget", "nuget", ["it", "packages"], "https://www.nuget.org", paging: true) { request in
        var service = await EngineCache.shared.get("nuget service")
        if service == nil {
            let index = try await request.http.get("https://api.nuget.org/v3/index.json").json()
            service = index["resources"].array.first { $0["@type"].text.hasPrefix("SearchQueryService") }?["@id"].string
            if let service { await EngineCache.shared.set("nuget service", service, seconds: 86400) }
        }
        guard let service else { throw EngineError.parsing }
        let json = try await request.http.get("\(service)?q=\(request.q)&skip=\(request.offset(20))&take=20").json()
        return EngineOutput(results: json["data"].array.map { item in
            packageResult(url: "https://www.nuget.org/packages/\(item["id"].text)/\(item["version"].text)", title: item["id"].text, content: item["description"].text, version: item["version"].text,
                          maintainer: item["authors"].texts.joined(separator: ", "), tags: item["tags"].texts, popularity: item["totalDownloads"].double.map { humanizeNumber($0) + " downloads" } ?? "",
                          homepage: item["projectUrl"].text)
        })
    },
    optional("ollama", "ollama", ["it", "repos"], "https://ollama.com", fromHTML({ "https://ollama.com/search?q=\($0.q)" }, rows: "//ul[@role='list']/li/a[.//h2]") { row in
        guard let href = row.first("./@href")?.raw else { return nil }
        let updated = row.first(".//span[starts-with(@title, 'Updated ')]/@title")?.text.replacing("Updated ", with: "")
        return SearchResult(url: absolute(href, "https://ollama.com"), title: row.text(".//h2"), content: row.text(".//p")).with(date: parseDate(updated), metadata: row.first(".//span[contains(@title, 'downloads')]/@title")?.text ?? "")
    }),
    optional("packagist", "pack", ["it", "packages"], "https://packagist.org", paging: true, timeout: 5,
             jsonSearch(url: { "https://packagist.org/search.json?q=\($0)&page=\($1)" }, results: "results", link: "url", title: "name", content: "description")),
    optional("pkg.go.dev", "pgo", ["packages", "it"], "https://pkg.go.dev/", fromJSON({ "https://pkg.go.dev/v1/search?q=\($0.q)" }, list: ["items"]) { item in
        packageResult(url: "https://pkg.go.dev/" + item["packagePath"].text, title: item["packagePath"].text, content: item["synopsis"].text, version: item["version"].text)
    }),
    optional("pub.dev", "pd", ["packages", "it"], "https://pub.dev/", paging: true, xpathSearch({ "https://pub.dev/packages?q=\($0.q)&page=\($0.pageno)" }, rows: "//div[contains(@class, 'packages-item')]",
        link: "./div/h3/a/@href", title: "./div/h3/a", content: "./div/div/div[contains(@class, 'packages-description')]/span")),
    optional("repology", "rep", ["packages", "it"], "https://repology.org", Repology.search),
    optional("rubygems", "rbg", ["it", "packages"], "https://rubygems.org/", paging: true, fromHTML({ "https://rubygems.org/search?page=\($0.pageno)&query=\($0.q)" }, rows: "//a[.//h2[@data-testid='rubygem-name']]") { row in
        guard let href = row.first("./@href")?.raw else { return nil }
        return packageResult(url: absolute(href, "https://rubygems.org"), title: row.text(".//h2"), content: row.text(".//p"), version: row.text(".//code"), popularity: row.text(".//span[starts-with(@title, 'Total downloads')]"))
    }),
    optional("voidlinux", "void", ["packages", "it"], "https://voidlinux.org/packages/") { request in
        let arch = request.query.firstMatch(of: /aarch64-musl|armv6l-musl|armv7l-musl|x86_64-musl|aarch64|armv6l|armv7l|i686|x86_64/).map { String($0.0) }
        let query = arch.map { request.query.replacing($0, with: "").collapsed } ?? request.query
        let json = try await request.http.get("https://xq-api.voidlinux.org/v1/query/\(arch ?? "x86_64")?q=\(query.percentEncoded)").json()
        var order: [String] = [], groups: [String: [JSON]] = [:]
        for item in json["data"].array {
            let source = item["name"].text.replacing(/-(32bit|dbg)$/, with: "")
            if groups[source] == nil { order.append(source) }
            groups[source, default: []].append(item)
        }
        return EngineOutput(results: order.compactMap { source in
            guard let items = groups[source], let first = items.first else { return nil }
            let names = items.map { $0["name"].text }.joined(separator: " | ")
            return packageResult(url: "https://github.com/void-linux/void-packages/tree/master/srcpkgs/" + source, title: names,
                                 content: "\(first["short_desc"].text) - \(humanizeBytes(first["filename_size"].double ?? 0))", version: "v\(first["version"].text)_\(first["revision"].text)", tags: items.map { $0["repository"].text })
        })
    },

    // MARK: Files
    optional("btdigg", "bt", ["files"], "https://btdig.com", paging: true, fromHTML({ "https://btdig.com/search?q=\($0.q)&p=\($0.pageno - 1)" }, rows: "//div[@class='one_result']") { row in
        guard let href = row.first(".//div[@class='torrent_name']//a/@href")?.raw else { return nil }
        var result = torrentResult(url: absolute(href, "https://btdig.com"), title: row.text(".//div[@class='torrent_name']//a"), magnet: row.first(".//div[@class='torrent_magnet']//a/@href")?.raw ?? "",
                                   seed: "N/A", leech: "N/A", filesize: row.text(".//span[@class='torrent_size']"), date: nil)
        result.content = row.nodes(".//div[@class='torrent_excerpt']/div").map(\.text).joined(separator: " | ")
        return result
    }),
    optional("nyaa", "nt", ["files"], "https://nyaa.si/", paging: true, fromHTML({ "https://nyaa.si/?q=\($0.q)&p=\($0.pageno)" }, rows: "//table[contains(@class, 'torrent-list')]//tr[not(th)]") { row in
        guard let href = row.first(".//td[2]/a[last()]/@href")?.raw else { return nil }
        let number = { (column: Int) in row.text(".//td[\(column)]") }
        var result = torrentResult(url: absolute(href, "https://nyaa.si"), title: row.text(".//td[2]/a[last()]"), magnet: row.first(".//td[3]/a[starts-with(@href, 'magnet')]/@href")?.raw ?? "",
                                   seed: number(6), leech: number(7), filesize: number(4), date: parseDate(number(5)))
        result.content = "Category: \"\(row.first(".//td[1]/a[1]/@title")?.text ?? "")\". Downloaded \(number(8)) times."
        return result
    }),
    Engine(name: "solidtorrents", shortcut: "solid", categories: ["files"], website: "https://www.solidtorrents.to/", paging: true, timeout: 4, search: SolidTorrents.search),
]

private func discourse(_ base: String) -> EngineSearch {
    { request in
        guard request.query.count > 2 else { return EngineOutput() }
        let days = request.timeRange.flatMap { ["day": 1, "week": 7, "month": 31, "year": 365][$0] }
        let query = request.query + " order:likes" + (days.map { " after:" + formatDate(.now.addingTimeInterval(Double(-$0) * 86400), "yyyy-MM-dd") } ?? "")
        let json = try await request.http.get("\(base)/search.json?" + formEncode(["q": query, "page": String(request.pageno)]), headers: ["Accept": "application/json", "User-Agent": HTTPClient.honest]).json()
        let topics = Dictionary(json["topics"].array.map { ($0["id"].text, $0) }) { first, _ in first }
        return EngineOutput(results: json["posts"].array.compactMap { post in
            guard let topic = topics[post["topic_id"].text] else { return nil }
            let comments = topic["posts_count"].int ?? 0
            let state = topic["has_accepted_answer"].isTrue ? "answered" : comments > 1 ? (topic["closed"].isTrue ? "closed" : "open") : nil
            return SearchResult(url: "\(base)/p/\(post["id"].text)", title: htmlToText(topic["title"].text), content: htmlToText(post["blurb"].text))
                .with(date: topic["created_at"].date, metadata: joined("@" + post["username"].text, comments > 1 ? "comments: \(comments)" : nil, state))
        })
    }
}

private func huggingFace(_ kind: String) -> EngineSearch {
    fromJSON({ "https://huggingface.co/api/\(kind)?direction=-1&limit=100&search=\($0.q)" }) { item in
        SearchResult(url: "https://huggingface.co/\(kind == "models" ? "" : kind + "/")\(item["id"].text)", title: item["id"].text, content: htmlToText(joined(
            item["likes"].int.flatMap { $0 > 0 ? "Likes: \($0)" : nil }, item["downloads"].int.flatMap { $0 > 0 ? "Downloads: \(formatDecimal(Double($0)))" : nil },
            item["tags"].texts.isEmpty ? nil : "Tags: " + item["tags"].texts.joined(separator: ", "), item["description"].string.map { "Description: " + $0 }))).with(date: item["createdAt"].date)
    }
}

enum Quark {
    static let search: EngineSearch = { request in
        let range = request.timeRange.flatMap { ["day": "4", "week": "3", "month": "2", "year": "1"][$0] }.map { "&tl_request=" + $0 } ?? ""
        let response = try await request.http.get("https://quark.sm.cn/s?q=\(request.q)&layout=html&page=\(request.pageno)\(range)")
        if response.text.contains(/"action"\s*:\s*"captcha"/) { throw EngineError.captcha(suspend: 900) }
        return try parse(response.html())
    }

    /// The page consists of cards of many types. Their fields have different names but mean the same.
    static func parse(_ doc: HTMLDocument) -> EngineOutput {
        EngineOutput(results: doc.nodes("//script[@type='application/json'][starts-with(@id, 's-data-')]").compactMap { JSON(text: $0.raw)?["data"]["initialData"] }.flatMap { card in
            [card, card["data"]] + card["list"].array + card["feed"].array
        }.compactMap { card in
            let text = { (keys: [JSON]) in htmlToText(keys.lazy.compactMap(\.string).first ?? "") }
            let title = text([card["titleProps"]["content"], card["title"]["content"], card["title"]])
            guard !title.isEmpty, let url = [card["sourceProps"]["dest_url"], card["source"]["dest_url"], card["source"]["url"], card["normal_url"], card["url"]].lazy.compactMap(\.string).first(where: { $0.hasPrefix("http") }) else { return nil }
            let time = card["sourceProps"]["time"].double ?? card["source"]["time"].double ?? 0
            return SearchResult(url: url, title: title, content: text([card["summaryProps"]["content"], card["summary"]["content"], card["summary"], card["message"]["replyContent"], card["show_body"], card["abstract"], card["desc"], card["content"][0], card["content"]]))
                .with(thumbnail: card["picListProps"][0]["src"].string.map { $0.replacing("http://", with: "https://") } ?? "", date: time > 0 ? Date(timeIntervalSince1970: time) : nil)
        })
    }
}

/// DuckDuckGo's instant answers.
enum Definitions {
    static let search: EngineSearch = { request in
        parse(try await request.http.get("https://api.duckduckgo.com/?q=\(request.q)&format=json&pretty=0&no_redirect=1&d=1").json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        let heading = json["Heading"].text, abstract = json["AbstractURL"].text
        var output = EngineOutput()
        if let answer = json["Answer"].string, !["calc", "ip"].contains(json["AnswerType"].text) { output.answers.append(Answer(answer: htmlToText(answer), url: abstract)) }
        for topic in json["RelatedTopics"].array where !topic["FirstURL"].isNull {
            // the name of the topic is the link text, the rest explains it
            let name = HTMLDocument(html: topic["Result"].text)?.first("//a")?.text ?? ""
            if !name.isEmpty, name != heading, !name.hasPrefix("http") { output.suggestions.append(name) }
        }
        guard !heading.isEmpty, !abstract.isEmpty else { return output }
        var box = Infobox(title: heading, id: abstract.replacing("http:", with: "https:"), content: joined(json["Definition"].string, json["Abstract"].string, by: " "),
                          imgSrc: json["Image"].string.map { absolute($0, "https://duckduckgo.com") } ?? "")
        box.urls = json["Results"].array.compactMap { item in item["FirstURL"].string.map { Infobox.Link(title: item["Text"].text, url: $0) } } + [.init(title: json["AbstractSource"].text, url: abstract)]
        for info in json["Infobox"]["content"].array where info["data_type"].text == "string" && info["label"].text != "Website" {
            if let value = info["value"].string { box.attributes.append(.init(label: info["label"].text, value: value)) }
        }
        output.results = [SearchResult(url: abstract, title: heading, content: box.content)]
        output.infoboxes = [box]
        return output
    }
}

/// Japanese dictionary.
enum Jisho {
    static let search: EngineSearch = { request in
        parse(try await request.http.get("https://jisho.org/api/v1/search/words?keyword=" + request.q).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        var output = EngineOutput()
        for word in json["data"].array {
            let forms = word["japanese"].array.map { form in form["word"].string.map { $0 + (form["reading"].string.map { " (\($0))" } ?? "") } ?? form["reading"].text }
            let meanings = word["senses"].array.map { ($0["parts_of_speech"].texts.joined(separator: ", "), $0["english_definitions"].texts.joined(separator: "; ")) }
            guard let first = forms.first else { continue }
            let url = "https://jisho.org/word/" + word["slug"].text.percentEncoded, content = meanings.map { $0.1 + "." }.joined(separator: " ")
            output.results.append(SearchResult(url: url, title: forms.joined(separator: ", "), content: content.count > 300 ? content.prefix(300) + "..." : content))
            if output.infoboxes.isEmpty {
                output.infoboxes = [Infobox(title: first, id: url, content: forms.count > 1 ? "Other forms: " + forms.dropFirst().joined(separator: ", ") : "", urls: [.init(title: "Jisho.org", url: url)],
                                            attributes: meanings.map { .init(label: $0.0.isEmpty ? "Meaning" : $0.0, value: $0.1) })]
            }
        }
        return output
    }
}

enum OpenAlex {
    static let search: EngineSearch = { request in
        let filter = request.locale == "all" ? "" : "&filter=language:" + request.language
        return parse(try await request.http.get("https://api.openalex.org/works?search=\(request.q)&page=\(request.pageno)&per-page=10&sort=relevance_score:desc\(filter)", headers: ["User-Agent": HTTPClient.honest]).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["results"].array.compactMap { item in
            guard let title = item["title"].string else { return nil }
            let place = item["primary_location"], page = place["landing_page_url"].string, biblio = item["biblio"]
            // the abstract comes as word -> positions
            let words = item["abstract_inverted_index"].object.flatMap { word, positions in positions.array.compactMap(\.int).map { ($0, word) } }.sorted { $0.0 < $1.0 }.map(\.1)
            var result = paperResult(url: page ?? item["id"].text, title: htmlToText(title), content: words.joined(separator: " "), authors: item["authorships"].array.compactMap { $0["author"]["display_name"].string },
                                     journal: place["source"]["display_name"].text, doi: item["doi"].text.replacing("https://doi.org/", with: ""), tags: item["concepts"].array.compactMap { $0["display_name"].string },
                                     type: item["type"].text, comments: item["cited_by_count"].string.map { $0 + " citations" } ?? "", pdf: place["pdf_url"].string ?? item["open_access"]["oa_url"].text,
                                     html: page ?? "", date: item["publication_date"].date)
            result.extra["volume"] = biblio["volume"]; result.extra["number"] = biblio["issue"]
            result.extra["pages"] = .string(joined(biblio["first_page"].string, biblio["last_page"].string, by: "-"))
            return result
        })
    }
}

enum OpenMeteo {
    private static let conditions: [Int: String] = [
        0: "clear sky", 1: "fair", 2: "partly cloudy", 3: "cloudy", 45: "fog", 48: "fog", 51: "light rain", 53: "light rain", 55: "light rain", 56: "light sleet", 57: "light sleet", 61: "light rain", 63: "rain",
        65: "heavy rain", 66: "light sleet", 67: "light sleet", 71: "light snow", 73: "snow", 75: "heavy snow", 77: "snow", 80: "light rain showers", 81: "rain showers", 82: "heavy rain showers",
        85: "snow showers", 86: "heavy snow showers", 95: "rain and thunder", 96: "light snow and thunder", 99: "heavy snow and thunder",
    ]

    static let search: EngineSearch = { request in
        let place = try await request.http.get("https://geocoding-api.open-meteo.com/v1/search?name=\(request.q)&count=1").json()["results"][0]
        guard let latitude = place["latitude"].string, let longitude = place["longitude"].string else { return EngineOutput() }
        let fields = "temperature_2m,apparent_temperature,relative_humidity_2m,pressure_msl,wind_speed_10m,wind_direction_10m,weather_code"
        return parse(try await request.http.get("https://api.open-meteo.com/v1/forecast?latitude=\(latitude)&longitude=\(longitude)&timeformat=unixtime&timezone=auto&current=\(fields)&hourly=\(fields)&forecast_days=3").json(),
                     place: joined(place["name"].string, place["country"].string, by: ", "))
    }

    static func parse(_ json: JSON, place: String) -> EngineOutput {
        let hourly = json["hourly"], zone = TimeZone(identifier: json["timezone"].text) ?? .gmt
        let row = { (value: (String) -> JSON, title: String) in
            Weather.item(title: title, condition: conditions[value("weather_code").int ?? -1] ?? "", temperature: value("temperature_2m").double, feelsLike: value("apparent_temperature").double,
                         direction: value("wind_direction_10m").double, metersPerSecond: value("wind_speed_10m").double.map { $0 / 3.6 }, pressure: value("pressure_msl").double, humidity: value("relative_humidity_2m").double)
        }
        // every third hour is enough to read
        let hours = stride(from: 0, to: hourly["time"].array.count, by: 3).map { i in row({ hourly[$0][i] }, hourly["time"][i].timestamp.map { formatDate($0, "EEE, MMM d HH:mm", zone: zone) } ?? "") }
        return Weather.answer(service: "openmeteo", url: "https://open-meteo.com", now: row({ json["current"][$0] }, place), forecasts: hours)
    }
}

enum DuckDuckGoWeather {
    static let search: EngineSearch = { request in
        let text = try await request.http.get("https://duckduckgo.com/js/spice/forecast/\(request.q)/\(request.languageOrEnglish)").text
        guard let json = embeddedJSON(in: text, after: "ddg_spice_forecast(") else { return EngineOutput() }
        return parse(json, query: request.query)
    }

    static func parse(_ json: JSON, query: String) -> EngineOutput {
        guard !json["currentWeather"].isNull else { return EngineOutput() }
        let row = { (data: JSON, title: String) in
            // "MostlyCloudy" -> "mostly cloudy"
            let condition = data["conditionCode"].text.replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2)" }.lowercased()
            return Weather.item(title: title, condition: condition, temperature: data["temperature"].double, feelsLike: data["temperatureApparent"].double, direction: data["windDirection"].double,
                                metersPerSecond: data["windSpeed"].double.map { $0 / 3.6 }, pressure: data["pressure"].double, humidity: data["humidity"].double.map { $0 * 100 })
        }
        let hours = json["forecastHourly"]["hours"].array, zone = TimeZone(identifier: json["timezone"].text) ?? .current
        return Weather.answer(service: "duckduckgo weather", url: "https://duckduckgo.com/?q=weather+" + query.percentEncoded, now: row(json["currentWeather"], query),
                              forecasts: stride(from: 0, to: min(hours.count, 72), by: 3).map { row(hours[$0], hours[$0]["forecastStart"].date.map { formatDate($0, "EEE, MMM d HH:mm", zone: zone) } ?? "") })
    }
}

/// Reads the page as it is since 2026, SearXNG still expects the old one.
enum SolidTorrents {
    static let search: EngineSearch = { request in
        parse(try await request.http.get("https://bitsearch.to/search?q=\(request.q)&page=\(request.pageno)").html())
    }

    static func parse(_ doc: HTMLDocument) -> EngineOutput {
        EngineOutput(results: doc.nodes("//div[contains(@class, 'torrent-result-card')]").compactMap { row in
            guard let link = row.first(".//h3/a"), let href = link.first("./@href")?.raw else { return nil }
            let stat = { (icon: String) in row.text(".//span[i[contains(@class, '\(icon)')]]/span[1]") }
            var result = torrentResult(url: absolute(href, "https://bitsearch.to"), title: link.text, magnet: row.first(".//a[starts-with(@href, 'magnet:')]/@href")?.raw ?? "",
                                       seed: row.text(".//*[@data-swarm-field='seeders']"), leech: row.text(".//*[@data-swarm-field='leechers']"),
                                       filesize: row.first(".//div[contains(@class, 'torrent-result-meta')][1]//span[i[contains(@class, 'fa-download')]]/span")?.text ?? "", date: parseDate(stat("fa-calendar")))
            result.metadata = row.first(".//div[contains(@class, 'torrent-result-meta')][1]/span[1]/span")?.text ?? ""
            return result
        })
    }
}

enum Repology {
    static let search: EngineSearch = { request in
        parse(try await request.http.get("https://repology.org/api/v1/projects/?search=\(request.q)", headers: ["User-Agent": HTTPClient.honest]).json())
    }

    /// Up to 200 projects in no useful order, so the ones in the most repositories come first.
    static func parse(_ json: JSON) -> EngineOutput {
        let projects = json.object.map { (name: $0.key, packages: $0.value.array) }.sorted { ($1.packages.count, $0.name) < ($0.packages.count, $1.name) }
        return EngineOutput(results: projects.prefix(50).map { name, packages in
            let newest = packages.first { $0["status"].text == "newest" }?["version"].string
            return packageResult(url: "https://repology.org/project/\(name.percentEncoded)/versions", title: name, content: mostCommon(packages.compactMap { $0["summary"].string }),
                                 name: mostCommon(packages.compactMap { $0["visiblename"].string }), version: newest ?? mostCommon(packages.compactMap { $0["version"].string }),
                                 tags: Set(packages.map { $0["repo"].text }).sorted(), license: mostCommon(packages.flatMap { $0["licenses"].texts }))
        })
    }

    private static func mostCommon(_ values: [String]) -> String {
        Dictionary(grouping: values) { $0 }.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key ?? ""
    }
}
