import Foundation

/// Pictures, icons, videos, music and films. All off by default.
let moreMediaEngines: [Engine] = [
    // MARK: Images
    optional("9gag", "9g", ["social media"], "https://9gag.com/", paging: true) { request in
        let data = try await request.http.get("https://9gag.com/v1/search-posts?query=\(request.q)&c=\(request.offset(10))").json()["data"]
        return EngineOutput(results: data["posts"].array.compactMap { post in
            let big = post["images"]["image700"], url = post["url"].https, title = post["title"].text, date = post["creationTs"].timestamp
            let thumbnail = (big["height"].double ?? 0) > 400 ? post["images"]["imageFbThumbnail"]["url"].text : big["url"].text
            return switch post["type"].text {
            case "Photo": imageResult(url: url, title: title, image: big["url"].text, thumbnail: thumbnail, content: post["description"].text).with(date: date)
            case "Animated": videoResult(url: url, title: title, content: post["description"].text, iframe: post["images"]["image460sv"]["url"].text, thumbnail: thumbnail).with(date: date)
            default: nil
            }
        }, suggestions: data["tags"].array.compactMap { $0["key"].string })
    },
    optional("artic", "arc", ["images"], "https://www.artic.edu", paging: true, timeout: 4, fromJSON({
        "https://api.artic.edu/api/v1/artworks/search?q=\($0.q)&page=\($0.pageno)&fields=id,title,artist_display,medium_display,image_id,date_display,dimensions,artist_titles&limit=20"
    }, headers: ["User-Agent": HTTPClient.honest], list: ["data"]) { item in
        guard let image = item["image_id"].string else { return nil }
        let base = "https://www.artic.edu/iiif/2/\(image)/full/"
        return imageResult(url: "https://artic.edu/artworks/\(item["id"].text)", title: "\(item["title"].text) (\(item["date_display"].text)) // \(item["artist_display"].text)",
                           image: base + "843,/0/default.jpg", thumbnail: base + "200,/0/default.jpg", content: joined(item["medium_display"].string, item["dimensions"].string, by: " // "),
                           author: item["artist_titles"].texts.joined(separator: ", "))
    }),
    optional("baidu images", "bdi", ["images"], "https://image.baidu.com/", paging: true, network: "baidu") { request in
        let response = try await request.http.get("https://image.baidu.com/search/acjson?word=\(request.q)&rn=10&pn=\(request.offset(10))&tn=resultjson_com")
        // the JSON has the invalid escape \'
        guard let json = JSON(text: response.text.replacing("\\'", with: "'")) else { throw EngineError.parsing }
        if json["antiFlag"].int == 1 { throw EngineError.accessDenied }
        return EngineOutput(results: json["data"].array.compactMap { item in
            let links = item["replaceUrl"][0]
            guard let url = links["FromURL"].string else { return nil }
            return imageResult(url: url, title: htmlToText(item["fromPageTitle"].text), image: links["ObjURL"].text, thumbnail: item["thumbURL"].text,
                               resolution: "\(item["width"].text) x \(item["height"].text)", format: item["type"].text, source: item["fromURLHost"].text).with(date: item["bdImgnewsDate"].date)
        })
    },
    optional("devicons", "di", ["images", "icons"], "https://devicon.dev/", IconLists.search("https://cdn.jsdelivr.net/gh/devicons/devicon@latest/devicon.json") { json, words in
        json.array.filter { icon in ([icon["name"].text] + icon["altnames"].texts + icon["tags"].texts).contains { IconLists.matches($0, words) } }.flatMap { icon in
            icon["versions"]["svg"].texts.map { type in
                IconLists.result("https://cdn.jsdelivr.net/gh/devicons/devicon@latest/icons/\(icon["name"].text)/\(icon["name"].text)-\(type).svg", icon["name"].text, "Base color: \(icon["color"].text)")
            }
        }
    }),
    optional("findthatmeme", "ftm", ["images"], "https://findthatmeme.com", paging: true, fromJSON({ _ in "https://findthatmeme.com/api/v1/search" },
                                                                                                 body: { ["search": .string($0.query), "offset": .int($0.offset(50))] }) { item in
        guard let page = item["source_page_url"].string else { return nil }
        let base = "https://s3.thehackerblog.com/findthatmeme/", thumbnail = base + "thumb/" + item["thumbnail"].text
        return imageResult(url: page, title: item["source_site"].text, image: item["type"].text == "IMAGE" ? base + item["image_path"].text : thumbnail, thumbnail: thumbnail,
                           filesize: item["meme_file_size"].double.map(humanizeBytes) ?? "").with(date: parseDate(String(item["updated_at"].text.prefix(10))))
    }),
    optional("flaticon", "fli", ["images", "icons"], "https://www.flaticon.com/", paging: true) { request in
        let headers = ["Referer": "https://www.flaticon.com/search?word=" + request.q, "X-Requested-With": "XMLHttpRequest"]
        let json = try await request.http.get("https://www.flaticon.com/ajax/search/\(request.pageno)?word=\(request.q)", headers: headers).json()
        return EngineOutput(results: json["items"].array.map { item in
            imageResult(url: item["slug"].text, title: item["name"].text, image: item["png512"].text, thumbnail: item["png"].text,
                        content: item["tags"].array.compactMap { $0["tag"].string }.joined(separator: ", "), format: "PNG", author: item["team_name"].text)
        })
    },
    optional("flickr", "fl", ["images"], "https://www.flickr.com", paging: true, timeRange: true, Flickr.search),
    optional("frinkiac", "frk", ["images"], "https://frinkiac.com", fromJSON({ "https://frinkiac.com/api/search?q=\($0.q)" }) { item in
        let place = "\(item["Episode"].text)/\(item["Timestamp"].text)"
        return imageResult(url: "https://frinkiac.com/?" + formEncode(["p": "caption", "e": item["Episode"].text, "t": item["Timestamp"].text]), title: item["Episode"].text,
                           image: "https://frinkiac.com/img/\(place).jpg", thumbnail: "https://frinkiac.com/img/\(place)/medium.jpg")
    }),
    optional("iconify", "ico", ["images", "icons"], "https://iconify.design", paging: true) { request in
        let json = try await request.http.get("https://api.iconify.design/search?query=\(request.q)&start=\(request.offset(32))&limit=\(request.pageno * 32)").json()
        return EngineOutput(results: json["icons"].texts.compactMap { icon in
            let parts = icon.split(separator: ":", maxSplits: 1).map(String.init)
            return parts.count == 2 ? IconLists.result("https://api.iconify.design/\(parts[0])/\(parts[1]).svg", parts[1], parts[0]) : nil
        })
    },
    optional("imgur", "img", ["images"], "https://imgur.com/", paging: true, timeRange: true, fromHTML({
        "https://imgur.com/search/score/\($0.timeRange ?? "all")?q=\($0.q)&qs=thumbs&p=\($0.pageno - 1)"
    }, rows: "//div[contains(@class, 'cards')]/div[contains(@class, 'post')]") { row in
        guard let href = row.first("./a/@href")?.raw, let thumbnail = row.first("./a/img/@src")?.raw, thumbnail.count >= 25 else { return nil }
        let small = absolute(thumbnail, "https://imgur.com")
        return imageResult(url: "https://imgur.com" + href, title: row.first("./a/img/@alt")?.text ?? "", image: small.replacing("b.", with: "."), thumbnail: small)
    }),
    optional("ipernity", "ip", ["images"], "https://www.ipernity.com", paging: true) { request in
        let doc = try await request.http.get("https://www.ipernity.com/search/photo/@/page:\(request.pageno):10?q=\(request.q)").html()
        let images = doc.nodes("//a[starts-with(@href, '/doc')]//img/@src").map(\.raw)
        let items = doc.nodes("//script[@type='text/javascript']").compactMap { embeddedJSON(in: $0.raw, after: "] = ") }.filter { !$0["mediakey"].isNull }
        return EngineOutput(results: zip(items, images).map { item, thumbnail in
            imageResult(url: "https://www.ipernity.com/doc/\(item["user_id"].text)/\(item["doc_id"].text)", title: item["title"].text, image: thumbnail.replacing("240.jpg", with: "640.jpg"),
                        thumbnail: thumbnail, content: htmlToText(item["content"].text), resolution: item["width"].isNull ? "" : "\(item["width"].text)x\(item["height"].text)").with(date: item["posted_at"].timestamp)
        })
    },
    optional("lucide", "luc", ["images", "icons"], "https://lucide.dev/", IconLists.search("https://cdn.jsdelivr.net/npm/lucide-static/tags.json") { json, words in
        json.object.sorted { $0.key < $1.key }.filter { name, tags in IconLists.matches(name, words) || tags.texts.contains { IconLists.matches($0, words) } }.map { name, tags in
            IconLists.result("https://cdn.jsdelivr.net/npm/lucide-static/icons/\(name).svg", name, tags.texts.joined(separator: ", "))
        }
    }),
    optional("magnific", "mag", ["stock images"], "https://www.magnific.com", paging: true) { request in
        let args = formEncode(["term": request.query, "filters[ai-generated][excluded]": "1", "page": String(request.pageno), "locale": "en", "filters[license]": "free"])
        let response = try await request.http.get("https://www.magnific.com/api/regular/search?" + args, headers: ["Referer": "https://www.magnific.com/search"])
        // SearXNG solves the bot check that comes as a page, we do not
        if response.type.hasPrefix("text/html") { throw EngineError.captcha() }
        return try EngineOutput(results: response.json()["items"].array.map { item in
            let preview = item["preview"]
            return imageResult(url: item["url"].text, title: item["name"].text, image: preview["url"].text, thumbnail: preview["url"].text, resolution: "\(preview["width"].text)x\(preview["height"].text)")
        })
    },
    optional("material icons", "mi", ["images", "icons"], "https://fonts.google.com/icons", timeout: 6,
             IconLists.search("https://fonts.google.com/metadata/icons?key=material_symbols&incomplete=true", skip: 5) { json, words in
        let filled = words.contains { $0 == "fill" || $0 == "filled" }, words = words.filter { $0 != "fill" && $0 != "filled" }
        return json["icons"].array.filter { icon in words.contains { word in icon["name"].text.contains(word) || (icon["tags"].texts + icon["categories"].texts).contains(word) } }.map { icon in
            let name = icon["name"].text
            return IconLists.result("https://fonts.gstatic.com/s/i/short-term/release/materialsymbolsoutlined/\(name)/\(filled ? "fill1" : "default")/24px.svg",
                                    name.replacing("_", with: " ").capitalized, joined(icon["tags"].texts.joined(separator: ", "), icon["categories"].texts.joined(separator: ", "), by: " / "),
                                    page: "https://fonts.google.com/icons?icon.query=" + name)
        }
    }),
    optional("naver images", "nvri", ["images"], "https://search.naver.com", timeRange: true, network: "naver") { request in
        let page = try await request.http.get(Naver.url("image", request))
        guard let items = embeddedJSON(in: page.text.between("var imageSearchTabData =", "</script>").map(String.init) ?? "", after: "\n\tcontent: {"), !items.array.isEmpty else { throw EngineError.parsing }
        return EngineOutput(results: items.array.compactMap { item in
            guard let url = item["link"].string else { return nil }
            return imageResult(url: url, title: htmlToText(item["title"].text), image: item["originalUrl"].text, thumbnail: item["thumb"].text,
                               resolution: "\(item["orgWidth"].text) x \(item["orgHeight"].text)", source: item["source"].text)
        })
    },
    optional("openverse", "opv", ["images"], "https://openverse.org/", paging: true, fromJSON({
        "https://api.openverse.org/v1/images/?q=\($0.q)&page=\($0.pageno)&page_size=20&format=json"
    }, headers: ["User-Agent": HTTPClient.honest], list: ["results"]) { item in
        imageResult(url: item["foreign_landing_url"].text, title: item["title"].text, image: item["url"].text, thumbnail: item["thumbnail"].text,
                    resolution: "\(item["width"].text) x \(item["height"].text)", author: item["creator"].text).with(date: item["indexed_on"].date)
    }),
    optional("pixabay images", "pixi", ["stock images"], "https://pixabay.com", paging: true, timeRange: true, safesearch: true, network: "pixabay", Pixabay.search("images")),
    optional("quark images", "qki", ["images"], "https://quark.sm.cn/", paging: true, network: "quark", fromJSON({
        "https://vt.sm.cn/api/pic/list?query=\($0.q)&limit=10&start=\($0.offset(10))"
    }, list: ["data", "hit", "imgInfo", "item"]) { item in
        imageResult(url: item["imgUrl"].text, title: item["title"].text, image: item["bigPicUrl"].text, thumbnail: item["img"].text,
                    resolution: "\(item["width"].text) x \(item["height"].text)", source: item["site"].text).with(date: item["publish_time"].timestamp)
    }),
    optional("qwant images", "qwi", ["images", "web"], "https://www.qwant.com/", paging: true, safesearch: true, languages: true, network: "qwant", Qwant.search("images", size: 50) { item in
        imageResult(url: item["url"].text, title: item["title"].text, image: item["media"].text, thumbnail: item["thumbnail"].text,
                    resolution: "\(item["width"].text) x \(item["height"].text)", format: item["thumb_type"].text)
    }),
    optional("selfhst icons", "si", ["images", "icons"], "https://selfh.st/icons/", IconLists.search("https://cdn.jsdelivr.net/gh/selfhst/icons/index.json") { json, words in
        json.array.filter { IconLists.matches($0["Reference"].text, words) }.compactMap { icon in
            guard let format = ["SVG", "PNG", "WebP"].first(where: { icon[$0].text == "Yes" })?.lowercased() else { return nil }
            return IconLists.result("https://cdn.jsdelivr.net/gh/selfhst/icons/\(format)/\(icon["Reference"].text).\(format)", icon["Name"].text, "").with(date: icon["CreatedAt"].date)
        }
    }),
    optional("sogou images", "sogoui", ["images"], "https://pic.sogou.com/", paging: true, timeout: 8, network: "sogou") { request in
        let page = try await request.http.get("https://pic.sogou.com/pics?query=\(request.q)&start=\(request.offset(48))")
        guard let state = embeddedJSON(in: page.text, after: "window.__INITIAL_STATE__") else { throw EngineError.parsing }
        return EngineOutput(results: state["searchList"]["searchList"].array.compactMap { item in
            guard let url = item["url"].string else { return nil }
            return imageResult(url: url, title: item["title"].text, image: item["oriPicUrl"].string ?? item["thumbUrl"].text, thumbnail: item["thumbUrl"].text, content: item["content_major"].text,
                               resolution: "\(item["width"].text) x \(item["height"].text)", source: item["ch_site_name"].text)
        })
    },
    optional("uxwing", "ux", ["images", "icons"], "https://uxwing.com", fromHTML({ "https://uxwing.com/?s=\($0.q)" }, rows: "//article[starts-with(@id, 'post')]") { row in
        guard let page = row.first("./a/@href")?.raw, let image = row.first(".//img/@src")?.raw else { return nil }
        let tags = (row.first("./@class")?.raw ?? "").split(separator: " ").filter { $0.hasPrefix("category-") || $0.hasPrefix("tag-") }.map { $0.split(separator: "-").dropFirst().joined(separator: " ") }
        return imageResult(url: page, title: row.first(".//img/@alt")?.text ?? "", image: image, thumbnail: image, content: tags.joined(separator: ", "))
    }),
    optional("wallhaven", "wh", ["images"], "https://wallhaven.cc/", paging: true, safesearch: true, fromJSON({
        "https://wallhaven.cc/api/v1/search?q=\($0.q)&page=\($0.pageno)&purity=\($0.safesearch == 2 ? "100" : "110")"
    }, headers: ["User-Agent": HTTPClient.honest], list: ["data"]) { item in
        guard let url = item["url"].string else { return nil }
        return imageResult(url: url, title: "Wallpaper \(item["id"].text)", image: item["path"].text, thumbnail: item["thumbs"]["small"].text, content: "\(item["category"].text) / \(item["purity"].text)",
                           resolution: item["resolution"].text.replacing("x", with: " x "), filesize: item["file_size"].double.map(humanizeBytes) ?? "").with(date: item["created_at"].date)
    }),
    optional("yandex images", "ydi", ["images"], "https://yandex.com/images/", paging: true, network: "yandex", Yandex.images),

    // MARK: Videos
    optional("acfun", "acf", ["videos"], "https://www.acfun.cn/", paging: true) { request in
        let page = try await request.http.get("https://www.acfun.cn/search?keyword=\(request.q)&pCursor=\(request.pageno)").text
        let pagelets = page.components(separatedBy: "bigPipe.onPageletArrive(").dropFirst().compactMap { embeddedJSON(in: $0, after: "")?["html"].string }.filter { $0.contains("search-video") }
        return EngineOutput(results: pagelets.flatMap { HTMLDocument(html: $0)?.nodes("//div[contains(@class, 'search-video')]") ?? [] }.compactMap { item in
            guard let log = item.first("./@data-exposure-log").flatMap({ JSON(text: $0.raw) }), let id = log["content_id"].string, let title = log["title"].string else { return nil }
            return videoResult(url: "https://www.acfun.cn/v/ac\(id)", title: title, content: item.text(".//div[contains(@class, 'video__main__intro')]"), iframe: "https://www.acfun.cn/player/ac\(id)",
                               thumbnail: item.first(".//div[contains(@class, 'video__cover')]/a/img/@src")?.raw ?? "", length: item.text(".//span[contains(@class, 'video__duration')]"))
                .with(date: parseDate(item.text(".//span[contains(@class, 'info__create-time')]")))
        })
    },
    optional("bitchute", "bit", ["videos"], "https://bitchute.com", paging: true, fromJSON({ _ in "https://api.bitchute.com/api/beta/search/videos" }, body: {
        ["offset": .int($0.offset(20)), "limit": 20, "query": .string($0.query), "sensitivity_id": "normal", "sort": "new"]
    }, list: ["videos"]) { item in
        let id = item["video_id"].text
        return videoResult(url: "https://www.bitchute.com/video/" + id, title: item["video_name"].text, content: htmlToText(item["description"].text), iframe: "https://www.bitchute.com/embed/" + id,
                           thumbnail: item["thumbnail_url"].text, length: item["duration"].text).with(date: item["date_published"].date, author: item["channel"]["channel_name"].text, views: item["view_count"].text)
    }),
    optional("google play movies", "gpm", ["videos"], "https://play.google.com/", network: "google play") { request in
        let doc = try await request.http.get("https://play.google.com/store/search?q=\(request.q)&c=movies", cookies: ["CONSENT": "YES+"]).html()
        return EngineOutput(results: doc.nodes("//c-wiz/section/header/..").flatMap { section -> [SearchResult] in
            section.nodes(".//a").compactMap { item -> SearchResult? in
                guard let href = item.first("./@href")?.raw, case let title = item.text("./div[2]/div[@title]"), !title.isEmpty else { return nil }
                return videoResult(url: absolute(href, "https://play.google.com"), title: title, content: section.text("./header"), thumbnail: item.first("./div[1]//img/@src")?.raw ?? "")
                    .with(metadata: item.text("./div[2]/div[@class]"))
            }
        })
    },
    optional("ina", "in", ["videos"], "https://www.ina.fr/", paging: true, timeout: 6, fromHTML({
        "https://www.ina.fr/ajax/recherche?q=\($0.q)&espace=1&sort=pertinence&order=desc&offset=\($0.offset(12))&modified=size"
    }, rows: "//div[@id='searchHits']/div") { row in
        guard let href = row.first(".//a/@href")?.raw else { return nil }
        return videoResult(url: absolute(href, "https://www.ina.fr"), title: row.text(".//div[contains(@class, 'title-bloc-small')]"),
                           content: joined(row.text(".//div[contains(@class, 'dateAgenda')]"), row.text(".//div[contains(@class, 'sous-titre-fonction')]"), by: " "), thumbnail: row.first(".//img/@data-src")?.raw ?? "")
    }),
    optional("iqiyi", "iq", ["videos"], "https://www.iqiyi.com/", paging: true, timeRange: true) { request in
        let range = request.timeRange.flatMap { ["day": "1", "week": "2", "month": "3"][$0] }.map { "&sitePublishDate=" + $0 } ?? ""
        let json = try await request.http.get("https://mesh.if.iqiyi.com/portal/lw/search/homePageV3?key=\(request.q)&pageNum=\(request.pageno)&pageSize=25\(range)").json()
        return EngineOutput(results: json["data"]["templates"].array.flatMap { template -> [SearchResult] in
            let album = template["albumInfo"], videos = album["videos"].array
            return (videos.isEmpty ? [album] : videos).compactMap { video -> SearchResult? in
                guard let url = video["pageUrl"].string else { return nil }
                return videoResult(url: url.replacing("http://", with: "https://"), title: video["title"].text, content: album["brief"]["value"].text, thumbnail: absolute(album["img"].text, "https://iqiyi.com"),
                                   length: durationText(video["duration"].double.map { $0 / 1000 })).with(date: album["releaseTime"]["value"].date)
            }
        })
    },
    optional("media.ccc.de", "c3tv", ["videos"], "https://media.ccc.de", paging: true, fromJSON({ "https://api.media.ccc.de/public/events/search?q=\($0.q)&page=\($0.pageno)" }, list: ["events"]) { item in
        let videos = item["recordings"].array.filter { $0["mime_type"].text.hasPrefix("video") }
        return videoResult(url: item["frontend_link"].text, title: item["title"].text, content: markdownToText(item["description"].text),
                           iframe: (videos.last { $0["mime_type"].text == "video/mp4" } ?? videos.first)?["recording_url"].text ?? "", thumbnail: item["thumb_url"].text,
                           length: durationText(item["length"].double)).with(date: item["date"].date)
    }),
    optional("mediathekviewweb", "mvw", ["videos"], "https://mediathekviewweb.de/", paging: true, fromJSON({ _ in "https://mediathekviewweb.de/api/query" }, headers: ["Content-Type": "text/plain"], body: {
        ["queries": [["fields": ["title", "topic", "description"], "query": .string($0.query)]], "sortBy": "timestamp", "sortOrder": "desc", "future": true, "offset": .int($0.offset(10)), "size": 10]
    }, list: ["result", "results"]) { item in
        guard let video = item["url_video_hd"].string ?? item["url_video"].string ?? item["url_video_low"].string else { return nil }
        return videoResult(url: video, title: "\(item["channel"].text): \(item["title"].text)", content: item["description"].text, iframe: video, length: durationText(item["duration"].double))
            .with(date: item["timestamp"].timestamp)
    }),
    optional("naver videos", "nvrv", ["videos"], "https://search.naver.com", timeRange: true, network: "naver",
             fromHTML({ Naver.url("video", $0) }, rows: "//div[contains(@class, '_svp_item')]") { row in
        guard let link = row.first(".//div[contains(@class, 'fds-video-title-with-profile')]//a[@target='_blank']"), let url = link.first("./@href")?.raw else { return nil }
        return videoResult(url: url, title: link.text("./span[1]"), thumbnail: row.first(".//img/@src")?.raw ?? "", length: row.text(".//a[contains(@class, 'thumbnail')]//span[contains(@class, 'type-footnote')]"))
    }),
    optional("niconico", "nico", ["videos"], "https://www.nicovideo.jp/", paging: true, timeRange: true) { request in
        let days = request.timeRange.flatMap { ["day": 1, "week": 7, "month": 30, "year": 365][$0] }
        let since = days.map { "&start=" + formatDate(.now.addingTimeInterval(Double(-$0) * 86400), "yyyy-MM-dd") } ?? ""
        let doc = try await request.http.get("https://www.nicovideo.jp/search/\(request.q)?page=\(request.pageno)\(since)").html()
        guard let json = doc.first("//meta[@name='server-response']/@content").flatMap({ JSON(text: $0.raw) }) else { throw EngineError.parsing }
        return EngineOutput(results: json["data"]["response"]["$getSearchVideoV2"]["data"]["items"].array.map { item in
            let id = item["id"].text
            return videoResult(url: "https://www.nicovideo.jp/watch/" + id, title: item["title"].text, content: item["shortDescription"].text, iframe: "https://embed.nicovideo.jp/watch/" + id,
                               thumbnail: item["thumbnail"]["listingUrl"].text, length: durationText(item["duration"].double))
                .with(date: item["registeredAt"].date, author: item["owner"]["name"].text, views: item["count"]["view"].text)
        })
    },
    optional("odysee", "od", ["videos"], "https://odysee.com/", paging: true, timeRange: true, languages: true, fromJSON({ request in
        "https://lighthouse.odysee.tv/search?" + formEncode([
            "s": request.query, "size": "20", "from": String(request.offset(20)), "include": "channel,thumbnail_url,title,description,duration,release_time", "mediaType": "video",
            "language": request.locale == "all" ? nil : request.language, "time_filter": request.timeRange.flatMap { ["day": "today", "week": "thisweek", "month": "thismonth", "year": "thisyear"][$0] },
        ])
    }) { item in
        let id = "\(item["name"].text.percentEncoded):\(item["claimId"].text)"
        return videoResult(url: "https://odysee.com/" + id, title: item["title"].text, content: item["description"].text, iframe: "https://odysee.com/$/embed/" + id,
                           thumbnail: "https://thumbnails.odycdn.com/optimize/s:390:0/quality:85/plain/" + item["thumbnail_url"].text, length: durationText(item["duration"].double))
            .with(date: item["release_time"].date, author: item["channel"].text)
    }),
    optional("peertube", "ptb", ["videos"], "https://joinpeertube.org", paging: true, timeRange: true, safesearch: true, timeout: 6,
             SepiaSearch.search("https://peer.tube", languages: false)), // it knows too few videos to leave out other languages
    optional("pixabay videos", "pixv", ["videos"], "https://pixabay.com", paging: true, timeRange: true, safesearch: true, network: "pixabay", Pixabay.search("videos")),
    optional("qwant videos", "qwv", ["videos", "web"], "https://www.qwant.com/", paging: true, safesearch: true, languages: true, network: "qwant", Qwant.search("videos", size: 10) { item in
        videoResult(url: item["url"].text, title: item["title"].text, content: joined(item["desc"].string, item["source"].string.map { "Source: " + $0 }, item["channel"].string.map { "Channel: " + $0 }, by: " // "),
                    thumbnail: item["thumbnail"].text, length: durationText(item["duration"].double.map { $0 / 1000 })).with(date: Qwant.date(item))
    }),
    optional("sogou videos", "sogouv", ["videos"], "https://v.sogou.com/", paging: true, network: "sogou", fromJSON({
        "https://v.sogou.com/api/video/shortVideoV2?page=\($0.pageno)&pagesize=10&query=\($0.q)"
    }, list: ["data", "list"]) { item in
        guard let title = item["titleEsc"].string, let url = item["url"].string else { return nil }
        return videoResult(url: absolute(url, "https://v.sogou.com"), title: title, content: item["site"].text, thumbnail: item["picurl"].text, length: item["duration"].text).with(date: item["date"].date)
    }),

    // MARK: Music and podcasts
    optional("deezer", "dz", ["music"], "https://deezer.com", paging: true, fromJSON({ "https://api.deezer.com/search?q=\($0.q)&index=\($0.offset(25))" }, list: ["data"]) { item in
        guard item["type"].text == "track" else { return nil }
        return SearchResult(url: item["link"].https, title: item["title"].text, content: joined(item["artist"]["name"].string, item["album"]["title"].string, by: " - "))
            .with(thumbnail: item["album"]["cover_medium"].text, iframe: "https://www.deezer.com/plugins/player?type=tracks&id=" + item["id"].text)
    }),
    optional("fyyd", "fy", [], "https://fyyd.de", paging: true, timeout: 8, fromJSON({ "https://api.fyyd.de/0.2/search/podcast?term=\($0.q)&count=10&page=\($0.pageno - 1)" }, list: ["data"]) { item in
        guard let url = item["htmlURL"].string else { return nil }
        return SearchResult(url: url, title: item["title"].text, content: item["description"].text)
            .with(thumbnail: item["smallImageURL"].text, date: item["status_since"].date, metadata: "Rank: \(item["rank"].text) || \(item["episode_count"].text) episodes")
    }),
    optional("podchaser", "poc", [], "https://www.podchaser.com", paging: true, fromJSON({
        "https://api.podchaser.com/podcasts?filters%5Bterm%5D=\($0.q)&limit=25&offset=\($0.offset(25))&sort_direction=desc&sort_order=SORT_ORDER_RELEVANCE"
    }, headers: ["Accept": "application/prs.podchaser.v2+json"], list: ["entities"]) { item in
        guard let url = item["feed_url"].string else { return nil }
        return SearchResult(url: url, title: item["title"].text, content: htmlToText(item["description"].text))
            .with(thumbnail: item["image_url"].text, date: item["created_at"].date, metadata: joined("\(item["number_of_episodes"].text) episodes", item["categories"].array.map { $0["text"].text }.joined(separator: ", ")))
    }),

    // MARK: Films
    optional("imdb", "imdb", ["movies"], "https://imdb.com/", timeout: 6) { request in
        let query = request.query.lowercased().replacing(" ", with: "_")
        let json = try await request.http.get("https://v2.sg.media-imdb.com/suggestion/\(String(query.prefix(1)).percentEncoded)/\(query.percentEncoded).json").json()
        return EngineOutput(results: json["d"].array.compactMap { item in
            guard let id = item["id"].string, let kind = ["nm": "name", "tt": "title", "kw": "keyword", "co": "company", "ep": "episode"][String(id.prefix(2))] else { return nil }
            var result = SearchResult(url: "https://imdb.com/\(kind)/\(id)", title: item["l"].text + (item["q"].string.map { " (\($0))" } ?? ""),
                                      content: (item["rank"].string.map { "(\($0)) " } ?? "") + joined(item["y"].string, item["s"].string, by: " - "))
            if let image = item["i"]["imageUrl"].string, let dot = image.lastIndex(of: ".") {
                result.thumbnail = image[..<dot] + (image[..<dot].hasSuffix("_V1_") ? "" : "_V1_") + "QL75_UX280_CR0,0,280,414_" + image[dot...]
            }
            return result
        })
    },
    optional("moviepilot", "mp", ["movies"], "https://www.moviepilot.de", paging: true, fromJSON({ "https://www.moviepilot.de/api/search?q=\($0.q)&page=\($0.pageno)&type=suggest" }) { item in
        SearchResult(url: item["url"].text, title: item["title"].text, content: joined(item["class"].string, item["info"].string, item["more"].string, by: ", ")).with(thumbnail: item["image"].text)
    }),
    optional("rottentomatoes", "rt", ["movies"], "https://www.rottentomatoes.com/", fromHTML({ "https://www.rottentomatoes.com/search?search=\($0.q)" }, rows: "//search-page-media-row") { row in
        guard let url = row.first("./a[1]/@href")?.raw else { return nil }
        let attribute = { (name: String, label: String) in row.first("./@\(name)")?.text.nonEmpty.map { label + $0 } }
        return SearchResult(url: url, title: row.first("./a/img/@alt")?.text ?? "", content: joined(attribute("releaseyear", "From "), attribute("tomatometerscore", "Score: "), attribute("cast", "Starring "), by: ", "))
            .with(thumbnail: row.first("./a/img/@src")?.raw ?? "")
    }),
    optional("senscritique", "scr", ["movies"], "https://www.senscritique.com/", paging: true, timeout: 4, fromJSON({ _ in "https://apollo.senscritique.com/" }, body: { request in
        ["operationName": "SearchProductExplorer", "variables": ["offset": .int(request.offset(16)), "limit": 16, "query": .string(request.query), "sortBy": "RELEVANCE"], "query": """
        query SearchProductExplorer($query: String, $offset: Int, $limit: Int, $sortBy: SearchProductExplorerSort) {
          searchProductExplorer(query: $query, filters: [], sortBy: $sortBy, offset: $offset, limit: $limit) {
            items { category duration originalTitle rating title url yearOfProduction medias { picture } countries { name } genresInfos { label } directors { name } stats { ratingCount } }
          }
        }
        """]
    }, list: ["data", "searchProductExplorer", "items"]) { item in
        guard let title = item["title"].string else { return nil }
        let names = { (key: String, field: String) in item[key].array.compactMap { $0[field].string }.joined(separator: ", ").nonEmpty }
        let minutes = item["duration"].int.map { $0 / 60 } ?? 0, votes = item["stats"]["ratingCount"].int ?? 0
        return SearchResult(url: "https://www.senscritique.com" + item["url"].text, title: title + (item["yearOfProduction"].string.map { " (\($0))" } ?? ""), content: joined(
            item["category"].string, item["originalTitle"].string.flatMap { $0 == title ? nil : "Original title: " + $0 }, names("directors", "name").map { "Director(s): " + $0 },
            names("countries", "name").map { "Country: " + $0 }, names("genresInfos", "label").map { "Genre(s): " + $0 }, minutes > 0 ? "Duration: \(minutes) min" : nil,
            votes > 0 ? "Rating: \(item["rating"].text)/10 (\(votes) votes)" : nil)).with(thumbnail: item["medias"]["picture"].text)
    }),
    optional("tmdb", "tm", ["movies"], "https://www.themoviedb.org", paging: true, xpathSearch({ "https://www.themoviedb.org/search?page=\($0.pageno)&query=\($0.q)" },
        rows: "//div[contains(@class, 'comp:media-card')]", link: ".//a[h2]/@href", title: ".//a/h2", content: ".//p", thumbnail: ".//img/@src")),
]

