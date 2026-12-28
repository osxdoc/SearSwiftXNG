import SearSwiftXNGKit
import SwiftUI
import Synchronization

/// The last searches, only in memory. Quitting the app deletes them.
@MainActor @Observable
final class ActivityLog {
    static let limit = 100

    /// Newest first
    private(set) var searches: [SearchActivity] = []
    /// Off after every launch. While it is off, the words that other devices search for are not even kept.
    var showsOthers = false
    var running: Int { searches.count { $0.finished == nil } }

    /// Can be called from anywhere, the order is kept.
    @ObservationIgnored let report: @Sendable (SearchActivity) -> Void

    init() {
        // many searches at once must not redraw the window for every single step
        let waiting = Waiting(), (signal, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        report = { search in
            waiting.list.withLock { $0.append(search) }
            continuation.yield()
        }
        Task { [weak self] in
            for await _ in signal {
                let new = waiting.list.withLock { list in defer { list = [] }; return list }
                for search in new { self?.add(search) }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private final class Waiting: Sendable { let list = Mutex<[SearchActivity]>([]) }

    func add(_ search: SearchActivity) {
        var search = search
        if !search.isLocal, !showsOthers { search.query = "" }
        if let i = searches.firstIndex(where: { $0.id == search.id }) {
            searches[i] = search
        } else if search.engines.isEmpty, search.finished == nil {
            // an update of a search that was cleared must not bring it back
            searches.insert(search, at: 0)
            if searches.count > Self.limit { searches.removeLast() }
        }
    }

    func clear() { searches.removeAll { $0.finished != nil } }
}

struct ActivityView: View {
    @Bindable var log: ActivityLog
    /// How the app's own window introduces itself
    let ownUserAgent: String?

    var body: some View {
        List(log.searches) { SearchRow(search: $0, ownUserAgent: ownUserAgent) }
            .overlay {
                if log.searches.isEmpty {
                    ContentUnavailableView("No Searches Yet", systemImage: "magnifyingglass", description: Text("Searches from this window, browsers and the API appear here while they run."))
                }
            }
            .toolbar {
                Toggle("Show Words from Other Devices", isOn: $log.showsOthers)
                    .toggleStyle(.checkbox)
                    .help("Keeps the words that other devices search for from now on. Tell the people who use this server.")
                Button("Clear", systemImage: "trash") { log.clear() }.disabled(log.searches.isEmpty)
            }
            .safeAreaInset(edge: .bottom) {
                Text("The last \(ActivityLog.limit) searches, only in memory. Quitting the app deletes them.")
                    .font(.callout).foregroundStyle(.secondary).padding(8).frame(maxWidth: .infinity).background(.bar)
            }
    }
}

private struct SearchRow: View {
    let search: SearchActivity
    let ownUserAgent: String?

    // shortcut: a web view of another app on this Mac looks the same, tell them apart if that ever matters
    private var isOwnWindow: Bool { search.isLocal && search.userAgent == ownUserAgent }
    private var source: String { isOwnWindow ? "App window" : "\(search.program), \(search.isLocal ? "this Mac" : search.client)" }
    private var kind: String { search.format == "html" ? "Web page" : "API (\(search.format.uppercased()))" }
    /// No search engine was asked, the answers of an earlier search were still there
    private var isFromMemory: Bool { !search.engines.isEmpty && search.engines.allSatisfy { if case .answered(_, cached: true) = $0.state { true } else { false } } }
    private var details: String {
        ([source, kind] + (search.categories.isEmpty ? [] : [search.categories.joined(separator: ", ")]) + (search.page > 1 ? ["page \(search.page)"] : []) + (isFromMemory ? ["answered from memory"] : [])).joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if search.finished == nil {
                    ProgressView().controlSize(.small).accessibilityLabel("Running")
                } else {
                    Image(systemName: "checkmark.circle").foregroundStyle(.secondary).accessibilityLabel("Finished")
                }
            }.frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    if search.query.isEmpty { Text("Words hidden").italic().foregroundStyle(.secondary) } else { Text(search.query).fontWeight(.medium).lineLimit(2) }
                    Spacer()
                    if let finished = search.finished { Text("\(finished.timeIntervalSince(search.started), format: .number.precision(.fractionLength(1))) s").monospacedDigit() }
                    Text(search.started, format: .dateTime.hour().minute().second()).monospacedDigit()
                }
                Text(details).foregroundStyle(.secondary)
                if !search.engines.isEmpty { engines.font(.callout).foregroundStyle(.secondary) }
            }
            .textSelection(.enabled)
        }
        .padding(.vertical, 4)
    }

    private var engines: Text {
        search.engines.enumerated().reduce(Text("")) { text, item in
            let state = switch item.element.state {
            case .asking: Text("\(Image(systemName: "ellipsis")) \(item.element.name)")
            case .answered(let results, let cached): Text("\(Image(systemName: "checkmark")) \(item.element.name) \(results)\(cached && !isFromMemory ? " (from memory)" : "")")
            case .failed(let reason): Text("\(Image(systemName: "exclamationmark.triangle")) \(item.element.name): \(reason)").foregroundStyle(.orange)
            }
            return item.offset == 0 ? state : Text("\(text)    \(state)")
        }
    }
}

/// The menu behind the icon in the menu bar.
struct ActivityMenu: View {
    let log: ActivityLog
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(log.running == 0 ? "No search is running" : "Searches running: \(log.running)")
        Divider()
        Button("Show Activity") { show("activity") }
        Button("Open SearSwiftXNG") { show("main") }
        Divider()
        Button("Quit SearSwiftXNG") { NSApp.terminate(nil) }
    }

    private func show(_ window: String) {
        openWindow(id: window)
        NSApp.activate()
    }
}
