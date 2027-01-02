import SearSwiftXNGKit
import SwiftUI

/// What the search window shows.
@MainActor @Observable
final class SearchModel {
    struct Search: Equatable { var text: String, category: String, timeRange: SearXNG.TimeRange? }

    var text = ""
    var category = "general"
    var timeRange: SearXNG.TimeRange?
    /// Set to move the cursor to the search field
    var wantsFocus = false
    private(set) var completions: [String] = []

    /// The search that the results belong to
    private(set) var searched: Search?
    private(set) var results: [SearchResult] = []
    /// Of the first page, for answers and suggestions
    private(set) var response: SearXNG.Response?
    private(set) var next: SearXNG.Query?
    private(set) var failures: [String: String] = [:]
    private(set) var isSearching = false
    private(set) var error: String?

    private var history: [Search] = []
    private var position = -1
    /// Counts searches. Older ones are not cancelled, the engines would look like they had failed.
    @ObservationIgnored private var current = 0
    @ObservationIgnored private var completing: Task<Void, Never>?
    private var service: Service { .shared }

    var webQuery: [URLQueryItem] {
        guard let searched else { return [] }
        return [.init(name: "q", value: searched.text), .init(name: "categories", value: searched.category)] + (searched.timeRange.map { [.init(name: "time_range", value: $0.rawValue)] } ?? [])
    }

    /// Searches for what is in the search field. Only this opens the page that a search with `!!` leads to, not going back or loading more.
    func submit(opensPage: Bool = true) {
        let search = Search(text: text.trimmingCharacters(in: .whitespacesAndNewlines), category: category, timeRange: timeRange)
        guard !search.text.isEmpty else { return }
        if history.indices.contains(position), history[position] == search { return run(search, opensPage: opensPage) }
        history = history.prefix(position + 1) + [search]
        position = history.count - 1
        run(search, opensPage: opensPage)
    }

    func canGo(_ step: Int) -> Bool { history.indices.contains(position + step) }

    func go(_ step: Int) {
        guard canGo(step) else { return }
        position += step
        let search = history[position]
        (text, category, timeRange) = (search.text, search.category, search.timeRange)
        run(search)
    }

    func reload() { if let searched { run(searched) } }

    /// Category or time range have changed.
    func update() {
        if let searched, searched.category != category || searched.timeRange != timeRange {
            text = searched.text
            submit(opensPage: false)
        }
    }

    private func run(_ search: Search, opensPage: Bool = false) {
        completing?.cancel()
        completions = []
        (searched, results, response, next, failures, error) = (search, [], nil, nil, [:], nil)
        ask(SearXNG.Query(search.text, categories: [search.category], language: service.settings.language, timeRange: search.timeRange, safeSearch: service.settings.safeSearch), opensPage: opensPage)
    }

    func more() { if let next, !isSearching { ask(next) } }

    private func ask(_ query: SearXNG.Query, opensPage: Bool = false) {
        current += 1
        let mine = current
        isSearching = true
        Task {
            do {
                let new = try await SearXNG.search(query, settings: service.settings, activity: service.log.report)
                guard mine == current else { return }
                // pages may repeat results
                let known = Set(results.map(\.url))
                results += query.page == 1 ? new.results : new.results.filter { !known.contains($0.url) }
                if query.page == 1 { response = new }
                (next, failures) = (new.next, new.unresponsiveEngines)
                if opensPage, let page = new.redirect { Service.open(URL(string: page)) }
            } catch {
                guard mine == current else { return }
                self.error = error.localizedDescription
            }
            isSearching = false
        }
    }

    /// Suggestions while typing. Waits for a pause, so that not every key is sent.
    func complete() {
        completing?.cancel()
        let typed = text
        // SearXNG's autocomplete_min: short fragments are not worth a request to the provider.
        guard typed.count >= 4, typed != searched?.text, !service.settings.autocomplete.isEmpty else { return completions = [] }
        completing = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let words = await SearXNG.suggestions(for: typed, settings: service.settings)
            if !Task.isCancelled { completions = Array(words.filter { $0 != typed }.prefix(8)) }
        }
    }
}
