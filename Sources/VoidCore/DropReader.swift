import AppKit
import ImageIO

/// Turns what a browser puts on the drag pasteboard into a `DropPayload`.
public enum DropReader {
    public static let archiveType = NSPasteboard.PasteboardType("com.apple.webarchive")
    static let webArchive = archiveType
    static let urlName = NSPasteboard.PasteboardType("public.url-name")
    static let chromiumSource = NSPasteboard.PasteboardType("org.chromium.source-url")

    /// Types that mean "a photo, link or tab is being dragged". Selected text has none of them.
    public static func looksLikeMedia(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        let media: Set<String> = [
            "public.url", "public.tiff", "public.png", "public.jpeg", "com.compuserve.gif",
            "com.apple.pasteboard.promised-file-url", "com.apple.pasteboard.promised-file-content-type",
            "com.apple.NSFilePromiseItemMetaData", "Apple files promise pasteboard type",
        ]
        return types.contains { media.contains($0.rawValue) }
    }

    /// Whether an app is one of these browsers, or a website that one of them runs as an app of its own.
    /// Chrome and its relatives name those "com.google.Chrome.app.…", Safari "com.apple.Safari.WebApp.…".
    public static func isBrowser(_ id: String, among browsers: Set<String>) -> Bool {
        browsers.contains(id) || browsers.contains { id.hasPrefix($0 + ".app.") || id.hasPrefix($0 + ".WebApp.") }
    }

    /// `firstAddress` is the first address seen on the pasteboard as this drag began, if any.
    public static func read(_ pasteboard: NSPasteboard, firstAddress: String? = nil) -> DropPayload {
        var html = pasteboard.string(forType: .html)
        var page = pasteboard.string(forType: chromiumSource).flatMap { HTMLScan.webURL($0, base: nil) }

        // Safari describes the drag as a web archive, which also names the page it came from.
        if let data = pasteboard.data(forType: webArchive),
           let archive = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let main = archive["WebMainResource"] as? [String: Any] {
            if html == nil, let body = main["WebResourceData"] as? Data { html = String(data: body, encoding: .utf8) }
            if page == nil, let address = main["WebResourceURL"] as? String { page = HTMLScan.webURL(address, base: nil) }
        }

        let address = pasteboard.string(forType: .URL) ?? pasteboard.string(forType: .string)
        if let link = replacedLink(firstAddress: firstAddress, address: address) { return DropPayload(link: link) }
        return read(html: html, address: address, name: pasteboard.string(forType: urlName), page: page)
    }

    /// Once a photo has been dragged, Safari's engine hands over that same photo for every later link dragged in the tab.
    /// The right link is on the pasteboard for a few milliseconds before that happens. Photos never show an address that early,
    /// so a first address that differs from the final one is the link that was really picked up.
    static func replacedLink(firstAddress: String?, address: String?) -> URL? {
        guard let firstAddress, let address, let first = HTMLScan.webURL(firstAddress, base: nil),
              first != HTMLScan.webURL(address, base: nil) else { return nil }
        return first
    }

    public static func read(html: String?, address: String?, name: String?, page: URL?) -> DropPayload {
        var payload = DropPayload(page: page)
        payload.link = address.flatMap { HTMLScan.webURL($0, base: nil) }

        if let html {
            let scan = HTMLScan(html)
            if let image = scan.tags.first(where: { $0.name == "img" }) {
                let base = page ?? payload.link
                var offered = image["srcset"].map { HTMLScan.srcset($0, base: base) } ?? []
                if let src = image["src"].flatMap({ HTMLScan.webURL($0, base: base) }),
                   !offered.contains(where: { $0.url == src }) {
                    offered.append(OfferedImage(url: src))
                }
                payload.images = offered
                payload.inlinePicture = image["src"].flatMap(inlinePicture)
                payload.altText = image["alt"]
                if let href = scan.tags.first(where: { $0.name == "a" })?["href"], let url = HTMLScan.webURL(href, base: base) {
                    payload.link = url
                }
            }
        }

        // A photo that isn't inside a link reports its own address as the link.
        if let link = payload.link, payload.images.contains(where: { $0.url == link }) { payload.link = nil }

        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name, !name.isEmpty, HTMLScan.webURL(name, base: nil) == nil {
            if payload.images.isEmpty { payload.pageTitle = name } else if payload.altText == nil { payload.altText = name }
        }
        return payload
    }

    /// The picture inside a "data:image/png;base64,…" address. Tiny ones only hold the place of a photo that is still loading.
    static func inlinePicture(_ address: String) -> Data? {
        guard address.prefix(11).lowercased() == "data:image/", let comma = address.firstIndex(of: ",") else { return nil }
        let body = String(address[address.index(after: comma)...])
        guard let plain = body.removingPercentEncoding else { return nil }
        let isBase64 = address[..<comma].lowercased().hasSuffix(";base64")
        guard let data = isBase64 ? Data(base64Encoded: plain, options: .ignoreUnknownCharacters) : Data(plain.utf8),
              let source = CGImageSourceCreateWithData(data as CFData, nil), let size = Web.pixelSize(source),
              min(size.width, size.height) >= 32 else { return nil }
        return data
    }

    /// For the Services menu, where any text can arrive.
    public static func firstLink(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.matches(in: text, range: range).compactMap(\.url).first { $0.scheme == "https" || $0.scheme == "http" }
    }
}
