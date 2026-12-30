import CryptoKit
import Foundation

/// Infoboxes from Wikidata (port of searx/engines/wikidata.py and searx/wikidata_properties.py).
enum Wikidata {
    private enum Attribute {
        case value(String), amount(String), label(String), date(String), geo(String)
        case url(String, template: String?), account(String, path: String), image(String, priority: Int), article(String)
    }

    private static let labels = Assets.json("wikidata_labels.json")
    private static let commons = "http://commons.wikimedia.org/wiki/Special:FilePath/"
    private static let dummies = Set(["Q4115189", "Q13406268", "Q15397819", "Q17339402"].map { "http://www.wikidata.org/entity/" + $0 })

    private static func attributes(_ language: String) -> [Attribute] {
        let dates: [Attribute] = ["P571", "P576", "P580", "P582", "P569", "P570", "P619", "P620"].map { .date($0) }
        let places: [Attribute] = ["P27", "P495", "P17", "P159", "P36", "P35", "P6", "P122", "P37"].map { .label($0) }
        let media: [Attribute] = ["P400", "P50", "P170", "P57", "P175", "P178", "P162", "P176", "P58", "P272", "P264", "P123", "P449", "P750", "P86"].map { .label($0) }
        let other: [Attribute] = ["P169", "P112", "P1454", "P137", "P1029", "P225"].map { .label($0) }
        let images: [Attribute] = ["P15", "P242", "P154", "P18", "P41", "P2716", "P2910"].enumerated().map { .image($1, priority: $0 + 1) }
        var all = dates + places
        all += [.value("P1082"), .amount("P2046"), .amount("P281"), .label("P38"), .amount("P2048")]
        all += media
        all += [.date("P577"), .label("P136"), .label("P364"), .value("P212"), .value("P957"), .label("P275"), .label("P277"), .value("P348"), .label("P840")]
        all += [.value("P1098"), .label("P282"), .label("P1018"), .value("P218")]
        all += other
        all += [.value("P274"), .label("P1346"), .value("P1120"), .value("P498"), .url("P856", template: nil), .article(language)]
        if !language.hasPrefix("en") { all.append(.article("en")) }
        all += [
            .url("P1324", template: nil), .url("P1581", template: nil), .url("P434", template: "https://musicbrainz.org/artist/$1"),
            .url("P435", template: "https://musicbrainz.org/work/$1"), .url("P436", template: "https://musicbrainz.org/release-group/$1"),
            .url("P966", template: "https://musicbrainz.org/label/$1"), .url("P345", template: "imdb"),
            .url("P2397", template: "https://www.youtube.com/channel/$1"), .url("P1651", template: "https://www.youtube.com/watch?v=$1"),
            .url("P2002", template: "https://twitter.com/$1"), .url("P2013", template: "https://facebook.com/$1"), .url("P2003", template: "https://www.instagram.com/$1"),
            .account("P4033", path: "/@"), .account("P11947", path: "/c/"), .account("P12622", path: "/c/"), .geo("P625"),
        ]
        return all + images
    }

