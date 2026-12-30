import Foundation

let newsAndMapEngines: [Engine] = [
    Engine(name: "bing news", shortcut: "bin", categories: ["news"], website: "https://www.bing.com/news", paging: true, timeRange: true, languages: true, network: "bing", search: Bing.news),
    Engine(name: "google news", shortcut: "gon", categories: ["news"], website: "https://news.google.com", languages: true, search: GoogleNews.search),
    Engine(name: "duckduckgo news", shortcut: "ddn", categories: ["news"], website: "https://duckduckgo.com/",
           paging: true, safesearch: true, languages: true, network: "duckduckgo", search: DuckDuckGo.news),
    Engine(name: "startpage news", shortcut: "spn", categories: ["news", "web"], website: "https://startpage.com",
           paging: true, maxPage: 18, timeRange: true, safesearch: true, languages: true, network: "startpage") { try await Startpage.search("news", $0) },
    Engine(name: "reuters", shortcut: "reu", categories: ["news"], website: "https://www.reuters.com", paging: true, timeRange: true, search: Reuters.search),
    Engine(name: "wikinews", shortcut: "wn", categories: ["news", "wikimedia"], website: "https://www.wikinews.org/", paging: true,
           search: mediawiki("https://{language}.wikinews.org/", sort: "create_timestamp_desc")),
    Engine(name: "openstreetmap", shortcut: "osm", categories: ["map"], website: "https://www.openstreetmap.org/", languages: true, search: OpenStreetMap.search),
    Engine(name: "photon", shortcut: "ph", categories: ["map"], website: "https://photon.komoot.io", search: Photon.search),
]

/// The public RSS feed, unlike SearXNG, which reads the result page of Google Search.
enum GoogleNews {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let language = request.languageOrEnglish
        let region = request.locale.split(separator: "-").dropFirst().first.map(String.init)
            ?? Locale.Language(identifier: language).maximalIdentifier.split(separator: "-").last.map(String.init) ?? "US"
        let args = formEncode(["q": request.query, "hl": "\(language)-\(region)", "gl": region, "ceid": "\(region):\(language)"])
        return try parse(await request.http.get("https://news.google.com/rss/search?" + args).data)
    }

    static func parse(_ data: Data) throws(EngineError) -> EngineOutput {
        guard let doc = HTMLDocument(xml: data) else { throw .parsing }
        return EngineOutput(results: doc.nodes("//channel/item").prefix(40).compactMap { item in
            guard let url = item.first("./link")?.text else { return nil }
            let source = item.text("./source"), title = item.text("./title")
            var result = SearchResult(url: url, title: title.hasSuffix(" - " + source) ? String(title.dropLast(source.count + 3)) : title)
            result.metadata = source
            result.publishedDate = parseDate(item.text("./pubDate"))
            return result
        })
    }
}

enum Reuters {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        var args: [String: JSON] = ["keyword": .string(request.query), "offset": .int((request.pageno - 1) * 20), "orderby": "relevance", "size": 20, "website": "reuters"]
        if let days = request.timeRange.flatMap({ ["day": 1, "week": 7, "month": 30, "year": 365][$0] }) {
            args["start_date"] = .string(formatDate(.now.addingTimeInterval(Double(-days) * 86400), "yyyy-MM-dd'T'HH:mm:ss"))
        }
        return parse(try await request.http.get("https://www.reuters.com/pf/api/v3/content/fetch/articles-by-search-v2?" + formEncode(["query": JSON.object(args).serialized])).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["result"]["articles"].array.compactMap { item in
            guard let path = item["canonical_url"].string else { return nil }
            var result = SearchResult(url: "https://www.reuters.com" + path, title: item["web"].string ?? item["title"].text, content: item["description"].text)
            result.thumbnail = item["thumbnail"]["resizer_url"].string.map { $0 + "&height=80" } ?? ""
            result.metadata = item["kicker"]["name"].text
            result.publishedDate = parseDate(item["display_time"].string)
            return result
        })
    }
}

private func mapResult(url: String, title: String, address: JSON, latitude: Double, longitude: Double, box: [Double], geojson: JSON,
                       links: [JSON] = [], data: [JSON] = []) -> SearchResult {
    var result = SearchResult(url: url, title: title, template: "map.html")
    result.extra = [
        "address": address, "latitude": .double(latitude), "longitude": .double(longitude), "boundingbox": .array(box.map(JSON.double)),
        "geojson": geojson, "links": .array(links), "data": .array(data),
    ]
    return result
}

private let namedPlaces = ["amenity", "shop", "tourism", "leisure"]

