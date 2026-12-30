import SearSwiftXNGKit
import SwiftUI
import SystemConfiguration
import WebKit

@main
struct SearSwiftXNGApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var service = Service.shared
    @State private var model = SearchModel()

    var body: some Scene {
        Window("SearSwiftXNG", id: "main") {
            SearchView(model: model).environment(service).frame(minWidth: 620, minHeight: 400)
        }
        .defaultSize(width: 1100, height: 780)
        .defaultLaunchBehavior(.presented)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open in Browser") { service.openInBrowser(model.webQuery) }.keyboardShortcut("b", modifiers: [.command, .shift]).disabled(service.url == nil)
                Button("Copy Server Address") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(service.url?.absoluteString ?? "", forType: .string)
                }.disabled(service.url == nil)
            }
            CommandGroup(before: .toolbar) {
                Button("Back") { model.go(-1) }.keyboardShortcut("[").disabled(!model.canGo(-1))
                Button("Forward") { model.go(1) }.keyboardShortcut("]").disabled(!model.canGo(1))
                Button("Search Again") { model.reload() }.keyboardShortcut("r").disabled(model.searched == nil)
                Button("Search Field") { model.wantsFocus = true }.keyboardShortcut("l")
                Divider()
            }
        }
        Window("Activity", id: "activity") {
            ActivityView(log: service.log).frame(minWidth: 460, minHeight: 260)
        }
        .defaultSize(width: 760, height: 520)
        .restorationBehavior(.disabled)
        .keyboardShortcut("a", modifiers: [.command, .option])
        Settings { SettingsView().environment(service) }
        MenuBarExtra {
            ActivityMenu(log: service.log)
        } label: {
            // not the plain magnifying glass, that is Spotlight
            Image(systemName: service.log.running == 0 ? "text.magnifyingglass" : "magnifyingglass.circle.fill")
                .accessibilityLabel(service.log.running == 0 ? "SearSwiftXNG" : "SearSwiftXNG, searching")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var activity: (any NSObjectProtocol)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // App Nap would make the server slow for browsers while the window is hidden.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Serving searches")
        Task {
            await Service.shared.importWebSettings()
            await Service.shared.start()
        }
    }

    /// The server keeps running for browsers, Quit ends it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The settings and the server for browsers and other programs.
@MainActor @Observable
final class Service {
    static let shared = Service()
    static let defaultPort = 8888

    private(set) var url: URL?
    private(set) var error: String?
    let log = ActivityLog()
    /// Also apply to browsers and programs that have not chosen anything else
    var settings = SearchSettings(UserDefaults.standard.dictionary(forKey: "settings") as? [String: String] ?? [:]) {
        didSet {
            UserDefaults.standard.set(settings.stored, forKey: "settings")
            server?.settings = settings
        }
    }
    @ObservationIgnored private var server: SearchServer?

    var port: Int { UserDefaults.standard.object(forKey: "port") as? Int ?? Self.defaultPort }
    /// Whether other devices may use the server.
    var network: Bool { UserDefaults.standard.bool(forKey: "network") }

    var networkAddress: String? {
        guard url != nil, network, let name = SCDynamicStoreCopyLocalHostName(nil) as String? else { return nil }
        return "http://\(name).local:\(port)/"
    }

    func start() async {
        server?.stop()
        server = nil
        url = nil
        error = nil
        do {
            let new = try await SearchServer.start(port: UInt16(clamping: port), network: network, activity: log.report)
            new.settings = settings
            server = new
            url = new.url
        } catch {
            self.error = "Port \(port) is probably used by another program. Searching in this window works without the server."
        }
    }

    func restart(port: Int, network: Bool) async {
        UserDefaults.standard.set(port, forKey: "port")
        UserDefaults.standard.set(network, forKey: "network")
        await start()
    }

    /// Up to version 1.1 the settings were cookies of the web view.
    func importWebSettings() async {
        guard UserDefaults.standard.dictionary(forKey: "settings") == nil else { return }
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies().filter { $0.domain == "127.0.0.1" }
        if !cookies.isEmpty { settings = SearchSettings(Dictionary(cookies.map { ($0.name, $0.value.removingPercentEncoding ?? $0.value) }) { $1 }) }
    }

    func openInBrowser(_ query: [URLQueryItem]) {
        guard let url else { return }
        let address = query.isEmpty ? url : url.appending(path: "search").appending(queryItems: query)
        // URLQueryItem leaves the plus sign as it is, but servers read it as a space
        Self.open(URL(string: address.absoluteString.replacing("+", with: "%2B")))
    }

    /// Addresses come from search engines, so only harmless kinds may open other apps.
    static func open(_ url: URL?) {
        if let url, ["http", "https", "mailto", "tel", "magnet"].contains(url.scheme?.lowercased()) { NSWorkspace.shared.open(url) }
    }
}
