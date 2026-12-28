import SearSwiftXNGKit
import SwiftUI

extension SearchResult {
    var isPicture: Bool { template == "images.html" }
    var preview: String { extra["thumbnail_src"]?.string ?? (thumbnail.isEmpty ? imgSrc : thumbnail) }

    /// What only some kinds of results have, in the order to show it.
    var details: [(label: String, value: String)] {
        let text = { (key: String) in extra[key]?.string ?? "" }
        let list = { (key: String) in (extra[key]?.array ?? []).compactMap(\.string).prefix(8).joined(separator: ", ") }
        return [
            ("Price", text("price")), ("Version", text("version")), ("Maintainer", text("maintainer")), ("License", text("license_name")), ("Popularity", text("popularity")),
            ("Authors", list("authors")), ("Journal", text("journal")), ("DOI", text("doi")), ("Seeders", text("seed")), ("Leechers", text("leech")), ("Size", text("filesize")),
            ("Length", length), ("Author", author), ("Views", views), ("Tags", list("tags")),
        ].filter { !["", "N/A"].contains($0.1) }
    }

    var links: [(title: String, address: String)] {
        [("Magnet link", "magnetlink"), ("PDF", "pdf_url"), ("Homepage", "homepage"), ("Source code", "source_code_url")].compactMap { title, key in
            extra[key]?.string.flatMap { $0.isEmpty ? nil : (title, $0) }
        }
    }
}

struct ResultRow: View {
    let result: SearchResult, words: String

    private var place: String {
        guard let url = URL(string: result.url), let host = url.host() else { return result.url }
        return ([host] + url.pathComponents.filter { $0 != "/" }.prefix(3)).joined(separator: " › ")
    }
    private var facts: String {
        ((result.publishedDate.map { [$0.formatted(date: .abbreviated, time: .omitted)] } ?? []) + (result.metadata.isEmpty ? [] : [result.metadata]) + [result.engines.joined(separator: ", ")]).joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(place).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Button { Service.open(URL(string: result.url)) } label: { Text(result.title).font(.title3.weight(.medium)).multilineTextAlignment(.leading).lineLimit(2) }
                    .buttonStyle(.link).help(result.url).contextMenu { LinkMenu(address: result.url) }
                if !result.content.isEmpty { Text(highlighted(result.content)).lineLimit(4).textSelection(.enabled) }
                if !result.details.isEmpty {
                    Text(result.details.map { "\($0.label): \($0.value)" }.joined(separator: "   ")).font(.callout).lineLimit(3).textSelection(.enabled)
                }
                if !result.links.isEmpty {
                    HStack { ForEach(result.links, id: \.title) { link in Button(link.title) { Service.open(URL(string: link.address)) }.buttonStyle(.link).help(link.address) } }.font(.callout)
                }
                Text(facts).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if !result.preview.isEmpty { RemoteImage(address: result.preview, fills: true).frame(width: 132, height: 88).clipShape(.rect(cornerRadius: 8)).accessibilityHidden(true) }
        }
    }

    private func highlighted(_ content: String) -> AttributedString {
        var text = AttributedString(content)
        for word in Set(words.split(whereSeparator: \.isWhitespace)) where word.count > 1 && !"!:<\"".contains(word.first!) {
            var rest = text.startIndex
            while let range = text[rest...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
                text[range].inlinePresentationIntent = .stronglyEmphasized
                rest = range.upperBound
            }
        }
        return text
    }
}

struct LinkMenu: View {
    let address: String

    var body: some View {
        Button("Open") { Service.open(URL(string: address)) }
        Button("Copy Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(address, forType: .string)
        }
        if let url = URL(string: address) { ShareLink(item: url) }
    }
}

struct PictureTile: View {
    let result: SearchResult

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            RemoteImage(address: result.preview, fills: true).frame(height: 130).frame(maxWidth: .infinity).clipShape(.rect(cornerRadius: 10))
            Text(result.title).font(.callout).lineLimit(1)
            Text(URL(string: result.url)?.host() ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .contentShape(.rect).accessibilityElement(children: .ignore).accessibilityLabel(result.title)
    }
}

