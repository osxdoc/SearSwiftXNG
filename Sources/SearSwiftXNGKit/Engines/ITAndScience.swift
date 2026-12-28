import Foundation

let itEngines: [Engine] = [
    Engine(name: "github", shortcut: "gh", categories: ["it", "repos"], website: "https://github.com/", search: GitHub.search),
    Engine(name: "stackoverflow", shortcut: "st", categories: ["it", "q&a"], website: "https://stackoverflow.com", paging: true, network: "stackexchange", search: StackExchange.search("stackoverflow")),
    Engine(name: "askubuntu", shortcut: "ubuntu", categories: ["it", "q&a"], website: "https://askubuntu.com", paging: true, network: "stackexchange", search: StackExchange.search("askubuntu")),
    Engine(name: "superuser", shortcut: "su", categories: ["it", "q&a"], website: "https://superuser.com", paging: true, network: "stackexchange", search: StackExchange.search("superuser")),
    Engine(name: "mdn", shortcut: "mdn", categories: ["it"], website: "https://developer.mozilla.org", paging: true,
           search: jsonSearch(url: { "https://developer.mozilla.org/api/v1/search?q=\($0)&page=\($1)" }, results: "documents", link: "mdn_url", title: "title",
                              content: "summary", prefix: "https://developer.mozilla.org")),
    Engine(name: "docker hub", shortcut: "dh", categories: ["it", "packages"], website: "https://hub.docker.com", paging: true, search: DockerHub.search),
    Engine(name: "arch linux wiki", shortcut: "al", categories: ["it", "software wikis"], website: "https://wiki.archlinux.org/", paging: true, languages: true, search: ArchWiki.search),
    Engine(name: "gentoo", shortcut: "ge", categories: ["it", "software wikis"], website: "https://wiki.gentoo.org/", paging: true, timeout: 10,
           search: mediawiki("https://wiki.gentoo.org/", api: "api.php")),
    Engine(name: "hoogle", shortcut: "ho", categories: ["it", "packages"], website: "https://hoogle.haskell.org/", search: Hoogle.search),
    Engine(name: "mankier", shortcut: "man", categories: ["it"], website: "https://www.mankier.com/",
           search: jsonSearch(url: { query, _ in "https://www.mankier.com/api/v2/mans/?q=\(query)" }, results: "results", link: "url", title: "name", content: "description")),
]

private let openAIRE: @Sendable (EngineRequest) async throws -> EngineOutput = {
    let entity = "metadata/oaf:entity/oaf:result"
    return jsonSearch(url: { "https://api.openaire.eu/search/publications?format=json&page=\($1)&size=10&title=\($0)" }, results: "response/results/result",
                      link: entity + "/children/instance/webresource/url/$", title: entity + "/title/$", content: entity + "/description/$")
}()

let scienceEngines: [Engine] = [
    Engine(name: "arxiv", shortcut: "arx", categories: ["science", "scientific publications"], website: "https://arxiv.org", paging: true, search: ArXiv.search),
    Engine(name: "pubmed", shortcut: "pub", categories: ["science", "scientific publications"], website: "https://www.ncbi.nlm.nih.gov/pubmed/", search: PubMed.search),
    Engine(name: "europepmc", shortcut: "epmc", categories: ["science", "scientific publications"], website: "https://europepmc.org", paging: true, search: EuropePMC.search),
    Engine(name: "semantic scholar", shortcut: "se", categories: ["science", "scientific publications"], website: "https://www.semanticscholar.org/", paging: true, search: SemanticScholar.search),
    Engine(name: "openairepublications", shortcut: "oap", categories: ["science"], website: "https://www.openaire.eu/", paging: true, timeout: 5, search: openAIRE),
    Engine(name: "pdbe", shortcut: "pdb", categories: ["science"], website: "https://www.ebi.ac.uk/pdbe", search: PDBe.search),
]

