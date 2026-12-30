import Foundation

/// Engines outside of the category tabs, to be used with a !bang.
let otherEngines: [Engine] = [
    Engine(name: "500px", shortcut: "500", categories: ["stock images"], website: "https://500px.com", paging: true, timeout: 5, search: FiveHundredPx.search),
    Engine(name: "1x", shortcut: "1x", categories: ["stock images"], website: "https://1x.com/", search: OneX.search),
    Engine(name: "stocksnap", shortcut: "sto", categories: ["stock images"], website: "https://stocksnap.io", paging: true, search: StockSnap.search),
    Engine(name: "shopify stock", shortcut: "shs", categories: ["stock images"], website: "https://www.shopify.com/stock-photos", paging: true, search: ShopifyStock.search),
    Engine(name: "chefkoch", shortcut: "chef", categories: [], website: "https://www.chefkoch.de", paging: true, search: Chefkoch.search),
    Engine(name: "wiktionary", shortcut: "wt", categories: ["dictionaries", "wikimedia"], website: "https://www.wiktionary.org/", paging: true,
           search: mediawiki("https://{language}.wiktionary.org/")),
    Engine(name: "wordnik", shortcut: "wnik", categories: ["dictionaries", "define"], website: "https://www.wordnik.com", timeout: 5, search: Wordnik.search),
    Engine(name: "wttr.in", shortcut: "wttr", categories: ["weather"], website: "https://wttr.in", timeout: 9, search: Weather.search),
]

enum FiveHundredPx {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let cursor = Data("pos-\((request.pageno - 1) * 30 - 1)".utf8).base64EncodedString()
        return parse(try await request.http.get("https://api-neo.500px.com/graphql", json: [
            "operationName": "searchResource",
            "variables": ["after": .string(cursor), "first": 30, "keyword": .string(request.query), "resourceTypes": ["PHOTO"], "sort": "RELEVANCE", "type": "TEXT"],
            "query": """
            query searchResource($keyword: String!, $type: SearchType = TEXT, $first: Int!, $after: String, $resourceTypes: [SearchResourceType!], $sort: SearchSortOption = RELEVANCE) {
              searchResource(keyword: $keyword, type: $type, first: $first, after: $after, resourceTypes: $resourceTypes, sort: $sort) {
                edges { node { ... on Photo { id title description urls { size_600 size_1024 size_2048 size_4k } uploader { displayName } width height } } }
              }
            }
            """,
        ]).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["data"]["searchResource"]["edges"].array.compactMap { edge in
            let node = edge["node"], sizes = ["size_600", "size_1024", "size_2048", "size_4k"].compactMap { node["urls"][$0].string }
            guard let small = sizes.first, let large = sizes.last else { return nil }
            return imageResult(url: "https://500px.com/photo/\(node["id"].text)", title: node["title"].text, image: large, thumbnail: small, content: node["description"].text,
                               resolution: "\(node["width"].text)x\(node["height"].text)", author: node["uploader"]["displayName"].text)
        })
    }
}

enum OneX {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        try parse(await request.http.get("https://1x.com/backend/search.php?" + formEncode(["q": request.query])).data)
    }

    /// XML with escaped HTML inside.
    static func parse(_ data: Data) throws(EngineError) -> EngineOutput {
        guard let html = HTMLDocument(xml: data)?.first("//data")?.raw, let doc = HTMLDocument(html: html) else { throw .parsing }
        return EngineOutput(results: doc.nodes("//a[.//img]").compactMap { link in
            guard let href = link.first("./@href")?.raw, let src = link.first(".//img/@src")?.raw else { return nil }
            let path = src.replacing("https://1x.com", with: "")
            let image = path.hasPrefix("http") ? path : "https://gallery.1x.com/" + path.drop { $0 == "/" }
            return imageResult(url: href.hasPrefix("http") ? href : "https://1x.com/" + href.drop { $0 == "/" }, title: link.text, image: image, thumbnail: image)
        })
    }
}

enum StockSnap {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        parse(try await request.http.get("https://stocksnap.io/api/search-photos/\(request.query.percentEncoded)/relevance/desc/\(request.pageno)").json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["results"].array.compactMap { item in
            guard let id = item["img_id"].string else { return nil }
            return imageResult(url: "https://stocksnap.io/photo/\(item["keywords"][0].text)-\(id)", title: item["tags"].text, image: "https://cdn.stocksnap.io/img-thumbs/960w/\(id).jpg",
                               thumbnail: "https://cdn.stocksnap.io/img-thumbs/280h/\(id).jpg", resolution: "\(item["img_width"].text)x\(item["img_height"].text)", format: "JPEG")
        })
    }
}

enum ShopifyStock {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        parse(try await request.http.get("https://www.shopify.com/stock-photos/photos/search?" + formEncode(["q": request.query, "page": String(request.pageno)])).html())
    }

    static func parse(_ doc: HTMLDocument) -> EngineOutput {
        EngineOutput(results: doc.nodes("//div[contains(@class, 'js-masonry-grid')]/div").compactMap { item in
            guard let path = item.first(".//a[contains(@class, 'photo-tile')]/@href")?.raw else { return nil }
            let url = "https://www.shopify.com" + path
            return imageResult(url: url, title: item.text(".//p[contains(@class, 'photo-tile__title')]"), image: url.prefix { $0 != "?" } + "/download?quality=premium",
                               thumbnail: item.first(".//img[contains(@class, 'photo-card__image')]/@src")?.raw ?? "")
        })
    }
}

