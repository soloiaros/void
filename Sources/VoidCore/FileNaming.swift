import Foundation

public enum FileNaming {
    /// "https://www.pinterest.com/pin/1" -> "pinterest"
    public static func siteName(_ url: URL) -> String {
        guard let host = url.host()?.lowercased(), !host.isEmpty else { return "web" }
        if host == "youtu.be" { return "youtube" }
        // IP addresses and single-label hosts have no "site" part to pull out.
        if !host.contains(".") || host.allSatisfy({ $0.isNumber || $0 == "." }) || host.contains(":") { return host }
        var labels = host.split(separator: ".").map(String.init)
        labels.removeLast()
        let secondLevel: Set<String> = ["co", "com", "org", "net", "gov", "ac", "edu", "ne", "or"]
        if labels.count > 1, let last = labels.last, secondLevel.contains(last) { labels.removeLast() }
        let name = labels.last ?? host
        return pictureHosts[name] ?? name
    }

    /// Sites that keep their pictures at an address of another name. It is all there is to go by when a photo comes without its page.
    private static let pictureHosts = [
        "twimg": "x", "pinimg": "pinterest", "cdninstagram": "instagram", "fbcdn": "facebook", "redd": "reddit", "ytimg": "youtube",
        "substackcdn": "substack", "wixstatic": "wix", "media-amazon": "amazon", "ssl-images-amazon": "amazon", "bsky": "bluesky",
    ]

    /// The file's own name, for a picture that comes without a title. Some addresses end in the whole address of another one.
    static func title(of file: URL) -> String {
        var name = file.lastPathComponent
        if name.hasPrefix("http"), let inner = URL(string: name)?.lastPathComponent, inner.count > 1 { name = inner }
        return (name as NSString).deletingPathExtension
    }

    /// "<site> - <page title> - <date>", e.g. "pinterest - Sunset Beach - 2026-12-24"
    public static func baseName(site: String, title: String, date: Date, part: String? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let cleanSite = clean(site).isEmpty ? "web" : clean(site)
        var cleanTitle = clean(stripSiteSuffix(title, site: site))
        if cleanTitle.isEmpty { cleanTitle = "untitled" }
        // macOS allows 255 bytes per name; leave room for " - 2 of 10", a " (2)" and the extension.
        let fixed = "\(cleanSite) -  - 0000-00-00".utf8.count
        while cleanTitle.utf8.count + fixed > 220 { cleanTitle.removeLast() }
        cleanTitle = cleanTitle.trimmingCharacters(in: .whitespaces)
        return "\(cleanSite) - \(cleanTitle) - \(formatter.string(from: date))" + (part.map { " - \($0)" } ?? "")
    }

    /// Adds " (2)", " (3)"… until the name is free.
    public static func freeURL(in folder: URL, base: String, ext: String) -> URL {
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var candidate = folder.appendingPathComponent(base + suffix)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) (\(number))\(suffix)")
            number += 1
        }
        return candidate
    }

    static func clean(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                out.append(" ")
            } else if scalar == "/" || scalar == ":" || scalar == "\\" {
                out.append("-")
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        out = out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while out.hasPrefix(".") { out.removeFirst() }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// "Sunset Beach | Pinterest" -> "Sunset Beach"; the site is already in the name.
    static func stripSiteSuffix(_ title: String, site: String) -> String {
        for separator in [" | ", " - ", " – ", " — ", " · ", " / "] {
            guard let range = title.range(of: separator, options: .backwards) else { continue }
            let words = title[range.upperBound...].lowercased().split(separator: " ")
            let tail = words.joined()
            let head = title[..<range.lowerBound]
            // Also "YouTube Music" and "Wikimedia Commons", but not a sentence that starts with the site's name.
            let isSite = tail == site.lowercased() || tail.hasPrefix(site.lowercased() + ".") || words.count == 2 && words[0] == site.lowercased()
            if !head.isEmpty, isSite {
                return String(head)
            }
        }
        return title
    }
}