enum GitHub {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        parse(try await request.http.get("https://api.github.com/search/repositories?sort=stars&order=desc&" + formEncode(["q": request.query]),
                                         headers: ["Accept": "application/vnd.github+json", "User-Agent": HTTPClient.honest]).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["items"].array.compactMap { item in
            guard let url = item["html_url"].string else { return nil }
            var result = SearchResult(url: url, title: item["full_name"].text, content: [item["language"].text, item["description"].text].filter { !$0.isEmpty }.joined(separator: " / "),
                                      template: "packages.html")
            result.thumbnail = item["owner"]["avatar_url"].text
            result.publishedDate = parseDate(item["updated_at"].string ?? item["created_at"].string)
            result.extra = [
                "package_name": item["name"], "maintainer": item["owner"]["login"], "tags": item["topics"], "popularity": item["stargazers_count"],
                "license_name": item["license"]["name"], "license_url": item["license"]["spdx_id"].string.map { .string("https://spdx.org/licenses/\($0).html") } ?? .null,
                "homepage": item["homepage"], "source_code_url": item["clone_url"],
            ]
            return result
        })
    }
}

enum StackExchange {
    static func search(_ site: String) -> @Sendable (EngineRequest) async throws -> EngineOutput {
        { request in
            let args = formEncode(["q": request.query, "page": String(request.pageno), "pagesize": "10", "site": site, "sort": "activity", "order": "desc"])
            return parse(try await request.http.get("https://api.stackexchange.com/2.3/search/advanced?" + args).json(), site: site)
        }
    }

    static func parse(_ json: JSON, site: String) -> EngineOutput {
        EngineOutput(results: json["items"].array.compactMap { item in
            guard let id = item["question_id"].string else { return nil }
            var content = "[\(item["tags"].array.map(\.text).joined(separator: ", "))] \(item["owner"]["display_name"].text)"
            if item["is_answered"].isTrue { content += " // is answered" }
            content += " // score: \(item["score"].text)"
            return SearchResult(url: "https://\(site).com/q/\(id)", title: htmlToText(item["title"].text), content: htmlToText(content))
        })
    }
}

enum DockerHub {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        parse(try await request.http.get("https://hub.docker.com/api/search/v3/catalog/search?" + formEncode(["query": request.query, "from": String((request.pageno - 1) * 10), "size": "10"])).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["results"].array.map { item in
            let official = ["store", "official"].contains(item["source"].text)
            let plans = item["rate_plans"].array
            var popularity = ["\(item["star_count"].int ?? 0) stars"]
            for plan in plans { if let pulls = plan["repositories"][0]["pull_count"].string, pulls != "0" { popularity.insert("\(pulls) pulls", at: 0) } }
            var result = SearchResult(url: "https://hub.docker.com\(official ? "/_/" : "/r/")\(item["slug"].text)", title: item["name"].text, content: item["short_description"].text, template: "packages.html")
            result.thumbnail = item["logo_url"]["large"].string ?? item["logo_url"]["small"].text
            result.publishedDate = parseDate(item["updated_at"].string ?? item["created_at"].string)
            result.extra = [
                "package_name": item["name"], "maintainer": item["publisher"]["name"], "popularity": .string(popularity.joined(separator: ", ")),
                "tags": .strings(plans.flatMap { $0["architectures"].array }.compactMap { $0["name"].string }),
            ]
            return result
        })
    }
}

enum ArchWiki {
    /// The result page that SearXNG reads is behind a bot check, the API is open.
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let host = ["de": "wiki.archlinux.de", "ja": "wiki.archlinux.jp"][request.language]
        var output = try await mediawiki("https://\(host ?? "wiki.archlinux.org")/", api: "api.php", pageSize: 20)(request)
        for i in output.results.indices { output.results[i].url.replace("/wiki/", with: request.language == "ja" ? "/index.php/" : "/title/") }
        return output
    }
}

enum Hoogle {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        parse(try await request.http.get("https://hoogle.haskell.org/?" + formEncode(["hoogle": request.query])).html())
    }

    static func parse(_ doc: HTMLDocument) -> EngineOutput {
        EngineOutput(results: doc.nodes("//div[@class='result']").compactMap { item in
            guard let url = item.first(".//div[@class='ans']//a/@href")?.raw else { return nil }
            return SearchResult(url: url, title: item.text(".//div[@class='ans']//a"), content: item.text(".//div[@class='from']"))
        })
    }
}