/// German recipes.
enum Chefkoch {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        parse(try await request.http.get("https://api.chefkoch.de/v2/search-gateway/recipes?" + formEncode(["query": request.query, "limit": "20", "offset": String((request.pageno - 1) * 20)])).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["results"].array.compactMap { item in
            let recipe = item["recipe"]
            guard let url = recipe["siteUrl"].string, !recipe["isPremium"].isTrue, !recipe["isPlus"].isTrue else { return nil }
            let facts = ["Schwierigkeitsstufe (1-3): \(recipe["difficulty"].text)", "Zubereitungszeit: \(recipe["preparationTime"].text)min", "Anzahl der Zutaten: \(recipe["ingredientCount"].text)"]
            var result = SearchResult(url: url, title: recipe["title"].text, content: ([recipe["subtitle"].text].filter { !$0.isEmpty } + facts).joined(separator: " | "))
            result.thumbnail = recipe["previewImageUrlTemplate"].text.replacing("<format>", with: "crop-240x300")
            result.publishedDate = parseDate(recipe["submissionDate"].string)
            return result
        })
    }
}

enum Wordnik {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let url = "https://www.wordnik.com/words/" + request.query.percentEncoded
        return parse(try await request.http.get(url, allow: [404]).html(), url: url)
    }

    static func parse(_ doc: HTMLDocument, url: String) -> EngineOutput {
        EngineOutput(answers: doc.nodes("//*[@id='define']//h3[@class='source']").compactMap { source in
            let definitions = source.nodes("./following-sibling::ul[1]/li").map { item in
                let kind = item.text(".//abbr"), text = item.text
                return kind.isEmpty || !text.hasPrefix(kind) ? text : text.dropFirst(kind.count).trimmingCharacters(in: .whitespaces)
            }
            guard let first = definitions.first else { return nil }
            return MyMemory.translations([["text": .string(first), "definitions": .strings(definitions)]], url: url)
        })
    }
}

enum Weather {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let response = try await request.http.get("https://wttr.in/\(request.query.percentEncoded)?format=j1&lang=\(request.languageOrEnglish)", allow: [404, 500])
        return response.status < 400 ? try parse(response.json(), place: request.query) : EngineOutput()
    }

    static func parse(_ json: JSON, place: String) throws(EngineError) -> EngineOutput {
        // some versions of the service wrap the answer in "data"
        let json = json["data"].isNull ? json : json["data"]
        let current = json["current_condition"][0]
        guard !current.isNull else { throw .parsing }
        let area = json["nearest_area"][0]
        let name = [area["areaName"][0]["value"].string ?? place, area["country"][0]["value"].text].filter { !$0.isEmpty }.joined(separator: ", ")
        var forecasts: [JSON] = []
        for day in json["weather"].array {
            let hours = day["hourly"].array
            for (i, hour) in hours.enumerated() {
                let time = String(format: "%02d:00", i * 24 / hours.count)
                let date = parseDate(day["date"].string).map { formatDate($0, "EEE, MMM d", zone: .gmt) } ?? ""
                forecasts.append(item(hour, title: "\(date) \(time)"))
            }
        }
        let now = item(current, title: name)
        return answer(service: "wttr.in", url: "https://wttr.in/" + place.percentEncoded, now: now, forecasts: forecasts)
    }

    private static func item(_ data: JSON, title: String) -> JSON {
        item(title: title, condition: data["weatherDesc"][0]["value"].text.trimmingCharacters(in: .whitespaces), temperature: data["temp_C"].double ?? data["tempC"].double,
             feelsLike: data["FeelsLikeC"].double, direction: data["winddirDegree"].double, metersPerSecond: data["windspeedKmph"].double.map { $0 / 3.6 },
             pressure: data["pressure"].double, humidity: data["humidity"].double)
    }

    /// One row of the weather answer, for all weather engines.
    static func item(title: String, condition: String, temperature: Double?, feelsLike: Double?, direction: Double?, metersPerSecond: Double?, pressure: Double?, humidity: Double?) -> JSON {
        let points = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        let round = { (value: Double?, unit: String) in value.flatMap { Int(exactly: $0.rounded()) }.map { "\($0)\(unit)" } ?? "" }
        return [
            "title": .string(title), "condition": .string(condition), "temperature": .string(round(temperature, " °C")), "feels_like": .string(round(feelsLike, " °C")),
            "wind": .string(joined(direction.flatMap { (0...360).contains($0) ? points[Int(($0 / 22.5).rounded()) % 16] : nil }, round(metersPerSecond, " m/s"), by: ": ")),
            "pressure": .string(round(pressure, " hPa")), "humidity": .string(round(humidity, "%")),
        ]
    }

    static func answer(service: String, url: String, now: JSON, forecasts: [JSON]) -> EngineOutput {
        EngineOutput(answers: [Answer(answer: "\(now["title"].text): \(now["temperature"].text), \(now["condition"].text)", url: url, template: "answer/weather.html",
                                      extra: ["service": .string(service), "current": now, "forecasts": .array(forecasts)])])
    }
}
