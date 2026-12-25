import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The app's HTTP access. No cookies or browser sign-in are ever used.
struct Web: Sendable {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private let session: URLSession

    /// `protocols` lets tests stand in for a site.
    init(protocols: [AnyClass] = []) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = protocols + (config.protocolClasses ?? [])
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        config.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept-Language": "en-US,en;q=0.9"]
        session = URLSession(configuration: config)
    }

    struct Page {
        let url: URL
        let mime: String
        let html: String?
    }

    struct ImageInfo: Sendable {
        let width: Int
        let height: Int
        var area: Int { width * height }
        /// A drawing has no size of its own and is always the original, so it counts as larger than anything.
        static let vector = ImageInfo(width: 100_000, height: 100_000)
        var isVector: Bool { width == Self.vector.width }
    }

    /// Opens an address. The body is only read when it is a web page, so pointing this at a large file is cheap.
    func open(_ url: URL, headers: [String: String] = [:]) async throws -> Page {
        var request = URLRequest(url: url)
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.setValue("text/html,application/xhtml+xml,image/*,video/*;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        if let http = response as? HTTPURLResponse, Self.isBrowserCheck(http) { throw DownloadFailure.browserOnly }
        try Self.check(response)
        let mime = response.mimeType?.lowercased() ?? ""
        let final = response.url ?? url
        guard mime.contains("html") || mime.contains("xml") && !mime.contains("svg") else {
            return Page(url: final, mime: mime, html: nil)
        }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count >= 6_000_000 { break }
        }
        return Page(url: final, mime: mime, html: Self.text(data, charset: response.textEncodingName))
    }

    /// Older sites still use encodings of their own. The server names it, or else the page does.
    static func text(_ data: Data, charset: String?) -> String {
        let named = charset ?? String(decoding: data.prefix(2048), as: UTF8.self)
            .firstMatch(of: #/charset\s*=\s*["']?\s*([A-Za-z0-9_:\-]+)/#.ignoresCase()).map { String($0.1) }
        guard let named = named?.lowercased() else { return String(decoding: data, as: UTF8.self) }
        // Browsers read these names as the larger set that sites really use.
        let wider = ["iso-8859-1": "windows-1252", "us-ascii": "windows-1252", "gb2312": "gb18030", "gbk": "gb18030",
                     "shift_jis": "windows-31j", "euc-kr": "windows-949"][named] ?? named
        let found = CFStringConvertIANACharSetNameToEncoding(wider as CFString)
        guard found != kCFStringEncodingInvalidId else { return String(decoding: data, as: UTF8.self) }
        let encoding = CFStringConvertEncodingToNSStringEncoding(found)
        guard encoding != String.Encoding.utf8.rawValue else { return String(decoding: data, as: UTF8.self) }
        var text: NSString?
        NSString.stringEncoding(for: data, encodingOptions: [
            .suggestedEncodingsKey: [encoding], .useOnlySuggestedEncodingsKey: true, .allowLossyKey: true,
        ], convertedString: &text, usedLossyConversion: nil)
        return text as String? ?? String(decoding: data, as: UTF8.self)
    }

    /// Runs a request again after a pause when the site says it is busy.
    private func patiently<T>(_ body: () async throws -> T) async throws -> T {
        for pause in [1.0, 2.5] {
            do { return try await body() } catch let failure as DownloadFailure where failure == .busy {
                try await Task.sleep(for: .seconds(pause + Double.random(in: 0...0.5)))
            }
        }
        return try await body()
    }

    /// Reads an image's real pixel size, from its first bytes when the server allows it.
    func measure(_ url: URL, referer: URL?) async throws -> ImageInfo {
        try await patiently { try await measureOnce(url, referer: referer) }
    }

    private func measureOnce(_ url: URL, referer: URL?) async throws -> ImageInfo {
        for range in ["bytes=0-131071", nil] {
            var request = imageRequest(url, referer: referer)
            if let range { request.setValue(range, forHTTPHeaderField: "Range") }
            let (data, response) = try await session.data(for: request)
            try Self.check(response)
            let mime = response.mimeType?.lowercased() ?? ""
            if mime.contains("svg") { return .vector }
            if let info = Self.pixelSize(CGImageSourceCreateWithData(data as CFData, nil)) { return info }
            if mime.contains("html") { break }
            if (response as? HTTPURLResponse)?.statusCode == 200 { break }
        }
        throw DownloadFailure.noMedia
    }

    func download(_ url: URL, referer: URL?, to destination: URL,
                  progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        try await patiently { try await downloadOnce(url, referer: referer, to: destination, progress: progress) }
    }

    private func downloadOnce(_ url: URL, referer: URL?, to destination: URL,
                              progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        let watcher = ProgressWatcher(progress)
        let (temp, response) = try await session.download(for: imageRequest(url, referer: referer), delegate: watcher)
        do {
            try Self.check(response)
            try FileManager.default.moveItem(at: temp, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        return response.mimeType?.lowercased() ?? ""
    }

    private func imageRequest(_ url: URL, referer: URL?) -> URLRequest {
        var request = URLRequest(url: url)
        // Not asking for webp or avif keeps image servers from re-encoding the file for us.
        request.setValue("image/png,image/jpeg,image/gif,video/*,*/*;q=0.5", forHTTPHeaderField: "Accept")
        if let referer { request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer") }
        return request
    }

    static func pixelSize(_ source: CGImageSource?) -> ImageInfo? {
        guard let source, let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return ImageInfo(width: width, height: height)
    }

    /// Cloudflare and Amazon both name the page they send in place of the real one.
    private static func isBrowserCheck(_ response: HTTPURLResponse) -> Bool {
        response.value(forHTTPHeaderField: "cf-mitigated") == "challenge"
            || ["challenge", "captcha"].contains(response.value(forHTTPHeaderField: "x-amzn-waf-action"))
    }

    private static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        switch http.statusCode {
        case 200..<300: return
        case 401, 407: throw DownloadFailure.signIn
        case 403, 451: throw DownloadFailure(.site, "The site refused the download")
        case 404, 410: throw DownloadFailure(.noMedia, "The file is no longer there")
        case 429, 500, 502, 503, 504: throw DownloadFailure.busy
        default: throw DownloadFailure(.site, "The site answered with error \(http.statusCode)")
        }
    }

    /// What a network failure means to the person who dropped the link.
    static func reason(_ error: Error) -> String {
        switch (error as? URLError)?.code {
        case .cannotFindHost, .dnsLookupFailed: "That site can't be found"
        case .cannotConnectToHost: "The site can't be reached"
        case .timedOut: "The site took too long to answer"
        default: "The network connection was lost"
        }
    }

    static func isNetworkLoss(_ error: Error) -> Bool {
        if let failure = error as? DownloadFailure { return failure.kind == .network }
        guard let code = (error as? URLError)?.code else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost,
                .cannotFindHost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed].contains(code)
    }
}

private final class ProgressWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [report] progress, _ in
            if progress.totalUnitCount > 0 { report(progress.fractionCompleted) }
        }
    }
}