enum ArXiv {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let args = formEncode(["search_query": "all:" + request.query, "start": String((request.pageno - 1) * 10), "max_results": "10"])
        return try parse(await request.http.get("https://export.arxiv.org/api/query?" + args, headers: ["User-Agent": HTTPClient.honest]).data)
    }

    static func parse(_ data: Data) throws(EngineError) -> EngineOutput {
        guard let doc = HTMLDocument(xml: data) else { throw .parsing }
        // local-name() saves registering the Atom namespaces
        func tag(_ name: String) -> String { "./*[local-name()='\(name)']" }
        return EngineOutput(results: doc.nodes("//*[local-name()='entry']").compactMap { entry in
            guard let url = entry.first(tag("id"))?.text else { return nil }
            return paperResult(url: url, title: entry.text(tag("title")), content: entry.text(tag("summary")), authors: entry.nodes(tag("author") + "/*[local-name()='name']").map(\.text),
                               journal: entry.text(tag("journal_ref")), doi: entry.text(tag("doi")), tags: entry.nodes(tag("category") + "/@term").map(\.text),
                               comments: entry.text(tag("comment")), pdf: entry.first("./*[local-name()='link'][@title='pdf']/@href")?.raw ?? "", date: parseDate(entry.text(tag("published"))))
        })
    }
}

enum PubMed {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let api = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils"
        let ids = try await request.http.get("\(api)/esearch.fcgi?" + formEncode(["db": "pubmed", "term": request.query, "retmax": "10", "retmode": "json"])).json()["esearchresult"]["idlist"].array.map(\.text)
        guard !ids.isEmpty else { return EngineOutput() }
        return try parse(await request.http.get("\(api)/efetch.fcgi?" + formEncode(["db": "pubmed", "retmode": "xml", "id": ids.joined(separator: ",")])).data)
    }

    static func parse(_ data: Data) throws(EngineError) -> EngineOutput {
        guard let doc = HTMLDocument(xml: data) else { throw .parsing }
        return EngineOutput(results: doc.nodes("//PubmedArticle").compactMap { article in
            guard let id = article.first("./MedlineCitation/PMID")?.text, let info = article.first("./MedlineCitation/Article") else { return nil }
            let accepted = article.first("./PubmedData/History//PubMedPubDate[@PubStatus='accepted']")
            let date = accepted.flatMap { Calendar(identifier: .gregorian).date(from: DateComponents(timeZone: .gmt, year: Int($0.text("./Year")), month: Int($0.text("./Month")), day: Int($0.text("./Day")))) }
            return paperResult(url: "https://www.ncbi.nlm.nih.gov/pubmed/" + id, title: info.text("./ArticleTitle"), content: info.nodes("./Abstract/AbstractText").map(\.text).joined(separator: " "),
                               authors: info.nodes("./AuthorList/Author").map { "\($0.text("./ForeName")) \($0.text("./LastName"))".collapsed }.filter { !$0.isEmpty },
                               journal: info.text("./Journal/Title"), doi: info.first("./ELocationID[@EIdType='doi']")?.text ?? "", issn: info.text("./Journal/ISSN"), date: date)
        })
    }
}

enum EuropePMC {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let key = { (page: Int) in "europepmc \(request.query)|\(page)" }
        var cursor: String?
        if request.pageno > 1 {
            cursor = await EngineCache.shared.get(key(request.pageno))
            if cursor == nil { return EngineOutput() }
        }
        let args = formEncode(["query": request.query, "format": "json", "resultType": "core", "pageSize": "20", "cursorMark": cursor])
        let json = try await request.http.get("https://www.ebi.ac.uk/europepmc/webservices/rest/search?" + args).json()
        if let next = json["nextCursorMark"].string { await EngineCache.shared.set(key(request.pageno + 1), next) }
        return parse(json)
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["resultList"]["result"].array.compactMap { item in
            guard let source = item["source"].string, let id = item["id"].string else { return nil }
            let url = "https://europepmc.org/article/\(source)/\(id)", journal = item["journalInfo"]["journal"]
            let pdf = item["fullTextUrlList"]["fullTextUrl"].array.first { $0["documentStyle"].text == "pdf" && $0["availabilityCode"].text == "OA" }
            return paperResult(url: url, title: htmlToText(item["title"].text), content: htmlToText(item["abstractText"].text),
                               authors: item["authorString"].text.split(separator: ",").map { $0.trimmingCharacters(in: [" ", "."]) }.filter { !$0.isEmpty },
                               journal: journal["title"].text, doi: item["doi"].text, issn: journal["issn"].text, type: item["pubTypeList"]["pubType"].array.map(\.text).joined(separator: ", "),
                               pdf: pdf?["url"].text ?? "", html: url, date: parseDate(item["firstPublicationDate"].string))
        })
    }
}