/// Icon sets come as one big list that is searched here. The lists are kept for a day.
enum IconLists {
    static func search(_ url: String, skip: Int = 0, _ find: @escaping @Sendable (JSON, [String]) -> [SearchResult]) -> EngineSearch {
        { request in
            var list = await EngineCache.shared.get(url).flatMap { JSON(text: $0) }
            if list == nil {
                let text = String(try await request.http.get(url).text.dropFirst(skip))
                list = JSON(text: text)
                // a broken answer must not stay for a day
                if let list, !list.array.isEmpty || !list.object.isEmpty { await EngineCache.shared.set(url, text, seconds: 86400) }
            }
            guard let json = list else { throw EngineError.parsing }
            return EngineOutput(results: Array(find(json, request.query.lowercased().split(separator: " ").map(String.init)).prefix(200)))
        }
    }

    static func matches(_ text: String, _ words: [String]) -> Bool { words.contains { text.lowercased().contains($0) } }

    static func result(_ image: String, _ title: String, _ content: String, page: String? = nil) -> SearchResult {
        imageResult(url: page ?? image, title: title, image: image, thumbnail: image, content: content, format: ParsedURL(image).path.split(separator: ".").last?.uppercased() ?? "")
    }
}

enum Flickr {
    private static let sizes = ["o", "k", "h", "b", "c", "z", "m", "n", "t", "q", "s"]