    static func sparql(_ query: String, language: String) -> String {
        var select: [String] = [], filter: [String] = [], label: [String] = [], group: [String] = []
        for attribute in attributes(language) {
            switch attribute {
            case .value(let p), .url(let p, _), .account(let p, _), .image(let p, _):
                select.append("(group_concat(distinct ?\(p);separator=', ') as ?\(p)s)")
                filter.append("OPTIONAL { ?item wdt:\(p) ?\(p) . }")
            case .label(let p):
                select.append("(group_concat(distinct ?\(p)Label;separator=', ') as ?\(p)Labels)")
                filter.append("OPTIONAL { ?item wdt:\(p) ?\(p) . }")
                label.append("?\(p) rdfs:label ?\(p)Label .")
            case .amount(let p):
                select.append("?\(p) ?\(p)Unit"); group.append("?\(p) ?\(p)Unit")
                filter.append("OPTIONAL { ?item p:\(p) ?\(p)Node . ?\(p)Node rdf:type wikibase:BestRank ; ps:\(p) ?\(p) . OPTIONAL { ?\(p)Node psv:\(p)/wikibase:quantityUnit ?\(p)Unit. } }")
            case .date(let p):
                let names = "?\(p) ?\(p)timePrecision ?\(p)timeZone ?\(p)timeCalendar"
                select.append(names); group.append(names)
                filter.append("OPTIONAL { ?item p:\(p)/psv:\(p) [ wikibase:timeValue ?\(p) ; wikibase:timePrecision ?\(p)timePrecision ; wikibase:timeTimezone ?\(p)timeZone ; wikibase:timeCalendarModel ?\(p)timeCalendar ] . } hint:Prior hint:rangeSafe true;")
            case .geo(let p):
                select.append("?\(p)Lat ?\(p)Long"); group.append("?\(p)Lat ?\(p)Long")
                filter.append("OPTIONAL { ?item p:\(p)/psv:\(p) [ wikibase:geoLatitude ?\(p)Lat ; wikibase:geoLongitude ?\(p)Long ] }")
            case .article(let l):
                select.append("?article\(l) ?articleName\(l)"); group.append("?article\(l) ?articleName\(l)")
                filter.append("OPTIONAL { ?article\(l) schema:about ?item ; schema:inLanguage \"\(l)\" ; schema:isPartOf <https://\(l).wikipedia.org/> ; schema:name ?articleName\(l) . }")
            }
        }
        return """
        SELECT ?item ?itemLabel ?itemDescription ?lat ?long \(select.joined(separator: " "))
        WHERE {
          SERVICE wikibase:mwapi {
            bd:serviceParam wikibase:endpoint "www.wikidata.org"; wikibase:api "EntitySearch"; wikibase:limit 1; mwapi:search "\(escape(query))"; mwapi:language "\(language)".
            ?item wikibase:apiOutputItem mwapi:item.
          }
          hint:Prior hint:runFirst "true".
          \(filter.joined(separator: "\n  "))
          SERVICE wikibase:label {
            bd:serviceParam wikibase:language "\(language),en".
            ?item rdfs:label ?itemLabel .
            ?item schema:description ?itemDescription .
            \(label.joined(separator: "\n    "))
          }
        }
        GROUP BY ?item ?itemLabel ?itemDescription ?lat ?long \(group.joined(separator: " "))
        """
    }

