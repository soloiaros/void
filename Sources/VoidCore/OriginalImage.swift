import Foundation

/// Addresses that are known to be video pages, where a dropped thumbnail means "this video".
public enum VideoPages {
    private static let patterns = [
        #"^(www\.|m\.|music\.)?youtube\.com/(watch|shorts/|live/)"#, #"^youtu\.be/."#,
        #"^(www\.|player\.)?vimeo\.com/(video/)?\d+"#, #"^(www\.|m\.)?tiktok\.com/.+/video/\d+"#,
        #"^(www\.)?dailymotion\.com/video/"#, #"^(www\.)?twitch\.tv/(videos/|[^/]+/clip/)"#,
        #"^clips\.twitch\.tv/."#, #"^(www\.|mobile\.)?(x|twitter)\.com/[^/]+/status/\d+/video/"#,
        // On someone's profile a reel is /name/reel/code. Without a code it is only the list of their reels.
        #"^(www\.)?instagram\.com/([^/]+/)?(reel|reels|tv)/(?!audio/)[^/]"#,
        #"^(www\.|m\.)?facebook\.com/(watch|reel/|[^/]+/videos/|share/[vr]/)"#, #"^fb\.watch/."#,
        #"^(www\.)?streamable\.com/."#,
    ]

    public static func matches(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        let address = host + url.path()
        return patterns.contains { address.range(of: $0, options: .regularExpression) != nil }
    }
}

/// Rewrites a resized image address into the addresses where the full-size file is likely to be.
/// Every guess is checked before use, so a wrong rule costs one request and nothing else.
public enum OriginalImage {
    public static func guesses(for url: URL) -> [URL] {
        var out: [URL] = []
        func add(_ guess: URL?) {
            if let guess, guess != url, !out.contains(guess) { out.append(guess) }
        }

        if let inner = unwrapProxy(url) {
            guesses(for: inner).forEach { add($0) }
            add(inner)
        }
        siteRules(url).forEach { add($0) }
        add(strippingSizeSuffix(url))
        add(strippingSizeQuery(url))
        return out
    }

