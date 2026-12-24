import Foundation

/// Reads just enough of a page to find its media: tags, attributes, title and JSON-LD.
struct HTMLScan {
    struct Tag {
        let name: String
        let attributes: [String: String]
        subscript(_ key: String) -> String? { attributes[key].flatMap { $0.isEmpty ? nil : $0 } }
    }

    let tags: [Tag]
    let title: String?
    private let html: String

    init(_ html: String) {
        self.html = html
        let text = html as NSString
        let whole = NSRange(location: 0, length: text.length)
        var found: [Tag] = []
        Self.tagPattern.enumerateMatches(in: html, range: whole) { match, _, _ in
            guard let match else { return }
            let name = text.substring(with: match.range(at: 1)).lowercased()
            let body = text.substring(with: match.range(at: 2))
            found.append(Tag(name: name, attributes: Self.attributes(body)))
        }
        tags = found
        if let match = Self.titlePattern.firstMatch(in: html, range: whole) {
            let raw = Self.decode(text.substring(with: match.range(at: 1)))
            let tidy = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            title = tidy.isEmpty ? nil : tidy
        } else {
            title = nil
        }
    }

    func meta(_ keys: String...) -> [String] {
        keys.flatMap { key in
            tags.filter { $0.name == "meta" && ($0["property"] ?? $0["name"])?.lowercased() == key }
                .compactMap { $0["content"] }
        }
    }

    /// Values of `key` inside the page's JSON-LD objects of the given schema.org type.
    func linkedData(type: String, key: String) -> [String] {
        let text = html as NSString
        var out: [String] = []
        Self.jsonLDPattern.enumerateMatches(in: html, range: NSRange(location: 0, length: text.length)) { match, _, _ in
            guard let match, let data = text.substring(with: match.range(at: 1)).data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) else { return }
            Self.walk(json) { object in
                let types = (object["@type"] as? [String]) ?? [object["@type"] as? String].compactMap { $0 }
                guard types.contains(type) else { return }
                if let value = object[key] as? String { out.append(value) }
                if let values = object[key] as? [String] { out.append(contentsOf: values) }
                if let nested = object[key] as? [String: Any], let value = nested["url"] as? String { out.append(value) }
            }
        }
        return out
    }

    private static func walk(_ value: Any, _ visit: ([String: Any]) -> Void) {
        if let object = value as? [String: Any] {
            visit(object)
            object.values.forEach { walk($0, visit) }
        } else if let list = value as? [Any] {
            list.forEach { walk($0, visit) }
        }
    }

    /// Parses `srcset`. URLs may contain commas, so a comma only ends an entry after a descriptor or before a space.
    static func srcset(_ value: String, base: URL?) -> [OfferedImage] {
        var out: [OfferedImage] = []
        var rest = Substring(value)
        while true {
            rest = rest.drop { $0.isWhitespace || $0 == "," }
            guard !rest.isEmpty else { return out }
            var address = rest.prefix { !$0.isWhitespace }
            rest = rest.dropFirst(address.count)
            var descriptor: Substring = ""
            if address.hasSuffix(",") {
                while address.hasSuffix(",") { address = address.dropLast() }
            } else {
                descriptor = rest.prefix { $0 != "," }
                rest = rest.dropFirst(descriptor.count)
            }
            let trimmed = descriptor.trimmingCharacters(in: .whitespaces)
            let width = trimmed.hasSuffix("w") ? Int(trimmed.dropLast()) : nil
            if let url = webURL(String(address), base: base) { out.append(OfferedImage(url: url, declaredWidth: width)) }
        }
    }

    static func webURL(_ text: String, base: URL?) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed, relativeTo: base)?.absoluteURL,
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host() != nil
        else { return nil }
        return url
    }

    private static func attributes(_ body: String) -> [String: String] {
        let text = body as NSString
        var out: [String: String] = [:]
        attributePattern.enumerateMatches(in: body, range: NSRange(location: 0, length: text.length)) { match, _, _ in
            guard let match else { return }
            let key = text.substring(with: match.range(at: 1)).lowercased()
            let value = (2...4).map { match.range(at: $0) }.first { $0.location != NSNotFound }
            if out[key] == nil { out[key] = value.map { decode(text.substring(with: $0)) } ?? "" }
        }
        return out
    }

    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = text
        for (entity, plain) in ["&quot;": "\"", "&#39;": "'", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "] {
            out = out.replacingOccurrences(of: entity, with: plain)
        }
        let source = out as NSString
        for match in numericEntity.matches(in: out, range: NSRange(location: 0, length: source.length)).reversed() {
            let digits = source.substring(with: match.range(at: 2))
            let radix = match.range(at: 1).length > 0 ? 16 : 10
            if let code = UInt32(digits, radix: radix), let scalar = Unicode.Scalar(code) {
                out = (out as NSString).replacingCharacters(in: match.range, with: String(Character(scalar)))
            }
        }
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
    }
    private static let tagPattern = regex(#"<(meta|img|video|source|a|link)\b((?:"[^"]*"|'[^']*'|[^'">])*)>"#)
    private static let attributePattern = regex(#"([a-z_:@][-a-z0-9_:.@]*)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?"#)
    private static let titlePattern = regex(#"<title[^>]*>(.*?)</title>"#)
    private static let jsonLDPattern = regex(#"<script[^>]*application/ld\+json[^>]*>(.*?)</script>"#)
    private static let numericEntity = regex(#"&#(x?)([0-9a-f]+);"#)
}
