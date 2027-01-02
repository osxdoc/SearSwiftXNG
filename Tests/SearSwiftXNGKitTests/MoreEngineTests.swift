import Foundation
import Synchronization
import Testing
@testable import SearSwiftXNGKit

/// The engines that are off by default, from the request to the results, without the internet.
@Suite(.serialized)
struct MoreEngineTests {
    struct Case: Sendable, CustomTestStringConvertible {
        var engine: String, url: String, title: String, answer: String
        var check: @Sendable (SearchResult) -> Bool = { _ in true }
        var testDescription: String { engine }

        init(_ engine: String, _ url: String, _ title: String, _ answer: String, check: @escaping @Sendable (SearchResult) -> Bool = { _ in true }) {
            (self.engine, self.url, self.title, self.answer, self.check) = (engine, url, title, answer, check)
        }
    }

    static func request(_ query: String = "a b", page: Int = 1, answer: String, type: String = "application/json", seen: (@Sendable (URLRequest) -> Void)? = nil) -> EngineRequest {
        var request = EngineRequest(query: query, pageno: page)
        request.http.stub = { sent in
            seen?(sent)
            return HTTPResult(data: Data(answer.utf8), status: 200, url: sent.url!, type: type)
        }
        return request
    }

    static let json: [Case] = [
        Case("keenable", "https://a.org/1", "Cat", #"{"results":[{"title":"Cat","url":"https://a.org/1","snippet":"- All **cats**","published_at":"2026-12-11T14:00:00Z"}]}"#) { $0.content == "All cats" && $0.publishedDate == parseDate("2026-12-11T14:00:00Z") && $0.publishedDate != nil },
        Case("purili", "https://a.org/1", "Cat", #"{"results":[{"title":"Cat","url":"https://a.org/1","description":"Meow"}]}"#) { $0.content == "Meow" },
        Case("readerfunded", "https://a.org/1", "Cat", #"{"results":[{"title":"Cat","url":"https://a.org/1","snippet":"Meow","published":"2026-08-10 07:52:10"}]}"#) { $0.publishedDate != nil && $0.metadata.contains("readerfunded.com") },
        Case("wallhaven", "https://wallhaven.cc/w/a1", "Wallpaper a1", #"{"data":[{"id":"a1","url":"https://wallhaven.cc/w/a1","path":"https://w.wallhaven.cc/a1.jpg","thumbs":{"small":"https://th.wallhaven.cc/a1.jpg"},"resolution":"20x10","file_size":2048,"category":"general","purity":"sfw","created_at":"2026-12-28 13:16:28"}]}"#) { $0.imgSrc == "https://w.wallhaven.cc/a1.jpg" && $0.extra["resolution"]?.text == "20 x 10" && $0.extra["img_format"]?.text == "JPG" && $0.publishedDate != nil },
        Case("ecosystems", "https://crates.io/crates/cat/", "cat (cargo)", #"[{"name":"cat","ecosystem":"cargo","registry_url":"https://crates.io/crates/cat/","homepage":null,"licenses":"MIT","downloads":61277065,"latest_release_number":"1.2","latest_release_published_at":"2026-10-15T11:42:09.204413Z"}]"#) { $0.extra["version"]?.text == "1.2" && $0.extra["license_name"]?.text == "MIT" && $0.publishedDate != nil },
        Case("metacpan", "https://metacpan.org/pod/Cat::Dog", "Cat::Dog", #"{"results":[{"hits":[{"documentation":"Cat::Dog","abstract":"Pets","author":"ME","date":"2014-05-05T10:32:37"}]}]}"#) { $0.content == "Pets" && $0.publishedDate != nil },
        Case("repology", "https://repology.org/project/cat/versions", "cat", #"{"a":[{"repo":"x","version":"9","status":"newest"}],"cat":[{"repo":"x","version":"1","status":"outdated","summary":"Pet","licenses":["MIT"]},{"repo":"y","version":"2","status":"newest","summary":"Pet"},{"repo":"z","version":"1","summary":"Other"}]}"#) { $0.content == "Pet" && $0.extra["version"]?.text == "2" && $0.extra["license_name"]?.text == "MIT" && $0.extra["tags"]?.texts == ["x", "y", "z"] },
        Case("peertube", "https://a.tube/videos/watch/1", "Cat", #"{"data":[{"url":"https://a.tube/videos/watch/1","name":"Cat","embedPath":"/videos/embed/1","thumbnailPath":"/1.jpg","duration":61,"channel":{"displayName":"C","name":"c","host":"a.tube"}}]}"#) { $0.iframeSrc == "https://peer.tube/videos/embed/1" && $0.thumbnail == "https://peer.tube/1.jpg" && $0.metadata == "C | c@a.tube" },
        Case("gitea.com", "https://gitea.com/a/cat", "a/cat", #"{"data":[{"html_url":"https://gitea.com/a/cat","full_name":"a/cat","name":"cat","language":"C++","description":"Meow","avatar_url":"","owner":{"username":"a","avatar_url":"https://gitea.com/avatars/1"},"stars_count":3}]}"#) { $0.content == "C++ / Meow" && $0.thumbnail == "https://gitea.com/avatars/1" && $0.extra["package_name"]?.text == "cat" },
        Case("crowdview", "https://a.org/1", "All cats", #"{"results":[{"title":"All <b>cats</b>","link":"https://a.org/1","snippet":"A &amp; B"}]}"#) { $0.content == "A & B" },
        Case("9gag", "https://9gag.com/gag/1", "Cat", #"{"data":{"posts":[{"type":"Photo","url":"http://9gag.com/gag/1","title":"Cat","creationTs":1700000000,"images":{"image700":{"url":"https://i.org/7.jpg","height":900},"imageFbThumbnail":{"url":"https://i.org/t.jpg"}}},{"type":"Article","url":"https://x.org"}],"tags":[{"key":"cats"}]}}"#) { $0.imgSrc == "https://i.org/7.jpg" && $0.extra["thumbnail_src"]?.text == "https://i.org/t.jpg" && $0.publishedDate == Date(timeIntervalSince1970: 1_700_000_000) },
        Case("baidu images", "http://p.org/", "Cat's", #"{"antiFlag":0,"data":[{"fromPageTitle":"<b>Cat</b>\'s","thumbURL":"https://i.org/t.jpg","width":8,"height":6,"replaceUrl":[{"FromURL":"http://p.org/","ObjURL":"http://i.org/b.jpg"}]},{}]}"#) { $0.imgSrc == "http://i.org/b.jpg" },
        Case("naver images", "https://p.org/", "Cat", "<script>var imageSearchTabData = {\n\tsa: {\n\t  items:  null\n\t},\n\tcontent: {\n\t  url: \"https:\\/\\/x\",\n\t  items: [{\"link\":\"https://p.org/\",\"title\":\"<b>Cat</b>\",\"originalUrl\":\"https://i.org/o.jpg\",\"thumb\":\"https://i.org/t.jpg\",\"orgWidth\":\"8\",\"orgHeight\":\"6\"}]\n\t}\n};</script>") { $0.imgSrc == "https://i.org/o.jpg" && $0.extra["thumbnail_src"]?.text == "https://i.org/t.jpg" },
        Case("sogou images", "https://p.org/", "Cat", #"<script>window.__INITIAL_STATE__={"searchList":{"searchList":[{"url":"https:\u002F\u002Fp.org\u002F","title":"Cat","oriPicUrl":"https://i.org/o.jpg","thumbUrl":"https://i.org/t.jpg"}]},"x":"}"};(function(){})</script>"#) { $0.imgSrc == "https://i.org/o.jpg" },
        Case("flickr", "https://www.flickr.com/photos/9@N0/77", "A & B", #"<script>modelExport: {"main":{"a":{"b":{"c":[{"d":{"e":{"f":{"g":{"id":"77","ownerNsid":"9@N0","title":"A%20%26%20B","username":"me","sizes":{"data":{"n":{"data":{"url":"//i.org/n.jpg"}},"b":{"data":{"url":"//i.org/b.jpg","width":9,"height":8}}}}}}}}}]}}},"legend":[["a","b","c",0,"d","e","f","g"],["a"]]},</script>"#) { $0.imgSrc == "https://i.org/b.jpg" && $0.extra["thumbnail_src"]?.text == "https://i.org/n.jpg" && $0.extra["source"]?.text == "me @ Flickr" },
        Case("pixabay videos", "https://pixabay.com/videos/1/", "Cat", #"{"page":{"results":[{"mediaType":"video","href":"/videos/1/","name":"Cat","duration":65,"sources":{"embed":"https://e.org/","thumbnail":"https://i.org/t.jpg"}}]}}"#) { $0.length == "0:01:05" && $0.iframeSrc == "https://e.org/" },
        Case("qwant news", "https://n.org/", "News", #"{"status":"success","data":{"result":{"items":[{"url":"https://n.org/","title":"News","desc":"text","date":1700000000}]}}}"#) { $0.publishedDate == Date(timeIntervalSince1970: 1_700_000_000) },
        Case("iqiyi", "https://www.iqiyi.com/v_1.html", "Part 1", #"{"data":{"templates":[{"albumInfo":{"brief":{"value":"text"},"videos":[{"pageUrl":"http://www.iqiyi.com/v_1.html","title":"Part 1","duration":60000},{"title":"no link"}]}}]}}"#) { $0.length == "0:01:00" },
        Case("mediathekviewweb", "https://v.org/hd.mp4", "ARD: Film", #"{"result":{"results":[{"channel":"ARD","title":"Film","url_video_hd":"","url_video":"https://v.org/hd.mp4","duration":3600,"timestamp":1700000000}]}}"#),
        Case("odysee", "https://odysee.com/caf%C3%A9:1f", "Café", #"[{"name":"café","claimId":"1f","title":"Café","duration":5,"thumbnail_url":"https://i.org/t.jpg"}]"#),
        Case("imdb", "https://imdb.com/title/tt0133093", "The Matrix (feature)", #"{"d":[{"id":"tt0133093","l":"The Matrix","q":"feature","y":1999,"s":"Keanu Reeves","i":{"imageUrl":"https://i.org/M._V1_.jpg"}},{"id":"/x"}]}"#) { $0.content == "1999 - Keanu Reeves" && $0.thumbnail == "https://i.org/M._V1_QL75_UX280_CR0,0,280,414_.jpg" },
        Case("senscritique", "https://www.senscritique.com/film/1", "Matrix (1999)", #"{"data":{"searchProductExplorer":{"items":[{"title":"Matrix","originalTitle":"The Matrix","url":"/film/1","yearOfProduction":1999,"duration":8160,"category":"Film","directors":[{"name":"L. W."}],"stats":{"ratingCount":2},"rating":8.1}]}}}"#) { $0.content == "Film | Original title: The Matrix | Director(s): L. W. | Duration: 136 min | Rating: 8.1/10 (2 votes)" },
        Case("quark", "https://q.org/", "Linux", #"<script type="application/json" id="s-data-1" data-used-by="hydrate">{"data":{"initialData":{"titleProps":{"content":"<em>Linux</em>"},"summaryProps":{"content":"text"},"sourceProps":{"dest_url":"https://q.org/","time":0}}}}</script>"#) { $0.content == "text" && $0.publishedDate == nil },
        Case("bpb", "https://www.bpb.de/a/1/", "Titel", #"{"teaser":[{"teaser":{"title":"Titel","text":"<p>Text</p>","link":{"url":"/a/1/"}},"extension":{"publishingDate":1700000000,"overline":"Artikel","authors":[{"name":"A. B."}]}}]}"#) { $0.metadata == "Artikel | A. B." && $0.content == "Text" },
        Case("tagesschau", "https://t.org/1.html", "Titel", #"{"searchResults":[{"type":"story","shareURL":"https://t.org/1.html","title":"Titel","firstSentence":"Satz.","date":"2026-12-01T10:00:00.000+01:00"}]}"#) { $0.publishedDate == parseDate("2026-12-01T09:00:00Z") },
        Case("openlibrary", "https://openlibrary.org/works/1", "Dune", #"{"docs":[{"key":"/works/1","title":"Dune","author_name":["Frank Herbert"],"first_publish_year":1965,"cover_i":5}]}"#) { $0.thumbnail == "https://covers.openlibrary.org/b/id/5-M.jpg" && $0.publishedDate != nil },
        Case("crossref", "https://p.org/", "Paper", #"{"message":{"items":[{"type":"component","title":["no"]},{"type":"journal-article","title":["Paper"],"URL":"https://doi.org/1","resource":{"primary":{"URL":"https://p.org/"}},"author":[{"given":"A.","family":"B"},{}],"published":{"date-parts":[[2020,3]]}}]}}"#) { $0.publishedDate == parseDate("2020-03-01") },
        Case("openalex", "https://p.org/", "Paper", #"{"results":[{"title":"Paper","doi":"https://doi.org/10.1/x","primary_location":{"landing_page_url":"https://p.org/"},"abstract_inverted_index":{"world":[1],"Hello":[0,2]}},{"id":"no title"}]}"#) { $0.content == "Hello world Hello" && $0.extra["doi"]?.text == "10.1/x" },
        Case("steam", "https://store.steampowered.com/app/620", "Portal 2", #"{"items":[{"id":620,"name":"Portal 2","price":{"currency":"USD","final":999},"platforms":{"windows":true,"mac":false,"linux":true}}]}"#) { $0.content == "Price: 9.99 USD | Platforms: linux, windows" },
        Case("discuss.python", "https://discuss.python.org/p/7", "A & B", #"{"topics":[{"id":1,"title":"A &amp; B","posts_count":3,"has_accepted_answer":true,"created_at":"2026-01-02T03:04:05.000Z"}],"posts":[{"id":7,"topic_id":1,"username":"me","blurb":"text"},{"id":8,"topic_id":2}]}"#) { $0.metadata == "@me | comments: 3 | answered" },
        Case("hackernews", "https://news.ycombinator.com/item?id=1", "Swift", #"{"hits":[{"objectID":"1","title":"Swift","url":"https://s.org","points":5,"num_comments":2,"created_at_i":1700000000,"author":"me"}]}"#) { $0.metadata == "points: 5 | comments: 2" },
        Case("national vulnerability database", "https://nvd.nist.gov/vuln/detail/CVE-1", "CVE-1", #"{"response":[{"grid":{"vulnerabilities":[{"cve":{"id":"CVE-1","descriptions":[{"value":"text"}],"metrics":{"cvssMetricV31":[{"cvssData":{"baseSeverity":"HIGH","baseScore":8.1}}]}}}]}}]}"#) { $0.metadata == "Severity: HIGH | CVSS Score: 8.1" },
        Case("npm", "https://npm.org/react", "react", #"{"results":[{"package":{"name":"react","version":"19.0.0","links":{"npm":"https://npm.org/react"},"keywords":["ui"]},"flags":{"unstable":true}}]}"#) { $0.extra["version"]?.text == "19.0.0" && $0.extra["tags"]?.texts == ["unstable", "ui"] },
        Case("voidlinux", "https://github.com/void-linux/void-packages/tree/master/srcpkgs/curl", "curl | curl-dbg", #"{"data":[{"name":"curl","version":"8","revision":1,"short_desc":"text","filename_size":2048,"repository":"current"},{"name":"curl-dbg","repository":"debug"}]}"#) { $0.extra["version"]?.text == "v8_1" },
        Case("huggingface datasets", "https://huggingface.co/datasets/a/b", "a/b", #"[{"id":"a/b","likes":1200,"downloads":0,"tags":["x"],"createdAt":"2026-01-02T03:04:05.000Z"}]"#) { $0.content == "Likes: 1200 | Tags: x" },
        Case("jisho", "https://jisho.org/word/%E5%AE%B6", "家 (いえ)", #"{"data":[{"slug":"家","japanese":[{"word":"家","reading":"いえ"}],"senses":[{"english_definitions":["house","home"],"parts_of_speech":["Noun"]}]}]}"#) { $0.content == "house; home." },
    ]

    static let html: [Case] = [
        Case("fastbot", "https://a.org/", "Cat", "<section class='organic-results'><div class='result-item mb-6'><a href='https://a.org/' class='domain'>a.org</a><a href='https://a.org/'>Cat</a><div class='snippet text-sm'>Meow</div><div class='sitelinks'><a href='https://a.org/x'>X</a></div></div></section>") { $0.content == "Meow" },
        Case("imgur", "https://imgur.com/gallery/1", "Cat", "<div class='cards'><div class='post'><a href='/gallery/1'><img alt='Cat' src='//i.imgur.com/abcdefgb.jpg'></a></div></div>") { $0.imgSrc == "https://i.imgur.com/abcdefg.jpg" && $0.extra["thumbnail_src"]?.text == "https://i.imgur.com/abcdefgb.jpg" },
        Case("uxwing", "https://uxwing.com/home/", "Home", "<article id='post-1' class='post category-user-interface tag-home'><a href='https://uxwing.com/home/'><img src='https://uxwing.com/h.svg' alt='Home'></a></article>") { $0.content == "user interface, home" },
        Case("yandex images", "https://p.org/", "Cat", #"<div data-state='{"initialState":{"serpList":{"items":{"keys":["a"],"entities":{"a":{"image":"//i.org/t","viewerData":{"dups":[{"url":"https://i.org/s.jpg","w":1,"h":1},{"url":"https://i.org/b.jpg","w":9,"h":9}],"snippet":{"url":"https://p.org/","title":"Cat"}}}}}}}}'></div>"#) { $0.imgSrc == "https://i.org/b.jpg" && $0.extra["thumbnail_src"]?.text == "https://i.org/t" },
        Case("acfun", "https://www.acfun.cn/v/ac1", "Cat", #"<script>bigPipe.onPageletArrive({"id":"pagelet_video","html":"<div class=\"search-video\" data-exposure-log='{\"content_id\":1,\"title\":\"Cat\"}'><div class=\"video__cover\"><a><img src=\"https://i.org/t.jpg\"></a><span class=\"video__duration\">01:00</span></div></div>"});</script>"#) { $0.length == "01:00" && $0.thumbnail == "https://i.org/t.jpg" },
        Case("niconico", "https://www.nicovideo.jp/watch/sm1", "Cat", "<meta name='server-response' content='{&quot;data&quot;:{&quot;response&quot;:{&quot;$getSearchVideoV2&quot;:{&quot;data&quot;:{&quot;items&quot;:[{&quot;id&quot;:&quot;sm1&quot;,&quot;title&quot;:&quot;Cat&quot;,&quot;duration&quot;:61}]}}}}}'>") { $0.length == "0:01:01" },
        Case("naver videos", "https://v.org/1", "Cat", "<div class='x _svp_item'><a class='fds-video-thumbnail-size' href='https://v.org/1'><img src='https://i.org/t.jpg'><span class='sds-comps-text-type-footnote'>01:13</span></a><div class='fds-video-title-with-profile'><a href='https://v.org/1' target='_blank'><span>Cat</span><span>new window</span></a></div></div>") { $0.length == "01:13" },
        Case("naver", "https://a.org/", "A", "<div class='x fds-web-normal-doc-root'><a href='https://keep.naver.com/'></a><a href='https://a.org/'><span class='sds-comps-text-type-headline1'>A</span></a><span class='sds-comps-text-type-body1'>text</span></div>") { $0.content == "text" },
        Case("ina", "https://www.ina.fr/v/1", "Titre", "<div id='searchHits'><div><a href='/v/1'><img data-src='https://i.org/t.jpg'></a><div class='title-bloc-small'>Titre</div><div class='dateAgenda'>1999</div></div></div>") { $0.content == "1999" },
        Case("google play movies", "https://play.google.com/store/movies/1", "Matrix", "<c-wiz><section><header>Movies</header><a href='/store/movies/1'><div><img src='https://i.org/t.jpg'></div><div><div title='Matrix'>Matrix</div><div class='p'>9 €</div></div></a></section></c-wiz>") { $0.metadata.contains("9 €") },
        Case("google play apps", "https://play.google.com/store/apps/1", "App", "<c-wiz jsrenderer='RBsfwb'><div role='listitem'><a href='/store/apps/1'><img src='https://i.org/t.jpg'><span class='DdYX5'>App</span><span class='wMUdtb'>Maker</span></a></div></c-wiz>") { $0.content == "Maker" },
        Case("rottentomatoes", "https://r.org/m/1", "Matrix", "<search-page-media-row releaseyear='1999' tomatometerscore='83' cast='K. R.'><a href='https://r.org/m/1'><img alt='Matrix' src='https://i.org/t.jpg'></a></search-page-media-row>") { $0.content == "From 1999, Score: 83, Starring K. R." },
        Case("tmdb", "https://www.themoviedb.org/movie/603", "Matrix", "<div class='comp:media-card w-full'><a href='/movie/603'><img src='https://i.org/t.jpg'></a><a href='/movie/603'><h2><span>Matrix</span></h2></a><p>text</p></div>") { $0.content == "text" && $0.thumbnail == "https://i.org/t.jpg" },
        Case("seznam", "https://a.org/", "A", "<div id='searchpage-root'><div class='Layout--left'><div><h3><a href='https://a.org/'>A</a></h3><p>text</p></div><div><h3><a href='https://www.seznam.cz/x'>own</a></h3></div></div></div>") { $0.content == "text" },
        Case("yandex", "https://a.org/", "A", "<ul><li class='serp-item'><h3 class='b-serp-item__title'><a class='b-serp-item__title-link' href='https://a.org/'><span>A</span></a></h3><div class='b-serp-item__content'><div class='b-serp-item__text'>text</div></div></li></ul>"),
        Case("reloado", "https://a.org/", "A", "<div class='result-item'><h2 class='result-title h6'><a href='https://a.org/'>A</a></h2><div class='result-excerpt'>text</div></div>"),
        Case("abcnyheter", "https://a.org/", "A", "<ul class='results__list'><li class='result'><a href='https://a.org/'><h3>A</h3></a><div>text</div></li></ul>"),
        Case("ansa", "https://www.ansa.it/1.html", "Roma", "<section class='search-results'><article><h2><a href='/1.html'>Roma</a></h2><p class='summary'>text</p><time datetime='2026-12-28T11:35:02Z'></time></article></section><article><h2><a href='/ad'>no</a></h2></article>") { $0.publishedDate == parseDate("2026-12-28T11:35:02Z") },
        Case("destatis", "https://www.destatis.de/1", "Titel", "<div class='c-result c-result--recommended'><div class='column'><h2><a href='https://www.destatis.de/1'>Titel</a></h2><p>text</p></div></div>") { $0.content == "text" },
        Case("naver news", "https://n.org/1", "News", "<div class='sds-comps-base-layout sds-comps-full-layout'><a nocr='1' href='https://n.org/1'><span class='sds-comps-text-type-headline1'>News</span></a><span class='sds-comps-text-type-body1'>text</span></div>"),
        Case("duden", "https://www.duden.de/rechtschreibung/Haus", "Haus", "<section class='vignette'><h2><a href='/rechtschreibung/Haus'>Ha\u{AD}us</a></h2><p>Substantiv</p></section>") { $0.content == "Substantiv" },
        Case("emojipedia", "https://emojipedia.org/cat", "🐈 Cat", "<div class='EmojisList_x'><a href='/cat'>🐈 Cat</a></div>"),
        Case("geizhals", "https://geizhals.de/ssd.html", "SSD", "<article class='galleryview__item card'><img class='galleryview__image' src='https://i.org/t.webp' title='SSD 1TB'><h3><a href='https://geizhals.de/ssd.html'>SSD</a></h3><div class='galleryview__offercount'>9 Angebote</div><span class='price'>€ 92,90</span></article>") { $0.extra["price"]?.text == "from € 92,90" && $0.content == "SSD 1TB" && $0.template == "products.html" },
        Case("alpine linux packages", "https://pkgs.alpinelinux.org/package/edge/main/x86_64/curl", "curl", "<table><tbody><tr><td class='package'><a href='/package/edge/main/x86_64/curl'>curl</a></td><td class='version'>8.1-r0</td><td class='url'><a href='https://curl.se'>URL</a></td><td class='license'>curl</td><td>edge</td><td class='repo'>main</td><td>x86_64</td><td class='maintainer'>N. C.</td><td class='bdate'>2026-12-01 10:00:00</td></tr></tbody></table>") { $0.extra["version"]?.text == "8.1-r0" && $0.extra["homepage"]?.text == "https://curl.se" },
        Case("apk mirror", "https://www.apkmirror.com/apk/1/#downloads", "App 1.0", "<div id='content'><div class='listWidget'><div><div class='appRow'><img src='/t.png'><h5><a href='/apk/1/'>App 1.0</a></h5></div></div></div></div>") { $0.thumbnail == "https://www.apkmirror.com/t.png" },
        Case("fdroid", "https://f-droid.org/packages/a", "App", "<a class='package-header' href='https://f-droid.org/packages/a'><img class='package-icon' src='https://i.org/t.png'><div><h4 class='package-name'>App</h4><div><span class='package-summary'>text</span><span class='package-license'>MIT</span></div></div></a>") { $0.content == "text - MIT" },
        Case("lib.rs", "https://lib.rs/crates/serde", "serde", "<main><div><ol><li><a href='/crates/serde'><div class='h'><h4>serde</h4><p>text</p></div><div class='meta'><span class='version stable'>1.0</span></div></a></li></ol></div></main>") { $0.extra["version"]?.text == "1.0" },
        Case("ollama", "https://ollama.com/library/llama", "llama", "<ul role='list'><li><a href='/library/llama'><h2>llama</h2><span title='Updated November 30, 2024'>2y</span><p>text</p><span title='1,000 downloads'>1K</span></a></li></ul>") { $0.publishedDate == parseDate("2024-11-30") && $0.metadata == "1,000 downloads" },
        Case("pub.dev", "https://pub.dev/packages/http", "http", "<div class='packages-item'><div><h3><a href='/packages/http'>http</a></h3><div><div class='packages-description'><span>text</span></div></div></div></div>") { $0.content == "text" },
        Case("rubygems", "https://rubygems.org/gems/rails", "rails", "<a href='/gems/rails'><h2 data-testid='rubygem-name'>rails</h2><code>8.1</code><p>text</p><span title='Total downloads: 5'>5</span></a>") { $0.extra["version"]?.text == "8.1" && $0.extra["popularity"]?.text == "5" },
        Case("btdigg", "https://btdig.com/1", "ubuntu", "<div class='one_result'><div class='torrent_name'><a href='https://btdig.com/1'>ubuntu</a></div><span class='torrent_size'>5 GB</span><div class='torrent_magnet'><a href='magnet:?xt=1'>m</a></div></div>") { $0.extra["magnetlink"]?.text == "magnet:?xt=1" && $0.extra["filesize"]?.text == "5 GB" },
        Case("nyaa", "https://nyaa.si/view/1", "ubuntu", "<table class='torrent-list'><tr><th>x</th></tr><tr><td><a title='Software'></a></td><td><a class='comments' href='/c'>3</a><a href='/view/1'>ubuntu</a></td><td><a href='/d'></a><a href='magnet:?xt=1'></a></td><td>5 GiB</td><td>2026-12-01 10:00</td><td>7</td><td>2</td><td>99</td></tr></table>") { $0.extra["seed"]?.text == "7" && $0.extra["leech"]?.text == "2" && $0.publishedDate != nil && $0.extra["magnetlink"]?.text == "magnet:?xt=1" },
        Case("solidtorrents", "https://bitsearch.to/torrent/1", "ubuntu", "<div class='x torrent-result-card'><h3><a href='/torrent/1'>ubuntu</a></h3><div class='torrent-result-meta'><span><i class='fas fa-folder'></i><span>Software</span></span><span><i class='fas fa-download'></i><span>5 GB</span></span><span><i class='fas fa-calendar'></i><span>3/2/2024</span></span></div><span data-swarm-field='seeders'>7</span><span data-swarm-field='leechers'>2</span><a href='magnet:?xt=1'>m</a></div>") { $0.extra["seed"]?.text == "7" && $0.extra["leech"]?.text == "2" && $0.extra["filesize"]?.text == "5 GB" && $0.publishedDate == parseDate("2024-03-02") && $0.metadata == "Software" },
    ]

    @Test(arguments: json + html) func reads(_ c: Case) async throws {
        let engine = try #require(EngineRegistry.byName[c.engine])
        let result = try #require(try await engine.search(Self.request(answer: c.answer)).results.first)
        #expect(result.url == c.url)
        #expect(result.title == c.title)
        #expect(c.check(result), "\(result)")
    }

    /// Every engine, also the ones without a case above: strange queries must give a valid address, broken answers must not crash.
    @Test(arguments: EngineRegistry.all.map(\.name)) func survives(_ name: String) async throws {
        let engine = try #require(EngineRegistry.byName[name])
        let answers = ["", "{}", "[]", "[{}]", "null", "<html></html>", #"{"data":[1,"x",null,{}],"results":{"a":[[]]},"items":[{"url":5}],"hits":[]}"#, "<table><tr><td><a href=''></a></td></tr></table>"]
        for (i, answer) in answers.enumerated() {
            let request = Self.request(["a b", "ä日本🐈", "a&b=c#d?e/f%20\"'<>", "1 usd in eur"][i % 4], page: 1 + i % 3, answer: answer) { sent in
                #expect(sent.url?.host()?.contains(".") == true && sent.url?.absoluteString.contains(" ") == false, "\(sent)")
            }
            _ = try? await engine.search(request)
        }
    }

    @Test func onlySepiaSearchFiltersLanguages() async throws {
        for (name, filters) in [("sepiasearch", true), ("peertube", false)] {
            var request = Self.request(answer: "{}") { #expect($0.url?.absoluteString.contains("=de") == filters, "\($0)") }
            request.locale = "de"
            _ = try await EngineRegistry.byName[name]!.search(request)
        }
    }

    @Test func wallhavenHidesSketchyPicturesWhenStrict() async throws {
        for (level, purity) in [(0, "110"), (1, "110"), (2, "100")] {
            var request = Self.request(answer: "{}") { #expect($0.url?.absoluteString.contains("purity=" + purity) == true, "\($0)") }
            request.safesearch = level
            _ = try await EngineRegistry.byName["wallhaven"]!.search(request)
        }
    }

    @Test func fastbotSuggestions() async throws {
        let page = "<section class='related-searches mb-4'><a href='/search?q=x'><span>Cat food</span> <span>🔍</span></a></section>"
        #expect(try await EngineRegistry.byName["fastbot"]!.search(Self.request(answer: page, type: "text/html")).suggestions == ["Cat food"])
    }

    @Test func synonymsStayWithTheirMeaning() async throws {
        let group = { (id: Int, heading: String, meaning: String, words: String) in
            "<li class='synonyms-list-item clear-content'><div class='synonyms-list-group\(heading)'>Bedeutung: <b>\(meaning)</b></div><div class='synonyms-list-content' id='g\(id)'><div class='upper-synonyms'><i>schnell</i>\(words)</div></div></li>"
        }
        let page = "<ul>" + group(1, " first", "schnell", "<a href='/a'>knapp</a> <a href='/b'>fix</a>") + group(2, "", "bald", "<a href='/c'>kaum</a>") + "</ul>"
        let results = try await EngineRegistry.byName["woxikon.de synonyme"]!.search(Self.request("schön", answer: page, type: "text/html")).results
        #expect(results.map(\.title) == ["Bedeutung: schnell", "Bedeutung: bald"] && results.map(\.content) == ["knapp, fix", "kaum"])
        #expect(results.map(\.url) == ["https://synonyme.woxikon.de/synonyme/sch%C3%B6n.php#g1", "https://synonyme.woxikon.de/synonyme/sch%C3%B6n.php#g2"])
    }

    @Test func instantAnswers() async throws {
        let ddg = Definitions.parse(JSON(text: #"{"Heading":"Berlin","AbstractURL":"http://w.org/Berlin","AbstractSource":"Wikipedia","Abstract":"Capital.","RelatedTopics":[{"FirstURL":"https://d.org/x","Result":"<a href='https://d.org/x'>Potsdam</a> city"}],"Infobox":{"content":[{"data_type":"string","label":"Area","value":"891 km2"}]}}"#)!)
        #expect(ddg.infoboxes.first?.id == "https://w.org/Berlin" && ddg.infoboxes.first?.attributes.first?.value == "891 km2" && ddg.suggestions == ["Potsdam"])
        let meteo = OpenMeteo.parse(JSON(text: #"{"timezone":"Europe/Berlin","current":{"temperature_2m":8.6,"weather_code":61,"wind_speed_10m":36,"wind_direction_10m":180},"hourly":{"time":[0,3600,7200,10800],"temperature_2m":[1,2,3,4]}}"#)!, place: "Berlin")
        #expect(meteo.answers.first?.answer == "Berlin: 9 °C, light rain")
        #expect(meteo.answers.first?.extra["current"]?["wind"].text == "S: 10 m/s" && meteo.answers.first?.extra["forecasts"]?.array.count == 2)
        let weather = DuckDuckGoWeather.parse(JSON(text: #"{"currentWeather":{"conditionCode":"MostlyCloudy","temperature":9.4,"humidity":0.5}}"#)!, query: "berlin")
        #expect(weather.answers.first?.answer == "berlin: 9 °C, mostly cloudy")
        #expect(DuckDuckGoWeather.parse([:], query: "x").answers.isEmpty)
    }

    @Test func iconListIsLoadedOnce() async throws {
        let loads = Mutex(0)
        let search = IconLists.search("https://icons.test.org/list.json") { json, words in json.texts.filter { IconLists.matches($0, words) }.map { IconLists.result("https://i.org/\($0).svg", $0, "") } }
        for broken in ["", "<html>", "[]"] { _ = try? await search(Self.request("house", answer: broken)) }
        for query in ["House", "tree cat"] {
            let results = try await search(Self.request(query, answer: #"["house","tree"]"#) { _ in loads.withLock { $0 += 1 } }).results
            #expect(results.map(\.title) == [query == "House" ? "house" : "tree"] && results[0].extra["img_format"]?.text == "SVG")
        }
        #expect(loads.withLock { $0 } == 1)
    }

    @Test func dataInScripts() {
        #expect(embeddedJSON(in: #"var x = {"a":"}\"{","b":[1,{"c":2}]}; more }"#, after: "x =")?["b"][1]["c"].int == 2)
        #expect(embeddedJSON(in: "x = {never closed", after: "x =") == nil && embeddedJSON(in: "nothing", after: "x") == nil)
        #expect(absolute("//a.org/x", "https://b.org/y") == "https://a.org/x" && absolute("/x", "https://b.org/y?z") == "https://b.org/x" && absolute("http://c.org", "https://b.org") == "http://c.org")
    }

    /// Startpage gives out a code that expires at some point.
    @Test func startpageGetsNewCodeAfterRefusal() async throws {
        let homes = Mutex(0)
        var request = EngineRequest(query: "q")
        request.http.stub = { sent in
            if sent.url!.path == "/" { homes.withLock { $0 += 1 } }
            let page = sent.url!.path == "/" ? "<form id='search'><input name='sc' value='code'></form>" : ""
            let url = sent.url!.path == "/" ? sent.url! : URL(string: "https://www.startpage.com/error-pages/x")!
            return HTTPResult(data: Data(page.utf8), status: 200, url: url, type: "text/html")
        }
        await EngineCache.shared.remove("startpage sc")
        for _ in 1...2 { await #expect(throws: EngineError.self) { try await Startpage.search("web", request) } }
        #expect(homes.withLock { $0 } == 2)

        // An expired cached code is replaced without failing the search.
        let retryHomes = Mutex(0), searches = Mutex(0)
        var retry = EngineRequest(query: "q")
        let resultPage = #"<script>React.createElement(UIStartpage.AppSerpWeb, {"render":{"presenter":{"regions":{"mainline":[{"display_type":"web-google","results":[{"clickUrl":"https://a.org/","title":"A","description":"text"}]}]}}}})</script>"#
        retry.http.stub = { sent in
            let path = sent.url!.path
            if path == "/" {
                retryHomes.withLock { $0 += 1 }
                return HTTPResult(data: Data("<form id='search'><input name='sc' value='new'></form>".utf8), status: 200, url: sent.url!, type: "text/html")
            }
            if path == "/sp/search" {
                searches.withLock { $0 += 1 }
                let body = sent.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
                if body.contains("sc=old") {
                    return HTTPResult(data: Data(), status: 200, url: URL(string: "https://www.startpage.com/error-pages/x")!, type: "text/html")
                }
                return HTTPResult(data: Data(resultPage.utf8), status: 200, url: sent.url!, type: "text/html")
            }
            return HTTPResult(data: Data(), status: 404, url: sent.url!, type: "")
        }
        await EngineCache.shared.set("startpage sc", "old")
        let output = try await Startpage.search("web", retry)
        #expect(output.results.map(\.title) == ["A"])
        #expect(retryHomes.withLock { $0 } == 1)
        #expect(searches.withLock { $0 } == 2)
        await EngineCache.shared.remove("startpage sc")
    }

    @Test func magnificSolvesItsArithmeticChallenge() async throws {
        await EngineCache.shared.remove("magnific ak_bmsc")
        let searches = Mutex(0), verifies = Mutex(0)
        let verifyBody = Mutex(""), verifyCookie = Mutex("")
        var request = EngineRequest(query: "cat")
        let page = #"<html><script>"bm-verify": "verify-token"; var i = 12; var j = i + Number("30");</script></html>"#
        let answer = #"{"items":[{"name":"Cat","url":"https://a.org/cat","preview":{"url":"https://a.org/cat.jpg","width":8,"height":6}}]}"#
        request.http.stub = { sent in
            let path = sent.url!.path
            if path == "/api/regular/search" {
                searches.withLock { $0 += 1 }
                if (sent.value(forHTTPHeaderField: "Cookie") ?? "").contains("ak_bmsc=token") {
                    return HTTPResult(data: Data(answer.utf8), status: 200, url: sent.url!, type: "application/json")
                }
                return HTTPResult(data: Data(page.utf8), status: 200, url: sent.url!, type: "text/html",
                                  headers: ["Set-Cookie": "bm_sz=challenge; Path=/"])
            }
            if path == "/_sec/verify" {
                verifies.withLock { $0 += 1 }
                verifyBody.withLock { $0 = sent.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "" }
                verifyCookie.withLock { $0 = sent.value(forHTTPHeaderField: "Cookie") ?? "" }
                return HTTPResult(data: Data(), status: 200, url: sent.url!, type: "text/html",
                                  headers: ["Set-Cookie": "ak_bmsc=token; Path=/"])
            }
            return HTTPResult(data: Data(), status: 404, url: sent.url!, type: "")
        }
        let engine = try #require(EngineRegistry.byName["magnific"])
        let first = try await engine.search(request), second = try await engine.search(request)
        #expect(first.results.first?.title == "Cat" && first.results.first?.imgSrc == "https://a.org/cat.jpg")
        #expect(second.results.first?.title == "Cat")
        let body = JSON(data: Data(verifyBody.withLock { $0 }.utf8))
        #expect(body?["bm-verify"] == "verify-token" && body?["pow"] == 42)
        #expect(verifyCookie.withLock { $0 }.contains("bm_sz=challenge"))
        #expect(searches.withLock { $0 } == 3)
        #expect(verifies.withLock { $0 } == 1)
        await EngineCache.shared.remove("magnific ak_bmsc")
    }

    @Test func unknownBotChecksAreNotSolved() async {
        let page = Self.request(answer: "<html>checking your browser</html>", type: "text/html")
        await #expect(throws: EngineError.self) { try await EngineRegistry.byName["magnific"]!.search(page) }
    }
}
