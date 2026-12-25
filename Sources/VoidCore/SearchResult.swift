import Foundation

/// A picture found with an image search. What is on screen is a small preview; the link around it names the real one.
struct SearchResult {
    let picture: OfferedImage
    let page: URL?

    init?(_ link: URL) {
        guard let host = link.host()?.lowercased(), let items = URLComponents(url: link, resolvingAgainstBaseURL: true)?.queryItems else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name.lowercased() == name }?.value }
        func isSite(_ name: String) -> Bool { host.range(of: "(^|\\.)\(name)\\.[a-z.]{2,7}$", options: .regularExpression) != nil }

        let address: String?
        if isSite("google"), link.path() == "/imgres" { address = value("imgurl") }
        else if isSite("bing"), link.path().hasPrefix("/images/") { address = value("mediaurl") }
        else if isSite("yandex"), link.path().hasSuffix("/search") { address = value("img_url") } // the page has a name in every language
        else { return nil }
        guard let url = address.flatMap({ HTMLScan.webURL($0, base: nil) }) else { return nil }
        picture = OfferedImage(url: url, declaredWidth: (value("w") ?? value("expw")).flatMap(Int.init))
        page = value("imgrefurl").flatMap { HTMLScan.webURL($0, base: nil) }
    }
}