/// One picture large, with the arrow keys to go through all of them.
struct PictureView: View {
    let results: [SearchResult]
    @State var index: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let result = results[index]
        VStack(spacing: 14) {
            RemoteImage(address: result.imgSrc.isEmpty ? result.preview : result.imgSrc, placeholder: result.preview, fills: false).frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 4) {
                Text(result.title).font(.headline).lineLimit(2)
                Text((["resolution", "img_format", "filesize", "source"].compactMap { result.extra[$0]?.string }.filter { !$0.isEmpty } + (result.author.isEmpty ? [] : [result.author]) + [result.engines.joined(separator: ", ")]).joined(separator: " · "))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            HStack {
                Button("Previous", systemImage: "chevron.left") { index -= 1 }.keyboardShortcut(.leftArrow, modifiers: []).disabled(index == 0)
                Button("Next", systemImage: "chevron.right") { index += 1 }.keyboardShortcut(.rightArrow, modifiers: []).disabled(index == results.count - 1)
                Spacer()
                Button("Open Picture") { Service.open(URL(string: result.imgSrc)) }.disabled(result.imgSrc.isEmpty)
                Button("Open Page") { Service.open(URL(string: result.url)) }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .labelStyle(.iconOnly)
        }
        .padding(20).frame(width: 820, height: 640)
    }
}

/// A picture from the internet. Unlike AsyncImage it also draws SVG and has a size limit.
struct RemoteImage: View {
    let address: String
    var placeholder: String?
    let fills: Bool
    @State private var image: NSImage?
    @State private var failed = false
    private static let cache: NSCache<NSString, NSImage> = { let cache = NSCache<NSString, NSImage>(); cache.countLimit = 300; return cache }()

    /// Most icons are black, dark mode would hide them.
    private var isIcon: Bool { address.lowercased().hasSuffix(".svg") }

    var body: some View {
        ZStack {
            if let image {
                if fills, !isIcon {
                    Color.clear.overlay { Image(nsImage: image).resizable().scaledToFill() }.clipped()
                } else {
                    Image(nsImage: image).resizable().scaledToFit().padding(isIcon ? 16 : 0).frame(maxWidth: .infinity, maxHeight: .infinity).background(isIcon ? Color.white : .clear)
                }
            } else {
                Rectangle().fill(.quaternary)
                if failed { Image(systemName: "photo").foregroundStyle(.secondary) }
            }
        }
        .task(id: address) {
            (image, failed) = (nil, false)
            for source in [placeholder, address].compactMap(\.self) where !source.isEmpty {
                if let new = await Self.load(source) { image = new }
                if Task.isCancelled { return }
            }
            failed = image == nil
        }
    }

    private static func load(_ address: String) async -> NSImage? {
        if let known = cache.object(forKey: address as NSString) { return known }
        guard let data = try? await SearXNG.image(address), let image = NSImage(data: data), image.isValid else { return nil }
        cache.setObject(image, forKey: address as NSString)
        return image
    }
}

struct AnswerCard: View {
    let answer: Answer

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text(answer.answer).font(.title3).textSelection(.enabled)
                if let now = answer.extra["current"] {
                    Text([("feels_like", "Feels like"), ("wind", "Wind"), ("humidity", "Humidity"), ("pressure", "Pressure")].compactMap { key, label in now[key].string.flatMap { $0.isEmpty ? nil : "\(label) \($0)" } }.joined(separator: "   "))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal) {
                        HStack(spacing: 18) {
                            ForEach(Array((answer.extra["forecasts"]?.array ?? []).enumerated()), id: \.offset) { _, hour in
                                VStack(spacing: 2) {
                                    Text(hour["title"].string ?? "").font(.caption).foregroundStyle(.secondary)
                                    Text(hour["temperature"].string ?? "").font(.headline)
                                    Text(hour["condition"].string ?? "").font(.caption)
                                }
                            }
                        }
                        .padding(.bottom, 10)
                    }
                }
                if !answer.url.isEmpty { Button(URL(string: answer.url)?.host() ?? answer.url) { Service.open(URL(string: answer.url)) }.buttonStyle(.link).font(.callout) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
    }
}

struct InfoboxCard: View {
    let box: Infobox
    @State private var isOpen = false

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(box.title).font(.title2.bold())
                        if !box.content.isEmpty { Text(box.content).lineLimit(isOpen ? nil : 5).textSelection(.enabled) }
                    }
                    Spacer(minLength: 0)
                    if !box.imgSrc.isEmpty { RemoteImage(address: box.imgSrc, fills: false).frame(width: 130, height: 130).accessibilityHidden(true) }
                }
                if !box.attributes.isEmpty {
                    DisclosureGroup("Facts", isExpanded: $isOpen) {
                        Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 5) {
                            ForEach(Array(box.attributes.enumerated()), id: \.offset) { _, fact in GridRow { Text(fact.label).foregroundStyle(.secondary); Text(fact.value).textSelection(.enabled) } }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                    }
                }
                HStack(spacing: 14) { ForEach(Array(box.urls.prefix(6).enumerated()), id: \.offset) { _, link in Button(link.title) { Service.open(URL(string: link.url)) }.buttonStyle(.link).help(link.url) } }.lineLimit(1)
            }
            .padding(6)
        }
    }
}
