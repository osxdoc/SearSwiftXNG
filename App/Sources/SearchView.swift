import MapKit
import SearSwiftXNGKit
import SwiftUI

struct SearchView: View {
    @Environment(Service.self) private var service
    @Bindable var model: SearchModel
    @FocusState private var searching: Bool

    var body: some View {
        NavigationSplitView {
            List(selection: Binding { model.category } set: { if let new = $0 { model.category = new } }) {
                ForEach(service.settings.categories, id: \.self) { Label(Category.title($0), systemImage: Category.symbol($0)) }
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 180, max: 260)
        } detail: {
            Group { if model.searched == nil { StartView() } else { ResultsView(model: model) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom) { if let error = service.error { ServerWarning(text: error) } }
        }
        .navigationTitle(model.searched?.text ?? "SearSwiftXNG")
        .navigationSubtitle(model.searched == nil ? "" : Category.title(model.category))
        .searchable(text: $model.text, placement: .toolbar, prompt: "Search the web")
        .searchFocused($searching)
        .searchSuggestions { ForEach(model.completions, id: \.self) { Text($0).searchCompletion($0) } }
        .onSubmit(of: .search) { model.submit() }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button("Back", systemImage: "chevron.backward") { model.go(-1) }.disabled(!model.canGo(-1))
                Button("Forward", systemImage: "chevron.forward") { model.go(1) }.disabled(!model.canGo(1))
            }
            ToolbarItem {
                Picker("Time", systemImage: "clock", selection: $model.timeRange) {
                    Text("Any time").tag(SearXNG.TimeRange?.none)
                    ForEach(SearXNG.TimeRange.allCases, id: \.self) { Text("Past \($0.rawValue)").tag(Optional($0)) }
                }
                .help("Only results from this time")
            }
        }
        .onChange(of: model.text) { model.complete() }
        .onChange(of: model.category) { model.update() }
        .onChange(of: model.timeRange) { model.update() }
        .onChange(of: model.wantsFocus) { if model.wantsFocus { (searching, model.wantsFocus) = (true, false) } }
        .onAppear { searching = true }
        .environment(\.openURL, OpenURLAction { Service.open($0); return .handled })
    }
}

enum Category {
    private static let symbols = [
        "general": "magnifyingglass", "images": "photo", "videos": "play.rectangle", "news": "newspaper", "map": "map", "music": "music.note",
        "it": "chevron.left.forwardslash.chevron.right", "science": "atom", "files": "doc", "social media": "bubble.left.and.bubble.right",
    ]
    static func symbol(_ name: String) -> String { symbols[name] ?? "square.grid.2x2" }
    static func title(_ name: String) -> String { name == "it" ? "IT" : name.capitalized }
}

private struct StartView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 128, height: 128).accessibilityHidden(true)
            Text("SearSwiftXNG").font(.largeTitle.bold())
            Text("Asks many search engines at once, straight from this Mac.").foregroundStyle(.secondary)
        }
    }
}

private struct ServerWarning: View {
    let text: String

    var body: some View {
        HStack {
            Label("The server is not running. \(text)", systemImage: "exclamationmark.triangle").font(.callout)
            Spacer()
            SettingsLink { Text("Settings…") }
        }
        .padding(10).background(.bar)
    }
}

private struct ResultsView: View {
    let model: SearchModel
    @State private var shown: Picture?

    /// Keeps its own list, a new search must not change it while it is shown.
    struct Picture: Identifiable { let id: Int, results: [SearchResult] }

    private var hasNothing: Bool { model.results.isEmpty && (model.response?.answers.isEmpty ?? true) && (model.response?.infoboxes.isEmpty ?? true) }

    var body: some View {
        content.onChange(of: model.results.isEmpty) { if model.results.isEmpty { shown = nil } }
    }

