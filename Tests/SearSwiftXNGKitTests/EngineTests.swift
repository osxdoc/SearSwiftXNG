import Foundation
import Synchronization
import Testing
@testable import SearSwiftXNGKit

/// One short, hand-written answer per format, shaped like the real ones.
struct EngineTests {
    private func html(_ text: String) -> HTMLDocument { HTMLDocument(html: text)! }

    @Test func htmlParserKnowsHTML5AndUTF8() {
        let doc = html("<main><article class='x'><p>näh 日本</p></article></main>")
        #expect(doc.first("//main/article[@class='x']/p")?.text == "näh 日本")
        #expect(htmlToText("a <b>b</b><br>c &amp; d<script>x</script>") == "a b c & d")
        #expect(markdownToText("# Hi\n**bold** [link](http://x)") == "Hi bold link")
    }

    @Test func duckduckgo() throws {
        let (output, vqd) = try DuckDuckGo.parse(html("""
        <div id="links"><div class="result web-result"><h2><a class="result__a" href="https://a.org/">A &amp; B</a></h2><a class="result__snippet">The <b>text</b></a></div>
        <div class="result result--ad"><h2><a href="https://ad.org/">Ad</a></h2></div></div><form><input name="vqd" value="4-1"></form>
        """))
        #expect(output.results.map(\.url) == ["https://a.org/"] && output.results[0].title == "A & B" && output.results[0].content == "The text" && vqd == "4-1")
        #expect(throws: EngineError.self) { try DuckDuckGo.parse(html("<form id='challenge-form'></form>")) }
    }

    @Test func startpage() throws {
        let page = #"<script>React.createElement(UIStartpage.AppSerpWeb, {"render":{"presenter":{"regions":{"mainline":[{"display_type":"ads-google-top","results":[{"clickUrl":"x"}]},{"display_type":"web-google","results":[{"clickUrl":"https://a.org/","title":"<b>A</b>","description":"2 Sep 2014 ... text"}]}]}}}})</script>"#
        let result = try Startpage.parse(page, kind: "web").results
        #expect(result.count == 1 && result[0].title == "A" && result[0].content == "text" && result[0].publishedDate == parseDate("2014-09-02"))
        let news = #"React.createElement(UIStartpage.AppSerpNews, {"render":{"presenter":{"regions":{"mainline":[{"display_type":"news-opera","results":[{"clickUrl":"https://n.org/","title":"N","date":1798000000000,"thumbnailUrl":"/t.png"},{"clickUrl":"https://m.org/","title":"M","date":"2026-12-26 11:00:00"}]}]}}}})"#
        let articles = try Startpage.parse(news, kind: "news").results, article = articles.first
        #expect(articles.last?.publishedDate == parseDate("2026-12-26T11:00:00Z"))
        #expect(article?.publishedDate == Date(timeIntervalSince1970: 1_798_000_000) && article?.thumbnail == "https://www.startpage.com/t.png")
        #expect(throws: EngineError.self) { try Startpage.parse("<html></html>", kind: "web") }
    }