    static let search: EngineSearch = { request in
        let seconds = request.timeRange.flatMap { ["day": 86400, "week": 604_800, "month": 2_419_200, "year": 31_449_600][$0] }, now = Int(Date.now.timeIntervalSince1970)
        let range = seconds.map { "&min_upload_date=\(now - $0)&max_upload_date=\(now)" } ?? ""
        let page = try await request.http.get("https://www.flickr.com/search?text=\(request.q)&page=\(request.pageno)\(range)")
        guard let model = embeddedJSON(in: page.text, after: "modelExport:") else { throw EngineError.parsing }
        return parse(model)
    }

    /// `legend` has the paths to the photos in the model.
    static func parse(_ model: JSON) -> EngineOutput {
        EngineOutput(results: model["legend"].array.compactMap { path in
            guard path.array.count == 8 else { return nil }
            let photo = path.array.reduce(model["main"]) { node, step in
                if case .array = node { node[step.int ?? -1] } else { node[step.text] }
            }
            let data = photo["sizes"]["data"]
            guard let best = sizes.lazy.map({ data[$0]["data"] }).first(where: { !$0.isNull }), let image = best["url"].string else { return nil }
            let decode = { (key: String) in htmlToText(photo[key].text.percentDecoded) }
            let url = photo["ownerNsid"].string.map { "https://www.flickr.com/photos/\($0)/\(photo["id"].text)" } ?? absolute(image, "https://www.flickr.com")
            return imageResult(url: url, title: decode("title"), image: absolute(image, "https://www.flickr.com"),
                               thumbnail: absolute(data["n"]["data"]["url"].string ?? data["z"]["data"]["url"].string ?? image, "https://www.flickr.com"), content: decode("description"),
                               resolution: "\(best["width"].text) x \(best["height"].text)", source: photo["username"].string.map { _ in decode("username") + " @ Flickr" } ?? "", author: decode("realname"))
        })
    }
}