enum SemanticScholar {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let base = "https://www.semanticscholar.org"
        var version = await EngineCache.shared.get("semantic scholar version")
        if version == nil {
            version = try await request.http.get(base).html().first("//meta[@name='s2-ui-version']/@content")?.raw
            if let version { await EngineCache.shared.set("semantic scholar version", version, seconds: 300) }
        }
        guard let version else { throw EngineError.parsing }
        return parse(try await request.http.get(base + "/api/1/search", headers: ["X-S2-UI-Version": version, "X-S2-Client": "webapp-browser"], json: [
            "queryString": .string(request.query), "page": .int(request.pageno), "pageSize": 10, "sort": "relevance", "getQuerySuggestions": false,
            "authors": [], "coAuthors": [], "venues": [], "performTitleMatch": true,
        ]).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["results"].array.compactMap { item in
            guard let title = item["title"]["text"].string else { return nil }
            let other = item["alternatePaperLinks"].array, stats = item["citationStats"]
            let url = item["primaryPaperLink"]["url"].string ?? item["links"][0].string ?? other.first?["url"].string ?? "https://www.semanticscholar.org/paper/\(item["id"].text)"
            let comments = stats.isNull ? "" : "\(stats["numCitations"].text) citations from the year \(stats["firstCitationVelocityYear"].text) to \(stats["lastCitationVelocityYear"].text)"
            return paperResult(url: url, title: htmlToText(title), content: htmlToText(item["paperAbstract"]["text"].text), authors: item["authors"].array.compactMap { $0[0]["name"].string },
                               journal: item["venue"]["text"].string ?? item["journal"]["name"].text, doi: item["doiInfo"]["doi"].text, tags: item["fieldsOfStudy"].array.map(\.text),
                               comments: comments, pdf: other.first { !["crawler", "doi"].contains($0["linkType"].text) }?["url"].text ?? "", date: parseDate(item["pubDate"].string))
        })
    }
}

enum PDBe {
    private static let unpublished = ["HPUB", "HOLD", "PROC", "WAIT", "AUTH", "AUCO", "REPL", "POLC", "REFI", "TRSF", "WDRN"]
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        parse(try await request.http.get("https://www.ebi.ac.uk/pdbe/search/pdb/select?", form: formEncode(["q": request.query, "wt": "json"])).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["response"]["docs"].array.compactMap { item in
            guard let id = item["pdb_id"].string, !unpublished.contains(item["status"].text) else { return nil }
            let entry = "https://www.ebi.ac.uk/pdbe/entry/pdb/"
            if item["status"].text == "OBS" {
                guard let new = item["superseded_by"].string ?? item["superseded_by"][0].string else { return nil }
                return SearchResult(url: entry + id, title: item["title"].text + " (OBSOLETE)", content: "This entry has been superseded by: \(entry)\(new) (\(new))")
            }
            let journal = item["journal"].string.map { "\($0) (\(item["journal_volume"].text)) \(item["journal_page"].text) (\(item["citation_year"].text))" } ?? "(\(item["release_year"].text))"
            var result = SearchResult(url: entry + id, title: item["title"].text, content: "\(item["citation_title"].text) - \(item["entry_author_list"][0].text) \(journal)")
            result.thumbnail = "https://www.ebi.ac.uk/pdbe/static/entry/\(id)_deposited_chain_front_image-200x200.png"
            return result
        })
    }
}