    @Test func bing() {
        #expect(Bing.unwrap("https://www.bing.com/ck/a?!&&p=1&u=a1aHR0cHM6Ly9kZS53aWtpcGVkaWEub3JnL3dpa2kvU1dJRlQ&ntb=1") == "https://de.wikipedia.org/wiki/SWIFT")
        let web = Bing.parseWeb(html("<ol id='b_results'><li class='b_algo'><h2><a href='https://a.org/'>A</a></h2><p><span class='algoSlug_icon'>x</span>text</p></li></ol>"))
        #expect(web.results.first?.content == "text")
        let images = Bing.parseImages(html(#"<ul class="dgControl_list"><li><a class="iusc" m="{&quot;purl&quot;:&quot;https://p.org/&quot;,&quot;murl&quot;:&quot;https://p.org/i.jpg&quot;,&quot;turl&quot;:&quot;https://t.org/&quot;}"></a><div class="imgpt"><div><span>800 x 600 · jpeg</span></div></div><div class="infnmpt"><a>Title</a></div></li></ul>"#))
        #expect(images.results.first?.imgSrc == "https://p.org/i.jpg" && images.results.first?.extra["resolution"] == "800 x 600")
        let videos = Bing.parseVideos(html(#"<div id="mc_vtvc_video_1"><div class="vrhdata" vrhm='{"murl":"https://www.youtube.com/watch?v=abc","vt":"V","du":"01:06"}'></div></div>"#))
        #expect(videos.results.first?.iframeSrc == "https://www.youtube-nocookie.com/embed/abc")
        let news = Bing.parseNews(html("<div class='news-card newsitem'><a class='title' href='https://n.org/' data-author='Paper'>N</a><div class='snippet'>s</div><div class='source'><span aria-label='2 hours ago'></span></div></div>"))
        #expect(news.results.first?.metadata == "2 hours ago | Paper")
    }

    @Test func wikipediaAndWikidataShareTheInfobox() throws {
        let page = "https://en.wikipedia.org/wiki/Berlin"
        let wikipedia = try Wikipedia.parse(["type": "standard", "title": "Berlin", "extract": "Capital", "content_urls": ["desktop": ["page": .string(page)]]])
        let wikidata = Wikidata.parse(["results": ["bindings": [[
            "item": ["value": "http://www.wikidata.org/entity/Q64"], "itemLabel": ["value": "Berlin"], "articleen": ["value": .string(page)], "P2046": ["value": "891.3"],
            "P2046Unit": ["value": "http://www.wikidata.org/entity/Q712226"], "P571": ["value": "1237-01-01T00:00:00Z"], "P571timePrecision": ["value": "9"],
            "P625Lat": ["value": "52.5"], "P625Long": ["value": "13.4"], "P2002s": ["value": "berlin"], "P4033s": ["value": "berlin@social.example"],
        ]]]], language: "en")
        let box = wikidata.infoboxes[0]
        #expect(wikipedia.infoboxes[0].id == page && box.id == page)
        #expect(box.attributes.map(\.value) == ["1237", "891.3 km²"])
        #expect(box.urls.map(\.url).contains("https://twitter.com/berlin") && box.urls.map(\.url).contains("https://social.example/@berlin"))
        #expect(Wikidata.thumbnail("http://commons.wikimedia.org/wiki/Special:FilePath/Swift%20logo.svg") == "https://upload.wikimedia.org/wikipedia/commons/thumb/9/9d/Swift_logo.svg/500px-Swift_logo.svg.png")
        #expect(Wikidata.escape("a\"b\\c'd\ne") == "a\\\"b\\\\c\\'d e")
    }

    @Test func mediawikiSkipsRedirects() {
        let results = parseMediawiki(["query": ["search": [["title": "A B/C", "snippet": "<span>x</span> y", "timestamp": "2020-05-01T10:00:00Z"], ["title": "R", "snippet": "#REDIRECT [[X]]"]]]], base: "https://w.org/").results
        #expect(results.map(\.url) == ["https://w.org/wiki/A_B/C"] && results[0].content == "x y")
    }

    @Test func jsonPathsPreferDirectMatches() {
        let data: JSON = ["result": ["children": ["title": ["$": "wrong"]], "title": ["$": "right"]]]
        #expect(jsonQuery(data, "result/title/$").first == "right")
        let output = parseJSONResults(["docs": [["u": "/a", "t": "A", "c": "x"], ["t": "no url"]]], results: "docs", link: "u", title: "t", content: "c", prefix: "https://m.org")
        #expect(output.results.map(\.url) == ["https://m.org/a"])
    }

    @Test func youtube() {
        let item: JSON = ["itemSectionRenderer": ["contents": [["videoRenderer": ["videoId": "abc", "title": ["runs": [["text": "T"]]], "lengthText": ["simpleText": "1:02"], "ownerText": ["runs": [["text": "O"]]]]]]]]
        let next: JSON = ["continuationItemRenderer": ["continuationEndpoint": ["continuationCommand": ["token": "tok"]]]]
        for json: JSON in [["contents": ["twoColumnSearchResultsRenderer": ["primaryContents": ["sectionListRenderer": ["contents": [item, next]]]]]],
                           ["onResponseReceivedCommands": [["appendContinuationItemsAction": ["continuationItems": [item, next]]]]]] {
            let output = YouTube.parse(json)
            #expect(output.results.first?.title == "T" && output.results.first?.length == "1:02" && output.engineData == ["next_page_token": "tok"])
        }
    }

    @Test func youtubeFindsEarlierPagesAgain() async throws {
        let answer = { @Sendable (page: Int) in
            #"{"onResponseReceivedCommands":[{"appendContinuationItemsAction":{"continuationItems":[{"continuationItemRenderer":{"continuationEndpoint":{"continuationCommand":{"token":"t\#(page + 1)"}}}}]}}]}"#
        }
        let search = { (page: Int, data: [String: String]) async throws -> (EngineOutput, String) in
            let sent = Mutex("")
            var request = EngineRequest(query: "paging test", pageno: page, engineData: data)
            request.http.stub = { r in
                sent.withLock { $0 = r.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? r.url!.path }
                return HTTPResult(data: Data((page == 1 ? "ytInitialData = " + answer(1) + ";</script>" : answer(page)).utf8), status: 200, url: r.url!, type: "")
            }
            return (try await YouTube.search(request), sent.withLock { $0 })
        }
        #expect(try await search(5, [:]).1 == "")
        // a wrong token does not matter on the first page
        #expect(try await search(1, ["next_page_token": "t9"]).1 == "/results")
        #expect(try await search(2, ["next_page_token": "t2"]).0.engineData == ["next_page_token": "t3"])
        #expect(try await search(2, [:]).1.contains("\"t2\""))
    }

    @Test func badMapDataDoesNotCrash() {
        let osm = OpenStreetMap.parse([["lat": "1", "lon": "1", "display_name": "x", "extratags": ["phone": ";", "website": "https://a.org;https://b.org"]]])
        #expect(osm.results.first?.extra["links"]?.array.map(\.["url"].text) == ["https://a.org"])
        for area in ["0", "-5", "nan", "1e-300", "1e300"] {
            let json: JSON = ["results": ["bindings": [["item": ["value": "http://www.wikidata.org/entity/Q1"], "P2046": ["value": .string(area)], "P625Lat": ["value": "1"], "P625Long": ["value": "1"]]]]]
            #expect(Wikidata.parse(json, language: "en").infoboxes.first?.urls.contains { $0.url.contains("&zoom=") } == true)
        }
        #expect(Weather.item(title: "", condition: "", temperature: .infinity, feelsLike: .nan, direction: -90, metersPerSecond: 1e300, pressure: nil, humidity: 50)["humidity"] == "50%")
    }

    @Test func maps() {
        let osm = OpenStreetMap.parse([["lat": "52.5", "lon": "13.4", "category": "amenity", "type": "cafe", "osm_type": "node", "osm_id": 1, "boundingbox": ["1", "2", "3", "4"],
                                        "address": ["amenity": "Café", "road": "Street", "town": "Town"], "extratags": ["website": "https://c.org", "wikipedia": "de:Café", "cuisine": "coffee", "ref": "1"]]]).results[0]
        #expect(osm.title == "Café" && osm.extra["address"]?["locality"] == "Town" && osm.extra["geojson"]?["type"] == "Point")
        #expect(osm.extra["links"]?.array.map(\.["url"].text) == ["https://c.org", "https://de.wikipedia.org/wiki/Caf%C3%A9"] && osm.extra["data"]?.array.count == 1)
        let photon = Photon.parse(["features": [["geometry": ["coordinates": [13, 52]], "properties": ["osm_type": "R", "osm_id": 2, "name": "B", "extent": [1, 2, 3, 4]]]]]).results[0]
        #expect(photon.url == "https://openstreetmap.org/relation/2" && photon.extra["boundingbox"] == .array([4, 2, 1, 3].map(JSON.double)))
    }

    @Test func xmlFeeds() throws {
        let arxiv = try ArXiv.parse(Data("""
        <feed xmlns="http://www.w3.org/2005/Atom"><title>feed</title><entry><id>http://arxiv.org/abs/1</id><title>T</title><summary>S</summary><author><name>A</name></author><author><name>B</name></author>
        <link title="pdf" href="https://arxiv.org/pdf/1"/><category term="cs.AI"/><published>2023-06-26T10:00:00Z</published></entry></feed>
        """.utf8)).results[0]
        #expect(arxiv.title == "T" && arxiv.extra["authors"] == ["A", "B"] && arxiv.extra["pdf_url"] == "https://arxiv.org/pdf/1" && arxiv.publishedDate != nil)
        let pubmed = try PubMed.parse(Data("""
        <S><PubmedArticle><MedlineCitation><PMID>7</PMID><Article><Journal><ISSN>1-2</ISSN><Title>J</Title></Journal><ArticleTitle>T <i>x</i></ArticleTitle><Abstract><AbstractText>S</AbstractText></Abstract>
        <AuthorList><Author><LastName>L</LastName><ForeName>F</ForeName></Author></AuthorList></Article></MedlineCitation><PubmedData><History><PubMedPubDate PubStatus="accepted"><Year>2024</Year><Month>2</Month><Day>3</Day></PubMedPubDate></History></PubmedData></PubmedArticle></S>
        """.utf8)).results[0]
        #expect(pubmed.title == "T x" && pubmed.extra["authors"] == ["F L"] && pubmed.publishedDate == parseDate("2024-02-03"))
        let news = try GoogleNews.parse(Data("<rss><channel><title>c</title><item><title>Head - Paper</title><link>https://n.org/</link><pubDate>Sat, 26 Dec 2026 07:21:00 GMT</pubDate><source url='x'>Paper</source></item></channel></rss>".utf8)).results[0]
        #expect(news.title == "Head" && news.metadata == "Paper" && news.publishedDate != nil)
        let bt4g = try BT4G.parse(Data("<rss><channel><item><title>T</title><link>magnet:?xt=1</link><guid>https://b.org/1</guid><description><![CDATA[T<br>5GB<br>x]]></description></item></channel></rss>".utf8)).results[0]
        #expect(bt4g.extra["filesize"] == "5GB" && bt4g.extra["magnetlink"] == "magnet:?xt=1")
    }

    @Test func htmlEngines() throws {
        #expect(Hoogle.parse(html("<div class='result'><div class='ans'><a href='https://h.org/'>map</a></div><div class='from'>base</div></div>")).results.first?.content == "base")
        #expect(ShopifyStock.parse(html("<div class='js-masonry-grid'><div><a class='photo-tile' href='/p?x=1'><img class='photo-card__image' src='https://t/'></a><p class='photo-tile__title'>T</p></div></div>")).results.first?.imgSrc == "https://www.shopify.com/p/download?quality=premium")
        #expect(try OneX.parse(Data("<r><data>&lt;a href='photo/1'&gt;&lt;img src='/images/1.jpg'&gt;&lt;/a&gt;</data></r>".utf8)).results.first?.imgSrc == "https://gallery.1x.com/images/1.jpg")
        let wordnik = Wordnik.parse(html("<div id='define'><h3 class='source'>from X</h3><ul><li><abbr>noun</abbr> A house.</li><li>Second</li></ul></div>"), url: "u").answers[0]
        #expect(wordnik.answer == "A house." && wordnik.extra["translations"]?[0]["definitions"].array.count == 2)
    }

    @Test func jsonEngines() throws {
        #expect(PirateBay.parse([["id": "0", "name": "No results returned"]]).results.isEmpty)
        #expect(PirateBay.parse([["id": "1", "name": "a", "seeders": "1", "size": "1024"], ["id": "2", "name": "b", "seeders": "9"]]).results.map(\.title) == ["b", "a"])
        #expect(Tootfinder.parse("<br>Warning\n[{\"url\":\"https://t.org/1\",\"content\":\"<p>Hello</p>\"}]").results.first?.title == "Hello")
        #expect(StackExchange.parse(["items": [["question_id": 5, "title": "A &amp; B", "tags": ["x"], "is_answered": true, "score": 3]]], site: "askubuntu").results.first?.url == "https://askubuntu.com/q/5")
        #expect(Currency.parseResponse("ddg_spice_currency(\n{\"to\":[{\"mid\":0.5}]}\n);", .init(amount: 10, from: "USD", to: "EUR")).answers.first?.answer.hasPrefix("10.0 USD = 5.0 EUR") == true)
        let weather = try Weather.parse(["current_condition": [["temp_C": "4", "winddirDegree": "350", "windspeedKmph": "36", "weatherDesc": [["value": "Fog"]]]], "weather": [["date": "2026-12-28", "hourly": [["tempC": "1"], ["tempC": "2"]]]]], place: "Berlin")
        #expect(weather.answers[0].answer == "Berlin: 4 °C, Fog" && weather.answers[0].extra["current"]?["wind"] == "N: 10 m/s" && weather.answers[0].extra["forecasts"]?[1]["title"] == "Mon, Dec 28 12:00")
        #expect(throws: EngineError.self) { try Weather.parse([:], place: "x") }
    }

    @Test func choosesEngineLanguages() {
        #expect(DuckDuckGo.traits.region("all") == "wt-wt" && DuckDuckGo.traits.region("de-DE") == "de-de")
        #expect(Startpage.traits.language("de-CH") == "deutsch")
        #expect(Wikipedia.site("de-CH").host == "de.wikipedia.org" && Wikipedia.site("all").host == "en.wikipedia.org")
        #expect(Bing.traits.region("en") == "en-us")
    }
}
