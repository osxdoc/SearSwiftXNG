import SearSwiftXNGKit
import SwiftUI

/// All settings of the app. Browsers start with these and keep their own changes in cookies.
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Engines", systemImage: "magnifyingglass") { EngineSettings() }
            Tab("Extras", systemImage: "sparkles") { ExtraSettings() }
            Tab("Server", systemImage: "network") { ServerSettings() }
        }
        .frame(width: 560, height: 480)
    }
}

private struct GeneralSettings: View {
    @Environment(Service.self) private var service

    var body: some View {
        @Bindable var service = service
        Form {
            Section {
                Picker("Search language", selection: $service.settings.language) {
                    Text("Same as this Mac").tag("auto")
                    Text("All languages").tag("all")
                    Divider()
                    ForEach(SearXNG.languages) { Text($0.name).tag($0.id) }
                }
                Picker("SafeSearch", selection: $service.settings.safeSearch) {
                    Text("Off").tag(SearXNG.SafeSearch.off)
                    Text("Moderate").tag(SearXNG.SafeSearch.moderate)
                    Text("Strict").tag(SearXNG.SafeSearch.strict)
                }
                Picker("Suggestions while typing", selection: $service.settings.autocomplete) {
                    Text("Off").tag("")
                    Divider()
                    ForEach(SearchSettings.autocompleteServices, id: \.self) { Text($0).tag($0) }
                }
            } footer: {
                Text("The chosen service receives what you type before you press Return. Settings also apply to browsers and programs that use the server, unless they have their own.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}

private struct EngineSettings: View {
    @Environment(Service.self) private var service
    @State private var words = ""
    @State private var category = ""
    @State private var onlyActive = false

    private var engines: [SearXNG.EngineInfo] {
        SearXNG.engineList.filter { engine in
            (category.isEmpty || engine.categories.contains(category)) && (words.isEmpty || engine.name.localizedCaseInsensitiveContains(words) || engine.shortcut.caseInsensitiveCompare(words) == .orderedSame)
                && (!onlyActive || service.settings[engine: engine.name])
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        @Bindable var service = service
        VStack(spacing: 0) {
            HStack {
                TextField("Find an engine", text: $words).textFieldStyle(.roundedBorder)
                Picker("Category", selection: $category) {
                    Text("All categories").tag("")
                    ForEach(SearXNG.categories, id: \.self) { Text(Category.title($0)).tag($0) }
                }
                .labelsHidden().fixedSize()
                Toggle("Only active", isOn: $onlyActive).toggleStyle(.checkbox)
            }
            .padding(12)
            List(engines) { engine in
                Toggle(isOn: $service.settings[engine: engine.name]) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(engine.name)
                        Text("!\(engine.shortcut) · \(engine.categories.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small)
                .contextMenu { LinkMenu(address: engine.website) }
            }
            HStack {
                Text("\(SearXNG.engineList.count { service.settings[engine: $0.name] }) of \(SearXNG.engineList.count) engines are on. Any engine can be asked with its !shortcut.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Restore Defaults") {
                    let defaults = SearchSettings()
                    for engine in SearXNG.engineList { service.settings[engine: engine.name] = defaults[engine: engine.name] }
                }
            }
            .padding(12)
        }
    }
}

private struct ExtraSettings: View {
    @Environment(Service.self) private var service

    var body: some View {
        @Bindable var service = service
        Form {
            Section {
                ForEach(SearXNG.plugins) { plugin in
                    Toggle(isOn: $service.settings[plugin: plugin.id]) {
                        Text(plugin.name)
                        Text(plugin.description)
                    }
                }
            } footer: { Text("These work on this Mac, without asking a search engine.").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .formStyle(.grouped)
    }
}

private struct ServerSettings: View {
    @Environment(Service.self) private var service
    @State private var port = Service.shared.port
    @State private var network = Service.shared.network

    private var isValid: Bool { (1024...65535).contains(port) }
    private var isChanged: Bool { port != service.port || network != service.network || service.error != nil }

    var body: some View {
        Form {
            Section {
                LabeledContent("Status") {
                    if let url = service.url { Label("Running at \(url.absoluteString)", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else {
                        Label("Not running", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                if let error = service.error { Text(error).foregroundStyle(.secondary) }
                if let address = service.networkAddress { LabeledContent("For other devices") { Text(address).textSelection(.enabled) } }
            } footer: {
                Text("Browsers and programs on this Mac can search through the server while the app is running.").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                TextField("Port", value: $port, format: .number.grouping(.never))
                Toggle(isOn: $network) {
                    Text("Allow access from other devices")
                    Text("Everyone in your network can then search through this Mac. There is no password, so leave this off in networks you do not trust.")
                }
                HStack {
                    if !isValid { Text("Use a port from 1024 to 65535.").foregroundStyle(.red) }
                    Spacer()
                    Button("Apply and Restart Server") { Task { await service.restart(port: port, network: network) } }.disabled(!isValid || !isChanged)
                }
            }
        }
        .formStyle(.grouped)
    }
}