    private static func siteRules(_ url: URL) -> [URL] {
        guard let host = url.host()?.lowercased() else { return [] }
        let text = url.absoluteString

        if host == "pbs.twimg.com", url.path().hasPrefix("/media/") {
            return [settingQuery(url, "name", "orig")].compactMap { $0 }
        }
        if host.hasSuffix("pinimg.com") {
            guard let full = replace(text, #"pinimg\.com/[^/]+/"#, "pinimg.com/originals/") else { return [] }
            // Pinterest previews are always .jpg even when the original is not.
            return ["jpg", "png", "gif", "webp"].compactMap { replace(full, #"\.\w+$"#, ".\($0)") ?? full }
                .compactMap(URL.init(string:))
        }
        if host.hasSuffix("googleusercontent.com") || host.hasSuffix("ggpht.com") {
            return parsed(replace(text, #"=[swh]\d+[^/?]*$"#, "=s0") ?? replace(text, #"/[swh]\d+(-[^/]*)?/(?=[^/]+$)"#, "/s0/"))
        }
        if host == "upload.wikimedia.org" || host == "thumb.wikimedia.org" {
            return parsed(replace(text, #"^https?://[^/]+/(.+?)/thumb/(.+)/[^/]+$"#, "https://upload.wikimedia.org/$1/$2"))
        }
        if host == "preview.redd.it" {
            return parsed(replace(text, #"^https?://preview\.redd\.it/([^?]+).*$"#, "https://i.redd.it/$1"))
        }
        if host == "i.ytimg.com" || host == "img.youtube.com" {
            return parsed(replace(text, #"/(vi|vi_webp)/([^/]+)/.*$"#, "/$1/$2/maxresdefault.jpg"))
        }
        if host == "i.imgur.com" {
            return parsed(replace(text, #"/(\w{7})[sbtmlh]\.(\w+)$"#, "/$1.$2"))
        }
        if host.hasSuffix("artstation.com") {
            return ["4k", "large"].flatMap { size in
                parsed(replace(text, #"/(4k|large|medium|small|smaller_square|small_square)/"#, "/\(size)/"))
            }
        }
        if host.hasSuffix("behance.net") {
            return parsed(replace(text, #"/project_modules/[^/]+/"#, "/project_modules/source/"))
        }
        // Mastodon runs on thousands of sites, so it is known by its folders rather than its name.
        if url.path().contains("/media_attachments/files/") {
            return parsed(replace(text, #"/small/(?=[^/]+$)"#, "/original/"))
        }
        if host == "cdn.bsky.app" {
            return parsed(replace(text, #"/img/feed_thumbnail/"#, "/img/feed_fullsize/"))
        }
        // Amazon's shops and IMDb: "photo._V1_SX300.jpg"
        if host.hasSuffix("media-amazon.com") || host.hasSuffix("ssl-images-amazon.com") {
            return parsed(replace(text, #"\._[^/]*(?=\.\w+$)"#, ""))
        }
        // Medium names every picture "1*something.png", whatever comes before it.
        if host == "medium.com" || host.hasSuffix(".medium.com") {
            return parsed(replace(text, #"^https?://[^/]+/.+/(?=\d\*[^/]+$)"#, "https://miro.medium.com/"))
        }
        // Substack puts the size between "fetch" and the picture's own address. Without one it sends the whole picture.
        if host == "substackcdn.com" {
            return parsed(replace(text, #"/image/fetch/.*?/(?=https?(%3A|:))"#, "/image/fetch/"))
        }
        if host == "static.wixstatic.com" {
            return parsed(replace(text, #"(/media/[^/]+)/v1/.*$"#, "$1"))
        }
        if host.hasSuffix(".bp.blogspot.com") {
            return parsed(replace(text, #"/[swh]\d+(-[^/]*)?/(?=[^/]+$)"#, "/s0/"))
        }
        if host == "res.cloudinary.com" {
            return parsed(replace(text, #"/upload/(?:[^/]*[_,][^/]*/)+(?=v\d+/)"#, "/upload/"))
        }
        return []
    }

    /// Image resizers that carry the real address inside their own.
    private static func unwrapProxy(_ url: URL) -> URL? {
        if url.path().hasSuffix("/_next/image") || url.path().hasSuffix("/_vercel/image"),
           let inner = queryValue(url, "url") {
            return HTMLScan.webURL(inner, base: url)
        }
        // WordPress's image service: "i0.wp.com/site.example/photo.png?resize=…"
        if let host = url.host()?.lowercased(), host.range(of: #"^i\d\.wp\.com$"#, options: .regularExpression) != nil {
            return HTMLScan.webURL("https:/" + url.path(), base: url)
        }
        if let range = url.absoluteString.range(of: #"/cdn-cgi/image/[^/]+/"#, options: .regularExpression) {
            let rest = String(url.absoluteString[range.upperBound...])
            return HTMLScan.webURL(rest.hasPrefix("http") ? rest : "/" + rest, base: url)
        }
        return nil
    }

    /// WordPress "photo-300x200.jpg" and Shopify "photo_300x.jpg".
    private static func strippingSizeSuffix(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let path = replace(parts.percentEncodedPath, #"(-\d{2,5}x\d{2,5}|_\d{2,5}x(\d{2,5})?(@\dx)?)(?=\.\w{3,4}$)"#, "")
        else { return nil }
        parts.percentEncodedPath = path
        return parts.url
    }

    private static let sizeKeys: Set<String> = [
        "w", "h", "width", "height", "size", "resize", "fit", "crop", "q", "quality", "dpr", "auto", "fm",
        "format", "ixlib", "ixid", "s", "strip", "zoom", "ssl", "cs", "rect", "imwidth", "impolicy",
    ]

    private static func strippingSizeQuery(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true), let items = parts.queryItems else { return nil }
        let resizing: Set<String> = ["w", "h", "width", "height", "size", "resize", "fit", "imwidth"]
        guard items.contains(where: { resizing.contains($0.name.lowercased()) }) else { return nil }
        let kept = items.filter { !sizeKeys.contains($0.name.lowercased()) }
        parts.queryItems = kept.isEmpty ? nil : kept
        return parts.url
    }

    private static func replace(_ text: String, _ pattern: String, _ template: String) -> String? {
        let out = text.replacingOccurrences(of: pattern, with: template, options: [.regularExpression, .caseInsensitive])
        return out == text ? nil : out
    }

    private static func parsed(_ text: String?) -> [URL] { text.flatMap(URL.init(string:)).map { [$0] } ?? [] }

    private static func queryValue(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems?.first { $0.name == name }?.value
    }

    private static func settingQuery(_ url: URL, _ name: String, _ value: String) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        parts.queryItems = (parts.queryItems ?? []).filter { $0.name != name } + [URLQueryItem(name: name, value: value)]
        return parts.url
    }
}