    @ViewBuilder private var content: some View {
        if let error = model.error {
            ContentUnavailableView("This Search Does Not Work", systemImage: "exclamationmark.magnifyingglass", description: Text(error))
        } else if hasNothing {
            if model.isSearching { ProgressView("Searching…") } else { nothing }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let response = model.response {
                        // DuckDuckGo often answers with the text that is in the infobox as well
                        let answers = response.answers.filter { answer in !response.infoboxes.contains { $0.content.hasPrefix(answer.answer.prefix(60)) } }
                        ForEach(Array(answers.enumerated()), id: \.offset) { AnswerCard(answer: $1) }
                        ForEach(Array(response.infoboxes.enumerated()), id: \.offset) { InfoboxCard(box: $1) }
                    }
                    ResultMap(results: model.results)
                    list
                    footer
                }
                .padding(20)
                .frame(maxWidth: model.searched?.category == "images" ? .infinity : 820, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .id(model.searched?.text)
            .sheet(item: $shown) { PictureView(results: $0.results, index: $0.id) }
        }
    }

    @ViewBuilder private var nothing: some View {
        if let page = model.response?.redirect {
            ContentUnavailableView {
                Label("Search on Another Website", systemImage: "arrow.up.forward.app")
            } description: {
                Text("“\(model.searched?.text ?? "")” opens in your browser.")
            } actions: { Button("Open in Browser") { Service.open(URL(string: page)) } }
        } else if model.response?.noEngineFits == true, model.searched?.timeRange != nil {
            ContentUnavailableView {
                Label("No Search Engine for This Time", systemImage: "clock.badge.questionmark")
            } description: {
                Text("None of the active search engines in “\(Category.title(model.searched?.category ?? ""))” can filter by time.")
            } actions: { Button("Search Any Time") { model.timeRange = nil } }
        } else { noResults }
    }

    private var noResults: some View {
        ContentUnavailableView {
            Label("No Results", systemImage: "magnifyingglass")
        } description: {
            Text("No search engine has found anything for “\(model.searched?.text ?? "")”.")
            Failures(engines: model.failures)
        } actions: { Button("Search Again") { model.reload() } }
    }

    @ViewBuilder private var list: some View {
        let pictures = model.results.filter(\.isPicture)
        if !pictures.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 16) {
                ForEach(Array(pictures.enumerated()), id: \.offset) { index, result in
                    Button { shown = Picture(id: index, results: pictures) } label: { PictureTile(result: result) }.buttonStyle(.plain).contextMenu { LinkMenu(address: result.url) }
                }
            }
        }
        LazyVStack(alignment: .leading, spacing: 20) {
            ForEach(Array(model.results.enumerated()).filter { !$1.isPicture }, id: \.offset) { ResultRow(result: $1, words: model.searched?.text ?? "") }
        }
    }

    @ViewBuilder private var footer: some View {
        if model.next != nil || model.isSearching {
            Button { model.more() } label: {
                if model.isSearching { ProgressView().controlSize(.small) } else { Text("More Results") }
            }
            .controlSize(.large).disabled(model.isSearching).frame(maxWidth: .infinity)
        }
        if let words = model.response?.suggestions, !words.isEmpty {
            Text("Related searches").font(.headline)
            FlowingButtons(titles: Array(words.prefix(12))) { word in
                model.text = word
                model.submit()
            }
        }
        Failures(engines: model.failures)
    }
}

private struct FlowingButtons: View {
    let titles: [String], action: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(titles, id: \.self) { title in Button { action(title) } label: { Label(title, systemImage: "magnifyingglass").lineLimit(1) }.buttonStyle(.link) }
        }
    }
}

private struct Failures: View {
    let engines: [String: String]

    var body: some View {
        if !engines.isEmpty {
            Label("Not available right now: " + engines.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value))" }.joined(separator: ", "), systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// Where the results of the category "map" are
private struct ResultMap: View {
    let results: [SearchResult]

    var body: some View {
        let places = results.compactMap { result in
            result.extra["latitude"]?.double.flatMap { lat in result.extra["longitude"]?.double.map { (result.title, CLLocationCoordinate2D(latitude: lat, longitude: $0)) } }
        }
        if !places.isEmpty {
            Map { ForEach(Array(places.enumerated()), id: \.offset) { Marker($1.0, coordinate: $1.1) } }
                .frame(height: 320).clipShape(.rect(cornerRadius: 12))
        }
    }
}
