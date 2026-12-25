import Foundation

/// A public post on Threads. The page holds the post as JSON, next to replies and suggestions that have media of their own.
struct ThreadsPost: Sendable {
    struct Item: Sendable {
        /// The video's address, or nil for a photo.
        var video: URL?
        /// Every size of the photo, or of the video's cover.
        var pictures: [OfferedImage]
        var width: Int?
        var height: Int?

        /// All sizes of a picture share a file name; only the rest of the address differs.
        func shows(_ picture: URL) -> Bool { pictures.contains { $0.url.lastPathComponent == picture.lastPathComponent } }
    }

    let title: String?
    let items: [Item]

    /// Threads sends the post only to requests that say they are opening a page. Any other gets an empty shell.
    static let headers = ["Sec-Fetch-Mode": "navigate"]

    /// The post an address leads to: its code, and its page without "/media" and tracking.
    static func address(in url: URL) -> (code: String, page: URL)? {
        guard let host = url.host()?.lowercased(),
              ["threads.com", "www.threads.com", "threads.net", "www.threads.net"].contains(host) else { return nil }
        let parts = url.path().split(separator: "/").map(String.init)
        guard let marker = parts.firstIndex(where: { $0 == "post" || $0 == "t" }), marker < 2, parts.indices.contains(marker + 1),
              let page = URL(string: "https://www.threads.com/" + parts[...(marker + 1)].joined(separator: "/")) else { return nil }
        return (parts[marker + 1], page)
    }

    /// Nil when the page doesn't show the post, which happens when it was deleted or is private.
    init?(html: String, code: String) {
        var match: [String: Any]?
        for script in html.components(separatedBy: "<script").dropFirst() where script.contains("\"\(code)\"") {
            guard let start = script.firstIndex(of: ">"), script[..<start].contains("application/json"),
                  let end = script.range(of: "</script>")?.lowerBound,
                  let json = try? JSONSerialization.jsonObject(with: Data(script[script.index(after: start)..<end].utf8)) else { continue }
            match = Self.find(code, in: json)
            if match != nil { break }
        }
        guard let post = match else { return nil }

        let caption = (post["caption"] as? [String: Any])?["text"] as? String
        let firstLine = caption?.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        title = firstLine ?? (post["user"] as? [String: Any])?["username"] as? String

        // A post with nothing of its own may be sharing something: an Instagram reel, or another post.
        let extras = post["text_post_app_info"] as? [String: Any]
        let shared = [extras?["linked_inline_media"], (extras?["share_info"] as? [String: Any])?["quoted_post"]]
        items = ([post] + shared.compactMap { $0 as? [String: Any] }).lazy.map(Self.items).first { !$0.isEmpty } ?? []
    }

    private static func find(_ code: String, in value: Any) -> [String: Any]? {
        if let object = value as? [String: Any] {
            if object["code"] as? String == code, object["image_versions2"] != nil { return object }
            for child in object.values { if let found = find(code, in: child) { return found } }
        } else if let list = value as? [Any] {
            for child in list { if let found = find(code, in: child) { return found } }
        }
        return nil
    }

    private static func items(_ post: [String: Any]) -> [Item] {
        if let slides = post["carousel_media"] as? [[String: Any]], !slides.isEmpty { return slides.compactMap(item) }
        return item(post).map { [$0] } ?? []
    }

    private static func item(_ media: [String: Any]) -> Item? {
        func area(_ file: [String: Any]) -> Int { (file["width"] as? Int ?? 0) * (file["height"] as? Int ?? 0) }
        func address(_ file: [String: Any]) -> URL? { (file["url"] as? String).flatMap { HTMLScan.webURL($0, base: nil) } }

        let video = (media["video_versions"] as? [[String: Any]] ?? []).filter { address($0) != nil }.max { area($0) < area($1) }
        let pictures = ((media["image_versions2"] as? [String: Any])?["candidates"] as? [[String: Any]] ?? []).compactMap { file in
            address(file).map { OfferedImage(url: $0, declaredWidth: file["width"] as? Int) }
        }
        guard video != nil || !pictures.isEmpty else { return nil }
        return Item(video: video.flatMap(address), pictures: pictures,
                    width: video?["width"] as? Int, height: video?["height"] as? Int)
    }
}