enum Pixabay {
    static func search(_ kind: String) -> EngineSearch {
        { request in
            let date = request.timeRange.map { "&date=1" + $0.prefix(1) } ?? ""
            let json = try await request.http.get("https://pixabay.com/\(kind)/search/\(request.q)/?pagi=\(request.pageno)\(date)",
                                                  headers: ["Accept": "application/json", "x-bootstrap-cache-miss": "1", "x-fetch-bootstrap": "1"],
                                                  cookies: ["g_rated": request.safesearch == 0 ? "off" : "1"]).json()
            return EngineOutput(results: json["page"]["results"].array.compactMap { item in
                let sources = item["sources"], url = "https://pixabay.com" + item["href"].text, title = item["name"].string ?? item["alt"].text
                if item["mediaType"].text == "video" {
                    return videoResult(url: url, title: title, content: item["description"].text, iframe: sources["embed"].text, thumbnail: sources["thumbnail"].text, length: durationText(item["duration"].double))
                        .with(date: item["uploadDate"].date)
                }
                guard let small = sources["1x"].string ?? sources["2x"].string else { return nil }
                return imageResult(url: url, title: title, image: sources["large"].string ?? sources["2x"].string ?? small, thumbnail: small, content: item["description"].text)
            })
        }
    }
}

enum Qwant {
    static func search(_ kind: String, size: Int, _ make: @escaping @Sendable (JSON) -> SearchResult?) -> EngineSearch {
        { request in
            let locale = request.locale.contains("-") ? request.locale.replacing("-", with: "_") : ["de": "de_DE", "fr": "fr_FR", "es": "es_ES", "it": "it_IT", "nl": "nl_NL", "pt": "pt_PT"][request.language] ?? "en_US"
            let args = formEncode(["t": kind, "q": request.query, "count": String(size), "locale": locale, "offset": String(request.offset(size)), "device": "desktop", "tgp": "1", "safesearch": String(request.safesearch)])
            let json = try await request.http.get("https://api.qwant.com/v3/search/\(kind)?\(args)", headers: ["Origin": "https://www.qwant.com", "Referer": "https://www.qwant.com/"], allow: [403]).json()
            guard json["status"].text == "success" else {
                if json["data"]["error_code"].int == 24 { throw EngineError.tooManyRequests() }
                throw json["url"].isNull ? EngineError.accessDenied : EngineError.captcha()
            }
            return EngineOutput(results: json["data"]["result"]["items"].array.compactMap(make))
        }
    }

