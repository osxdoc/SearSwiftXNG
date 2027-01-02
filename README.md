# SearSwiftXNG

[SearXNG](https://github.com/searxng/searxng) as a native macOS app in Swift. The app searches in its own Mac window, and runs SearXNG's search service on `http://127.0.0.1:8888` for browsers and scripts on the same Mac. No Python, no Docker, no Swift dependencies.

**This is an unofficial port.** It is not made or supported by the SearXNG project.

**Use it at your own risk.** There is no warranty and I accept no liability for anything, see [Disclaimer](#disclaimer).

![The search window with results for "metasearch engine"](Screenshots/search.png)

| Pictures and icons | Settings for all engines | What is being searched right now |
|---|---|---|
| ![Grid of icons](Screenshots/pictures.png) | ![List of search engines with switches](Screenshots/settings.png) | ![Running and finished searches](Screenshots/activity.png) |

The project has two parts:

- **SearSwiftXNGKit**: a Swift package for macOS 26 and iOS/iPadOS 26 with the search, the engines and the web server
- **SearSwiftXNG** (`App/`): the Mac app, with its own window and settings in SwiftUI

## Install the app

Needs macOS 26. Download `SearSwiftXNG.zip` from the [latest release](https://github.com/osxdoc/SearSwiftXNG/releases/latest), unpack it and move the app to your Applications folder.

The app is not notarized by Apple, so macOS refuses to open it the first time. Then go to System Settings > Privacy & Security and click "Open Anyway". You can also build it yourself.

GitHub builds the app from every change on `main` as well: open the newest run under [Actions](https://github.com/osxdoc/SearSwiftXNG/actions/workflows/build.yml) and download `SearSwiftXNG.zip` at the bottom. That needs a GitHub account.

## Build the app

Needs macOS 26, Xcode 26.6 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
git clone https://github.com/osxdoc/SearSwiftXNG.git
cd SearSwiftXNG/App && xcodegen && open SearSwiftXNG.xcodeproj
```

Tests run without the internet: `swift test`, or for iOS `xcodebuild test -scheme SearSwiftXNGKit -destination 'platform=iOS Simulator,name=iPhone 17'`

## Use the package in your own app

The whole search runs inside your app, on iPhone, iPad and Mac. It asks the search engines directly. No SearSwiftXNG app, server or other service is needed.

In Xcode: File > Add Package Dependencies, then enter `https://github.com/osxdoc/SearSwiftXNG`. In a `Package.swift`:

```swift
.package(url: "https://github.com/osxdoc/SearSwiftXNG", from: "1.5.0")
// in the target:
.product(name: "SearSwiftXNGKit", package: "SearSwiftXNG")
```

```swift
import SearSwiftXNGKit

let response = try await SearXNG.search(.init("swift", categories: ["it"], language: "en"))
for result in response.results { print(result.title, result.url) }

if let next = response.next { let page2 = try await SearXNG.search(next) }
let words = await SearXNG.suggestions(for: "swif")

var settings = SearchSettings(UserDefaults.standard.dictionary(forKey: "search") as? [String: String] ?? [:])
settings[engine: "npm"] = true // SearXNG.engineList has all of them
UserDefaults.standard.set(settings.stored, forKey: "search")
let more = try await SearXNG.search(.init("react", categories: ["it"]), settings: settings)
```

`response` also has `answers`, `infoboxes`, `suggestions` and `unresponsiveEngines`. Fields that only some results have are in `result.extra`, for example `thumbnail_src` of images or `seed` of torrents. `SearXNG.categories` and `SearXNG.engines` list the possible names.

SearXNG's web pages and HTTP API, for a web view or other programs:

```swift
let server = try await SearchServer.start(port: 8888) // keep a reference, stop() ends it. network: true lets other devices in
webPage.load(URLRequest(url: server.url))
```

- `server.settings` is what applies to visitors who have not changed anything.
- `SearchServer.start(activity:)` and `SearXNG.search(_:settings:activity:)` take a closure that is told about every search and the state of its engines, for a view of what the server is doing. Without it nothing about searches is kept.
- A web view needs `NSAllowsLocalNetworking` under `NSAppTransportSecurity` in the Info.plist. A sandboxed Mac app needs the network client entitlement, and network server for `SearchServer`.
- iOS stops the server while the app is in the background, so it is only for the app itself.
- The license is AGPL-3.0. If you distribute an app with this package, you have to publish the app's source code under it too. The terms of Apple's App Store are widely seen as incompatible with the AGPL, check that before you submit an app there.

## Use the app

- Results open in your browser. Categories are in the sidebar, the time range is in the toolbar. ⌘L goes to the search field, ⌘[ and ⌘] go through your searches, ⇧⌘B opens the search in the browser.
- **Settings (⌘,):** language, SafeSearch, suggestions, all engines, the calculator and other extras, and the server. They also apply to browsers and programs that use the server. Browsers can change them for themselves on the Preferences page, which is stored in their cookies.
- The server runs as long as the app runs, also with the window closed. If its port is taken, the window works anyway.
- **Other devices:** switch on "Allow access from other devices" in Settings > Server. The server then listens on `0.0.0.0` and answers to `http://<name of the Mac>.local:8888` and its IP address. As in SearXNG there is no password and no encryption, so leave it off in networks you do not trust, and do not open it to the internet. Behind a reverse proxy, let the proxy send `127.0.0.1:8888` as `Host`.
- **Activity:** Window > Activity (⌥⌘A) shows the last 100 searches while they run: who asks (this app, a browser, a program through the API or another device), for what, and which engines have answered or failed. The icon in the menu bar is filled while a search is running. The list is only in memory. Words that other devices search for are not kept, unless you switch that on. Tell the people who use your server if you do.
- **Docker** containers on the same Mac reach it at `http://host.docker.internal:8888`, also with this setting off.
- Search syntax: `!wp paris`, `!images cats`, `:fr query`, `!!g query` (external bang), `!! query` (first result), `<3 query` (timeout).
- API: `curl 'http://127.0.0.1:8888/search?q=searxng&format=json'`, also `csv` and `rss`. Parameters as in [SearXNG's search API](https://docs.searxng.org/dev/search_api.html).
- Default search engine in a browser: `http://127.0.0.1:8888/search?q=%s`

## Engines

Shortcuts, categories, timeouts and weights are SearXNG's. Tested on 2026-12-28.

| Category | Engines |
|---|---|
| general | duckduckgo, startpage, wikipedia, wikidata, currency, mymemory translated, bing (off by default) |
| images | bing images, duckduckgo images, startpage images, wikicommons.images, pinterest |
| videos | youtube, dailymotion, sepiasearch, bing videos, duckduckgo videos, wikicommons.videos |
| news | bing news, google news, duckduckgo news, startpage news, reuters, wikinews |
| map | openstreetmap, photon |
| music | youtube, mixcloud, radio browser, wikicommons.audio |
| it | github, stackoverflow, askubuntu, superuser, mdn, docker hub, arch linux wiki, gentoo, hoogle, mankier |
| science | arxiv, pubmed, europepmc, semantic scholar, openairepublications, pdbe |
| files | piratebay, bt4g, solidtorrents, wikicommons.files |
| social media | lemmy (communities, users, posts, comments), mastodon (users, hashtags), tootfinder |
| only by !bang | 500px, 1x, stocksnap, shopify stock, chefkoch, wiktionary, wordnik, wttr.in |

These are off by default, as in SearXNG. Switch them on under Preferences > Engines, or ask one directly with its bang, for example `!npm react`:

| Category | Engines |
|---|---|
| general | abcnyheter, bpb, crowdview, encyclosearch, fastbot, keenable, mwmbl, naver, openlibrary, purili, quark, readerfunded, reloado, seznam, wiby, wikibooks, wikiquote, wikisource, wikispecies, wikiversity, wikivoyage, yandex |
| images | artic, baidu images, devicons, findthatmeme, flaticon, flickr, frinkiac, iconify, imgur, ipernity, lucide, material icons, naver images, openverse, quark images, qwant images, selfhst icons, sogou images, uxwing, wallhaven, yandex images |
| videos | acfun, bitchute, google play movies, ina, iqiyi, media.ccc.de, mediathekviewweb, naver videos, niconico, odysee, peertube, pixabay videos, qwant videos, sogou videos |
| news | ansa, il post, naver news, qwant news, tagesschau |
| music | deezer |
| it | alpine linux packages, apk mirror, apple app store, baidu kaifa, cachy os packages, caddy.community, crates.io, discuss.python, ecosystems, fdroid, gitea.com, gitlab, google play apps, hackernews, hex, huggingface, huggingface datasets, huggingface spaces, lib.rs, metacpan, microsoft learn, national vulnerability database, nixos wiki, npm, nuget, ollama, packagist, pi-hole.community, pkg.go.dev, pub.dev, repology, rubygems, voidlinux |
| science | crossref, openalex |
| files | btdigg, nyaa |
| social media | 9gag |
| only by !bang | ddg definitions, destatis, duckduckgo weather, duden, emojipedia, fyyd, geizhals, imdb, jisho, magnific, moviepilot, openmeteo, pixabay images, podchaser, rottentomatoes, senscritique, steam, tmdb, woxikon.de synonyme |

Crowdview finds nothing for most searches and fastbot for many. Their own websites show the same. Ecosystems only finds exact package names. The results of readerfunded come from [ReaderFunded](https://readerfunded.com), a small index of websites that are paid for by their readers. [Keenable's terms](https://keenable.ai/terms) allow personal use only and forbid passing its results on, so leave it off if other people use your server. [Purili](https://puri.li/terms) is for personal, non-commercial use.

Not included, although SearXNG enables them by default:

- Refuse automated requests: brave, vimeo, unsplash, picjumbo, genius, etymonline, lingva, dictzone, pypi, bandcamp, google scholar
- Returned nothing usable: kickass (fake page), openairedatasets (endpoint is gone)
- Would need keys taken from other websites: google cse, pexels, soundcloud
- google videos (depends on imitating an old phone), ahmia and torch (need Tor)

Of the engines that SearXNG has switched off, these are missing. Not every one of them has been tried:

- Need an account, an API key or a server of your own
- Answer programs with a bot check or an error: for example baidu, sogou, qwant (web), bilibili, codeberg, yahoo, 1337x, annas archive
- Only work with a faked identity or with tokens taken from the website: google, google images, brave, wolframalpha, giphy, tineye
- habrahabr shows its results only with JavaScript
- Could not be reached when tested: for example library genesis, mozhi, wikimini, free software directory
- Engines that SearXNG marks as `inactive`, for example openclipart and deviantart. Included are purili, readerfunded, wallhaven, ecosystems and repology, which have an open API

## Differences from SearXNG

- Host names from the internet and background requests of other websites are refused, so that no website can use the server.
- `json`, `csv` and `rss` are enabled. SearXNG only enables `html`.
- Anubis challenges (fast, slow, preact and metarefresh) and Magnific's arithmetic bot check are calculated and answered. Other bot checks are not solved: the engine reports an error and pauses.
- The timeout is 3 seconds longer until the first engine has answered after a launch, because iOS delays the first connections of a new installation.
- Each engine has only its own timeout, a slow one does not extend those of the others.
- `auto` uses the language of the browser and does not detect the language of the query.
- Google News uses the RSS feed (no paging), Arch Linux Wiki the MediaWiki API.
- Several engines read the current pages of websites that have changed since SearXNG's version: solidtorrents, tmdb, geizhals, ansa, niconico, naver videos, ollama, rubygems, reloado.
- PeerTube searches the videos that peer.tube knows, because that server refuses SearXNG's request for the global index. These are few, so the language is ignored. SepiaSearch has the global index.
- MetaCPAN uses the search of its website, because the server refuses SearXNG's request. Repology shows the 50 projects that are in the most repositories, the most common first. Ecosystems links to the package registries, 20 at most.
- ReaderFunded and ecosystems have 6 seconds to answer instead of 3.
- Woxikon has one result for each meaning of a word. SearXNG has one for each synonym.
- Naver images, videos and news have no paging, and the image searches of Baidu, Quark and Yandex no time range. SearXNG offers both, but the results stay the same.
- The web pages have the name and logo of this project. Music and video players are only on the web pages, the Mac window opens such results in the browser.
- English interface only. No `settings.yml`, limiter, Tor, DOI rewriting, favicons, hostname rules or OpenMetrics.

## Not getting blocked

Search engines block clients that ask too often. The app therefore asks as little as possible:

- Answers are kept in memory for 10 minutes, empty ones for a minute. Reloading, going back and exporting do not ask again. Concurrent identical searches with the same timeout share one request.
- Autocomplete waits for four characters, reuses cached suggestions during a search pause and skips new requests to that provider. A refusal from the suggestions endpoint pauses suggestions separately.
- Tokens that engines need again later, for example Startpage's code or DuckDuckGo's continuation token, survive a restart in the system cache. Only hashed keys are written, never search terms; suggestions stay in memory only.
- If a server closes the connection or is briefly unreachable, a request is tried once more before the engine counts as failed.
- Each search engine company gets 20 requests at once, then one every 2 seconds. Further ones are answered with "too many searches".
- Anubis proof-of-work challenges are solved up to difficulty 4 (metarefresh up to 2), and the short-lived cookie is reused for four minutes. Magnific's arithmetic check is solved and its cookie is reused for two hours.
- An engine that refuses is left alone for 3 minutes, after an unsolved Anubis or DuckDuckGo bot check for 10 minutes, twice as long each time it happens again, up to an hour. Most other CAPTCHAs pause it for an hour at once. `Retry-After` is respected.

This makes blocks rare but can not rule them out. Apart from these calculations, the app does not try to get around them.

Engines read web pages that can change at any time. `/stats` shows which engines fail.

## Update SearXNG's theme and data

```bash
swift Scripts/import_upstream.swift path/to/searxng
```

## Disclaimer

This software is provided "as is", without warranty of any kind. As far as the law allows, the author accepts no responsibility or liability for any damage or other consequence of using it or of not being able to use it. This includes:

- lost data, broken devices or software, costs, and security problems, for example after opening the server to a network
- the content, correctness, legality and availability of search results and the pages, files and torrents they link to
- blocks, bans or claims by search engines and other services. You are responsible for respecting their terms and the laws of your country.
- other people's changes to this software and apps that contain it

There is no right to support, updates or fixes. Sections 15 to 17 of the [license](LICENSE) apply. Names and trademarks belong to their owners. This project is not connected to SearXNG or to any of the search engines and services it asks.

## License

[AGPL-3.0-or-later](LICENSE). Search logic, theme, icons and data are taken from SearXNG, © its contributors. Which version, and the licenses of the components in its JavaScript, are in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md). Tracker rules are downloaded at launch from [ClearURLs](https://clearurls.xyz) (LGPL-3.0).

If you publish a modified version, set `sourceURL` in [SearXNG.swift](Sources/SearSwiftXNGKit/SearXNG.swift) to your own source code. The pages of the server link to it.
