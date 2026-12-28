import SearSwiftXNGKit
import SwiftUI
import SystemConfiguration
import WebKit

@main
struct SearSwiftXNGApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var service = Service.shared

    var body: some Scene {
        Window("SearSwiftXNG", id: "main") {
            ContentView().environment(service).frame(minWidth: 480, minHeight: 400)
        }
        .defaultSize(width: 1400, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open in Browser") { if let url = service.url { NSWorkspace.shared.open(url) } }.keyboardShortcut("b", modifiers: [.command, .shift]).disabled(service.url == nil)
                Button("Copy Server Address") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(service.url?.absoluteString ?? "", forType: .string)
                }.disabled(service.url == nil)
            }
            CommandGroup(before: .toolbar) {
                Button("Back") { service.web.goBack() }.keyboardShortcut("[")
                Button("Forward") { service.web.goForward() }.keyboardShortcut("]")
                Button("Reload Page") { service.web.reload() }.keyboardShortcut("r")
                Button("Search Page") { service.showStartPage() }.keyboardShortcut("l")
                Divider()
            }
        }
        Settings { SettingsView().environment(service) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var activity: (any NSObjectProtocol)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // App Nap would make the server slow for browsers while the window is hidden.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Serving searches")
        Task { await Service.shared.start() }
    }

    /// The server keeps running for browsers, Quit ends it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The running server and the web view that shows it.
@MainActor @Observable
final class Service: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    static let shared = Service()
    static let defaultPort = 8888

    private(set) var url: URL?
    private(set) var error: String?
    @ObservationIgnored private var server: SearchServer?
    @ObservationIgnored private(set) lazy var web: WKWebView = {
        let view = WKWebView()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        return view
    }()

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
            let new = try await SearchServer.start(port: UInt16(clamping: port), network: network)
            server = new
            url = new.url
            showStartPage()
        } catch {
            self.error = "The server could not open port \(port). Another program, maybe another SearXNG, is probably using it.\n\n\(error.localizedDescription)"
        }
    }

    func restart(port: Int, network: Bool) async {
        UserDefaults.standard.set(port, forKey: "port")
        UserDefaults.standard.set(network, forKey: "network")
        await start()
    }

    func showStartPage() { if let url { web.load(URLRequest(url: url)) } }

    private func isOurs(_ target: URL?) -> Bool { target?.host() == url?.host() && target?.port == url?.port }

    private func openExternally(_ url: URL?) {
        // mailto, tel and magnet links are for other apps, everything else must not leave the web view
        if let url, ["http", "https", "mailto", "tel", "magnet"].contains(url.scheme) { NSWorkspace.shared.open(url) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        // embedded players load in frames of the page
        if let frame = action.targetFrame, !frame.isMainFrame { return .allow }
        if isOurs(action.request.url), action.targetFrame != nil { return .allow }
        openExternally(action.request.url)
        return .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        // the CSV export
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        return response.canShowMIMEType && !disposition.hasPrefix("attachment") ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        guard await panel.begin() == .OK, let url = panel.url else { return nil }
        // the user has agreed to replace the file, but WebKit refuses to
        try? FileManager.default.removeItem(at: url)
        return url
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        if (error as? URLError)?.code != .cancelled { NSAlert(error: error).runModal() }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        openExternally(action.request.url)
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
}

private struct ContentView: View {
    @Environment(Service.self) private var service

    var body: some View {
        if let error = service.error {
            ContentUnavailableView {
                Label("Server not running", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error).textSelection(.enabled)
            } actions: {
                Button("Try Again") { Task { await service.start() } }
                SettingsLink { Text("Change Port…") }
            }
        } else if service.url == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            WebView(view: service.web)
        }
    }

    private struct WebView: NSViewRepresentable {
        let view: WKWebView
        func makeNSView(context: Context) -> WKWebView { view }
        func updateNSView(_ view: WKWebView, context: Context) {}
    }
}

private struct SettingsView: View {
    @Environment(Service.self) private var service
    @State private var port = Service.shared.port
    @State private var network = Service.shared.network

    var body: some View {
        Form {
            TextField("Port:", value: $port, format: .number.grouping(.never)).frame(width: 160)
            Toggle("Allow access from other devices", isOn: $network)
            Text("Everyone in your network can then search through this Mac. There is no password, so leave this off in networks you do not trust.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Apply") { Task { await service.restart(port: port, network: network) } }
                .keyboardShortcut(.defaultAction)
                .disabled(!(1024...65535).contains(port) || (port == service.port && network == service.network && service.error == nil))
            Group {
                if let url = service.url {
                    Text("Server is running at \(url.absoluteString)")
                    if let address = service.networkAddress { Text("Other devices: \(address)").textSelection(.enabled) }
                } else {
                    Text("Server is not running")
                }
            }
            .foregroundStyle(.secondary)
            Text("Search settings are on the Preferences page.").font(.callout).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 420)
    }
}