    /// Seconds or milliseconds
    static func date(_ item: JSON) -> Date? { item["date"].double.map { Date(timeIntervalSince1970: $0 > 1e11 ? $0 / 1000 : $0) } }
}

enum Naver {
    static func url(_ kind: String, _ request: EngineRequest) -> String {
        let range = request.timeRange.map { "&nso=p%3A1" + $0.prefix(1) } ?? ""
        // the first page has 7 results, the others 20. Only the web search has more than one page.
        let page = request.pageno > 1 ? "&sm=tab_pge&ssc=tab.ur.all&page=\(request.pageno)&start=\(request.offset(20) - 12)" : ""
        return "https://search.naver.com/search.naver?query=\(request.q)&where=\(kind)\(range)\(page)"
    }
}

enum Yandex {
    static let images: EngineSearch = { request in
        let doc = try await request.http.get("https://yandex.com/images/search?text=\(request.q)" + (request.pageno > 1 ? "&p=\(request.pageno - 1)" : "")).html()
        if doc.first("//form[contains(@action, 'captcha')]") != nil { throw EngineError.captcha() }
        guard let state = doc.nodes("//*[@data-state]/@data-state").lazy.compactMap({ JSON(text: $0.raw) }).first(where: { !$0["initialState"]["serpList"].isNull }) else { throw EngineError.parsing }
        let list = state["initialState"]["serpList"]["items"], order = list["keys"].texts, entities = list["entities"].object
        return EngineOutput(results: (order.isEmpty ? entities.keys.sorted() : order).compactMap { entities[$0] }.compactMap { item in
            let viewer = item["viewerData"], snippet = viewer["snippet"]
            let size = { (image: JSON) in (image["w"].double ?? 0) * (image["h"].double ?? 0) }
            guard let page = snippet["url"].string, let best = (viewer["dups"].array + viewer["preview"].array).max(by: { size($0) < size($1) }) else { return nil }
            return imageResult(url: page, title: htmlToText(snippet["title"].text), image: best["url"].text, thumbnail: absolute(item["image"].text, "https://yandex.com"), content: htmlToText(snippet["text"].text),
                               resolution: "\(best["w"].text) x \(best["h"].text)", filesize: best["fileSizeInBytes"].double.map(humanizeBytes) ?? "")
        })
    }

