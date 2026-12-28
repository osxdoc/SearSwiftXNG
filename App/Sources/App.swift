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
            CommandGroup(replacing: .appSettings) { SettingsButton().environment(service) }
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
        Window("Activity", id: "activity") {
            ActivityView(log: service.log, ownUserAgent: service.userAgent).frame(minWidth: 460, minHeight: 260)
        }
        .defaultSize(width: 760, height: 520)
        .keyboardShortcut("a", modifiers: [.command, .option])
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
        Task { await Service.shared.start() }
    }

    /// The server keeps running for browsers, Quit ends it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The running server and the web view that shows it.
@MainActor @Observable
final class Service: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandlerWithReply {
    static let shared = Service()
    static let defaultPort = 8888

    private(set) var url: URL?
    private(set) var error: String?
    /// Of the web view
    private(set) var userAgent: String?
    let log = ActivityLog()
    @ObservationIgnored private var server: SearchServer?
    @ObservationIgnored private(set) lazy var web: WKWebView = {
        // Scripts of the page can not reach the handler, it exists only in this world
        let config = WKWebViewConfiguration(), world = WKContentWorld.world(name: "app")
        config.userContentController.addUserScript(WKUserScript(source: Self.serverTab, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        config.userContentController.addScriptMessageHandler(self, contentWorld: world, name: "server")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        return view
    }()

    /// Server settings to apply when the page has saved the others
    @ObservationIgnored private var pending: (port: Int, network: Bool)?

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
            if userAgent == nil { userAgent = try? await web.evaluateJavaScript("navigator.userAgent") as? String }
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

    func showPreferences() { if let url { web.load(URLRequest(url: url.appending(path: "preferences"))) } }

    static func isValid(port: Int) -> Bool { (1024...65535).contains(port) }

    /// Adds the settings of the server to the Preferences page, only in this window. Browsers must not be able to change them.
    private static let serverTab = """
    (async () => {
      const form = document.querySelector('#main_preferences #search_form'), tabs = form?.querySelector('.tabs');
      if (!tabs || location.pathname !== '/preferences') return;
      const server = webkit.messageHandlers.server, now = await server.postMessage(null);
      tabs.insertAdjacentHTML('beforeend', `
        <input type="radio" name="maintab" id="tab-server"><label id="tab-label-server" for="tab-server" role="tab" aria-controls="tab-content-server">Server</label>
        <section id="tab-content-server" role="tabpanel" aria-hidden="false">
          <fieldset><legend id="pref_port">Port</legend><div class="value"><input type="text" inputmode="numeric" id="server-port" aria-labelledby="pref_port" aria-describedby="server-port-help"></div>
            <div class="description" id="server-port-help">The server is running at <span id="server-url"></span>. Use a port from 1024 to 65535.</div></fieldset>
          <fieldset><legend id="pref_network">Allow access from other devices</legend><div class="value"><input type="checkbox" id="server-network" class="checkbox-onoff" aria-labelledby="pref_network"></div>
            <div class="description">Everyone in your network can then search through this Mac. There is no password, so leave this off in networks you do not trust.<span id="server-address"></span></div></fieldset>
          <p class="small_font">Port and access are stored in the app, not in cookies, and only this window shows them. Saving a change restarts the server.</p>
        </section>`);
      const port = document.getElementById('server-port'), network = document.getElementById('server-network');
      port.value = now.port; network.checked = now.network;
      document.getElementById('server-url').textContent = location.origin;
      if (now.address) document.getElementById('server-address').textContent = ' Other devices reach it at ' + now.address;
      form.addEventListener('submit', event => {
        const value = Number(port.value);
        if (!Number.isInteger(value) || value < 1024 || value > 65535) {
          event.preventDefault();
          document.getElementById('tab-server').checked = true;
          port.focus();
        } else if (value !== now.port || network.checked !== now.network) {
          server.postMessage({port: value, network: network.checked});
        }
      });
    })();
    """

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard message.frameInfo.isMainFrame, isOurs(message.frameInfo.request.url) else { return (nil, "not allowed") }
        if let new = message.body as? [String: Any], let port = new["port"] as? Int, let network = new["network"] as? Bool, Self.isValid(port: port) { pending = (port, network) }
        return (["port": port, "network": network, "address": networkAddress ?? ""] as [String: Any], nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let new = pending else { return }
        pending = nil
        Task { await restart(port: new.port, network: new.network) }
    }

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

/// All settings are on the Preferences page.
private struct SettingsButton: View {
    @Environment(Service.self) private var service
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") {
            openWindow(id: "main")
            service.showPreferences()
        }.keyboardShortcut(",")
    }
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
                PortForm()
            }
        } else if service.url == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            WebView(view: service.web)
        }
    }

    /// Without a server there is no Preferences page
    private struct PortForm: View {
        @Environment(Service.self) private var service
        @State private var port = Service.shared.port

        var body: some View {
            HStack {
                TextField("Port", value: $port, format: .number.grouping(.never)).frame(width: 80)
                Button("Try Again") { Task { await service.restart(port: port, network: service.network) } }
                    .keyboardShortcut(.defaultAction).disabled(!Service.isValid(port: port))
            }
        }
    }

    private struct WebView: NSViewRepresentable {
        let view: WKWebView
        func makeNSView(context: Context) -> WKWebView { view }
        func updateNSView(_ view: WKWebView, context: Context) {}
    }
}
