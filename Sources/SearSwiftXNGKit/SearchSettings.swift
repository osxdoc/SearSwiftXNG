import Foundation

/// Settings for ``SearXNG`` and ``SearchServer``.
public struct SearchSettings: Sendable, Equatable {
    var preferences = Preferences()

    public init() {}
    init(preferences: Preferences) { self.preferences = preferences }

    /// Reads what `stored` has returned. Unknown names and values are ignored, so settings of older and newer versions work.
    public init(_ stored: [String: String]) { preferences.parse(stored) }

    /// For UserDefaults or a file
    public var stored: [String: String] { preferences.cookies }

    /// `auto`, `all`, or a code like `de` or `de-CH`
    public var language: String {
        get { preferences["language"] }
        set { preferences.parse(["language": newValue]) }
    }

    public var safeSearch: SearXNG.SafeSearch {
        get { Int(preferences["safesearch"]).flatMap(SearXNG.SafeSearch.init) ?? .off }
        set { preferences.parse(["safesearch": String(newValue.rawValue)]) }
    }

    /// One of `autocompleteServices`, or empty for no suggestions while typing
    public var autocomplete: String {
        get { preferences["autocomplete"] }
        set { preferences.parse(["autocomplete": newValue]) }
    }

    public static let autocompleteServices = Autocomplete.backends.map(\.name)

    /// Categories in which at least one engine is on
    public var categories: [String] { preferences.visibleCategories }

    /// Whether an engine is asked when its category is searched
    public subscript(engine name: String) -> Bool {
        get { preferences.engines.contains { $0.value && $0.key.hasPrefix(name + "__") } }
        set { preferences.set(engine: name, on: newValue) }
    }

    public subscript(plugin id: String) -> Bool {
        get { preferences.plugins[id] == true }
        set { preferences.set(plugin: id, on: newValue) }
    }
}