    static let web: EngineSearch = { request in
        var args = formEncode(["text": request.query, "p": request.pageno > 1 ? String(request.pageno - 1) : nil,
                               "lang": ["ru", "en", "be", "fr", "de", "id", "kk", "tt", "tr", "uk"].contains(request.language) ? request.language : nil])
        if let days = request.timeRange.flatMap({ ["day": 1, "week": 7, "month": 30, "year": 365][$0] }) {
            let from = Date.now.addingTimeInterval(Double(-days) * 86400)
            args += "&within=777" + [("from", from), ("to", Date.now)].map { "&\($0)_day=\(formatDate($1, "d"))&\($0)_month=\(formatDate($1, "M"))&\($0)_year=\(formatDate($1, "y"))" }.joined()
        }
        let doc = try await request.http.get("https://yandex.com/search/site/?\(args)&tmpl_version=releases&web=1&frame=1&searchid=3131712").html()
        return EngineOutput(results: doc.nodes("//li[contains(@class, 'serp-item')]").compactMap { row in
            guard let url = row.first(".//a[@class='b-serp-item__title-link']/@href")?.raw else { return nil }
            return SearchResult(url: url, title: row.text(".//h3[@class='b-serp-item__title']/a[@class='b-serp-item__title-link']/span"),
                                content: row.text(".//div[@class='b-serp-item__content']//div[@class='b-serp-item__text']")).with(date: row.first(".//span[@data-mtime]/@data-mtime").flatMap { Double($0.raw) }.map(Date.init(timeIntervalSince1970:)))
        })
    }
}