    /// The query goes into a SPARQL string literal, so quotes and control characters must not end it.
    static func escape(_ text: String) -> String {
        text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"").replacing("'", with: "\\'")
            .replacing("\n", with: " ").replacing("\r", with: " ").replacing("\t", with: " ")
    }

    static let search: @Sendable (EngineRequest) async throws -> EngineOutput = { request in
        // language tags with "-" can not be part of a SPARQL variable name
        let tag = Wikipedia.site(request.locale).language
        let language = tag.contains("-") ? "en" : tag
        let json = try await request.http.get("https://query.wikidata.org/sparql", headers: ["Accept": "application/sparql-results+json", "User-Agent": HTTPClient.honest],
                                              form: formEncode(["query": sparql(request.query, language: language)])).json()
        return parse(json, language: language)
    }

    static func parse(_ json: JSON, language: String) -> EngineOutput {
        var seen = dummies, output = EngineOutput()
        for binding in json["results"]["bindings"].array {
            let entity = binding["item"]["value"].text
            if seen.insert(entity).inserted { output.infoboxes.append(infobox(binding, entity: entity, language: language)) }
        }
        return output
    }

    private static func infobox(_ binding: JSON, entity: String, language: String) -> Infobox {
        func value(_ name: String) -> String? { binding[name]["value"].string }
        func label(_ id: String) -> String { labels[id].string ?? id }
        var box = Infobox(title: value("itemLabel") ?? entity, id: entity.replacing("http:", with: "https:"), content: value("itemDescription") ?? "")
        var imagePriority = 0, idLanguage: String?

        for attribute in attributes(language) {
            switch attribute {
            case .value(let p): if let v = value(p + "s") { box.attributes.append(.init(label: label(p), value: v, entity: p)) }
            case .label(let p): if let v = value(p + "Labels") { box.attributes.append(.init(label: label(p), value: v, entity: p)) }
            case .amount(let p):
                guard let v = value(p) else { continue }
                let unit = value(p + "Unit")?.replacing("http://www.wikidata.org/entity/", with: "")
                box.attributes.append(.init(label: label(p), value: unit.map { v + " " + label($0) } ?? v, entity: p))
            case .date(let p):
                guard let v = value(p) else { continue }
                box.attributes.append(.init(label: label(p), value: date(v, precision: value(p + "timePrecision") ?? "1"), entity: p))
            case .url(let p, let template):
                guard var v = value(p + "s")?.split(separator: ",").first.map(String.init) else { continue }
                if template == "imdb" {
                    let kinds = ["tt": "title", "nm": "name", "ch": "character", "co": "company", "ev": "event"]
                    guard let kind = kinds[String(v.prefix(2))] else { continue }
                    v = "https://www.imdb.com/\(kind)/\(v)"
                } else if let template {
                    v = template.replacing("$1", with: v)
                }
                box.urls.append(.init(title: label(p), url: v, entity: p))
            case .account(let p, let path):
                guard let v = value(p + "s")?.split(separator: ",").first?.trimmingCharacters(in: ["@", " "]), let at = v.lastIndex(of: "@") else { continue }
                box.urls.append(.init(title: label(p), url: "https://\(v[v.index(after: at)...])\(path)\(v[..<at])", entity: p))
            case .article(let l):
                guard let v = value("article" + l) else { continue }
                box.urls.append(.init(title: "Wikipedia (\(l))", url: v))
                // the same id as the box of the wikipedia engine, so that both get merged
                if idLanguage == nil || l != "en" { idLanguage = l; box.id = v }
            case .image(let p, let priority):
                guard priority > imagePriority, let v = value(p + "s")?.split(separator: ",").first else { continue }
                box.imgSrc = thumbnail(String(v)); imagePriority = priority
            case .geo(let p):
                guard let lat = value(p + "Lat"), let lon = value(p + "Long") else { continue }
                // anyone can enter an area of 0 or less, which has no logarithm
                let area = value("P2046").flatMap(Double.init).flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
                let zoom = area.map { Int(max(0, min(19, (19 - 0.688297 * log(226.878 * $0)).rounded()))) } ?? 19
                box.urls.append(.init(title: "OpenStreetMap", url: "https://www.openstreetmap.org/?lat=\(lat)&lon=\(lon)&zoom=\(zoom)&layers=M", entity: p))
            }
        }
        box.urls.append(.init(title: "Wikidata", url: entity.replacing("http:", with: "https:")))
        return box
    }

    private static func date(_ value: String, precision: String) -> String {
        guard let date = parseDate(value), !value.hasPrefix("-") else { return value }
        return switch precision {
        case "9": String(Int(value.prefix { $0 != "-" }) ?? 0)
        case "10": formatDate(date, "MMMM y", zone: .gmt)
        case "11": formatDate(date, "EEEE, MMMM d, y", zone: .gmt)
        case "12", "13", "14": formatDate(date, "MMM d, y, HH:mm:ss 'UTC'", zone: .gmt)
        default: String(value.prefix { $0 != "-" })
        }
    }

    /// Commons redirects Special:FilePath to a path that contains the MD5 of the file name.
    static func thumbnail(_ image: String) -> String {
        guard let range = image.range(of: "/wiki/Special:FilePath/") else { return image }
        let name = String(image[range.upperBound...].prefix { $0 != "?" }).percentDecoded.replacing(" ", with: "_")
        let digest = hex(Insecure.MD5.hash(data: Data(name.utf8)))
        let suffix = name.lowercased().hasSuffix(".svg") ? ".png" : ""
        return "https://upload.wikimedia.org/wikipedia/commons/thumb/\(digest.prefix(1))/\(digest.prefix(2))/\(name.percentEncoded)/500px-\(name.percentEncoded)\(suffix)"
    }
}