enum OpenStreetMap {
    private static let labels = Assets.json("osm_labels.json")
    private static let shownKeys = [
        "cuisine", "organic", "delivery", "delivery:covid19", "opening_hours", "opening_hours:covid19", "fee", "payment:*", "currency:*", "outdoor_seating",
        "bench", "wheelchair", "level", "building:levels", "bin", "public_transport", "internet_access:ssid",
    ]
    private static let linkKeys: [(key: String, prefix: String)] = [
        ("website", ""), ("contact:website", ""), ("email", "mailto:"), ("contact:email", "mailto:"), ("contact:phone", "tel:"), ("phone", "tel:"), ("fax", "fax:"),
        ("contact:fax", "fax:"), ("contact:mastodon", ""), ("facebook", ""), ("contact:facebook", ""), ("contact:foursquare", ""), ("contact:instagram", ""),
        ("contact:linkedin", ""), ("contact:pinterest", ""), ("contact:telegram", ""), ("contact:tripadvisor", ""), ("contact:twitter", ""), ("contact:yelp", ""),
        ("contact:youtube", ""), ("contact:webcam", ""), ("wikipedia", "wikipedia"), ("wikidata", "https://wikidata.org/wiki/"), ("brand:wikidata", "https://wikidata.org/wiki/"),
    ]

    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let args = formEncode(["q": request.query, "polygon_geojson": "1", "format": "jsonv2", "addressdetails": "1", "extratags": "1", "dedupe": "1"])
        let json = try await request.http.get("https://nominatim.openstreetmap.org/search?" + args, headers: ["User-Agent": HTTPClient.honest]).json()
        var output = parse(json)
        if let m = match(#"(?:from\s+)?(.*\S)\s+to\s+(.+)"#, request.query), let from = m[1], let to = m[2] {
            output.answers.append(Answer(answer: "Show route in map ..", url: "https://graphhopper.com/maps/?point=\(from.percentEncoded)&point=\(to.percentEncoded)"))
        }
        return output
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json.array.compactMap { item in
            guard let lat = item["lat"].double, let lon = item["lon"].double else { return nil }
            let raw = item["address"], category = item["category"].text
            let name = namedPlaces.contains(category) ? raw["address29"].string ?? raw[category].string : raw[item["type"].text].string
            guard let title = name ?? item["display_name"].string else { return nil }
            let address: JSON = name.map { [
                "name": .string($0), "house_number": raw["house_number"], "road": raw["road"], "postcode": raw["postcode"], "country": raw["country"],
                "locality": [raw["city"], raw["town"], raw["village"]].first { !$0.isNull } ?? .null,
            ] } ?? .null

            var links: [JSON] = [], data: [(rank: Int, item: JSON)] = []
            let tags = item["extratags"].object
            for (key, prefix) in linkKeys {
                guard let value = tags[key]?.string, let first = value.split(separator: ";").first else { continue }
                var url = prefix + first, label = value
                if prefix == "wikipedia" {
                    let parts = value.split(separator: ":", maxSplits: 1).map(String.init)
                    guard parts.count == 2 else { continue }
                    url = "https://\(parts[0]).wikipedia.org/wiki/\(parts[1].percentEncoded)"; label = "\(parts[1]) (\(parts[0]))"
                }
                links.append(["label": .string(labels[key].string ?? key), "url": .string(url), "url_label": .string(label)])
            }
            for (key, value) in tags {
                let wildcard = key.prefix { $0 != ":" } + ":*"
                guard let rank = shownKeys.firstIndex(of: key) ?? shownKeys.firstIndex(of: String(wildcard)), let label = labels[key].string else { continue }
                data.append((rank, ["label": .string(label), "key": .string(key), "value": value]))
            }
            data.sort { ($0.rank, $0.item["label"].text) < ($1.rank, $1.item["label"].text) }

            var geojson = item["geojson"]
            if geojson.isNull, item["osm_type"].text == "node" { geojson = ["type": "Point", "coordinates": [.double(lon), .double(lat)]] }
            return mapResult(url: "https://openstreetmap.org/\(item["osm_type"].text)/\(item["osm_id"].text)", title: title, address: address, latitude: lat, longitude: lon,
                             box: item["boundingbox"].array.compactMap(\.double), geojson: geojson, links: links, data: data.map(\.item))
        })
    }
}

enum Photon {
    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        let language = ["de", "en", "fr", "it"].contains(request.language) ? request.language : nil
        return parse(try await request.http.get("https://photon.komoot.io/api/?" + formEncode(["q": request.query, "limit": "10", "lang": language]),
                                                headers: ["User-Agent": HTTPClient.honest]).json())
    }

    static func parse(_ json: JSON) -> EngineOutput {
        EngineOutput(results: json["features"].array.compactMap { feature in
            let p = feature["properties"], at = feature["geometry"]["coordinates"]
            guard let type = ["N": "node", "W": "way", "R": "relation"][p["osm_type"].text], let title = p["name"].string,
                  let lon = at[0].double, let lat = at[1].double else { return nil }
            let e = p["extent"].array.compactMap(\.double)
            let address: JSON = namedPlaces.contains(p["osm_key"].text) ? [
                "name": p["name"], "house_number": p["housenumber"], "road": p["street"], "postcode": p["postcode"], "country": p["country"],
                "locality": [p["city"], p["town"], p["village"]].first { !$0.isNull } ?? .null,
            ] : .null
            return mapResult(url: "https://openstreetmap.org/\(type)/\(p["osm_id"].text)", title: title, address: address, latitude: lat, longitude: lon,
                             box: e.count == 4 ? [e[3], e[1], e[0], e[2]] : [lat, lat, lon, lon], geojson: feature["geometry"])
        })
    }
}
