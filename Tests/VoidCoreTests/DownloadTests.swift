import CoreGraphics
import Foundation
import ImageIO
import Network
import Testing
import UniformTypeIdentifiers
@testable import VoidCore

/// A tiny web server, so downloads are tested over real HTTP without touching the internet.
final class TestSite: @unchecked Sendable {
    struct Reply { var status = 200; var type = "text/html"; var body = Data(); var delay = 0.0; var truncated = false; var headers = "" }
    private let listener: NWListener
    private let queue = DispatchQueue(label: "test-site")
    private var replies: [String: Reply] = [:]
    private var later: [String: Reply] = [:]
    private var current = 0
    private(set) var mostAtOnce = 0
    private(set) var hits: [String: Int] = [:]
    func visits(_ path: String) -> Int { queue.sync { hits[path] ?? 0 } }
    /// What a path answers from its second visit on.
    func afterFirstVisit(_ path: String, _ reply: Reply) { queue.sync { later[path] = reply } }
    var base: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")! }

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] in self?.serve($0) }
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { if case .ready = $0 { ready.resume() } }
            listener.start(queue: queue)
        }
    }

    deinit { listener.cancel() }

    subscript(path: String) -> Reply? {
        get { queue.sync { replies[path] } }
        set { queue.sync { replies[path] = newValue } }
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, _, _ in
            let line = String(decoding: data ?? Data(), as: UTF8.self).split(separator: "\r\n").first ?? ""
            let path = line.split(separator: " ").dropFirst().first.map { String($0.split(separator: "?")[0]) } ?? "/"
            let reply = replies[path] ?? Reply(status: 404)
            if let next = later.removeValue(forKey: path) { replies[path] = next }
            hits[path, default: 0] += 1
            let counts = reply.delay > 0
            if counts { current += 1; mostAtOnce = max(mostAtOnce, current) }
            queue.asyncAfter(deadline: .now() + reply.delay) { [self] in
                if counts { current -= 1 }
                let length = reply.truncated ? reply.body.count * 2 : reply.body.count
                var out = Data("HTTP/1.1 \(reply.status) X\r\nContent-Type: \(reply.type)\r\nContent-Length: \(length)\r\n\(reply.headers)Connection: close\r\n\r\n".utf8)
                out.append(reply.body)
                connection.send(content: out, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
}

func picture(_ width: Int, _ height: Int, _ type: UTType = .png, frames: Int = 1) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil)!
    for frame in 0..<frames {
        context.setFillColor(red: 0.2, green: Double(frame) / 4, blue: 0.7, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    }
    CGImageDestinationFinalize(destination)
    return data as Data
}

@Suite @MainActor struct DownloadTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("void-\(UUID().uuidString)")
    var folder: URL { root.appendingPathComponent("saved") }
    var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    private func manager() -> DownloadManager { DownloadManager(supportFolder: root.appendingPathComponent("support")) { folder } }

    private func settle(_ manager: DownloadManager) async throws {
        for _ in 0..<600 where manager.activeCount > 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(manager.activeCount == 0)
    }

    private func run(_ payload: DropPayload) async throws -> DownloadRecord {
        let manager = manager()
        let id = manager.add(payload)
        try await settle(manager)
        return try #require(manager.record(id))
    }

    @Test func savesTheLargestPhotoOffered() async throws {
        let site = try await TestSite()
        site["/s.png"] = .init(type: "image/png", body: picture(40, 30))
        site["/l.png"] = .init(type: "image/png", body: picture(400, 300))
        let record = try await run(DropPayload(images: [
            OfferedImage(url: site.base.appending(path: "s.png")), OfferedImage(url: site.base.appending(path: "l.png"), declaredWidth: 400),
        ], pageTitle: "Holiday"))
        #expect(record.status == .done && record.width == 400 && record.isOriginal && record.mediaType == .photo)
        #expect(files.count == 1 && files[0].hasPrefix("127.0.0.1 - Holiday - ") && files[0].hasSuffix(".png"))
    }

    @Test func marksASmallerCopyAsNotOriginal() async throws {
        let site = try await TestSite()
        site["/s.png"] = .init(type: "image/png", body: picture(40, 30))
        let record = try await run(DropPayload(images: [
            OfferedImage(url: site.base.appending(path: "s.png")), OfferedImage(url: site.base.appending(path: "gone.png"), declaredWidth: 4000),
        ]))
        #expect(record.status == .done && !record.isOriginal)
    }

    @Test func anUncheckedLargerFileIsNotCalledOriginal() async throws {
        let site = try await TestSite()
        site["/p-40x30.png"] = .init(type: "image/png", body: picture(40, 30))
        site["/p.png"] = .init(status: 429)
        let payload = DropPayload(images: [OfferedImage(url: site.base.appending(path: "p-40x30.png"))])
        let small = try await run(payload)
        #expect(small.status == .done && !small.isOriginal)
        site["/p.png"] = .init(type: "image/png", body: picture(400, 300))
        let full = try await run(payload)
        #expect(full.width == 400 && full.isOriginal)
    }

    /// Some pages carry small photos inside themselves, so there is no address to download.
    @Test func savesAPhotoThePageCarriesInside() async throws {
        let photo = picture(300, 200)
        let html = "<img src=\"data:image/png;base64,\(photo.base64EncodedString())\" alt=\"Inside\">"
        let drop = DropReader.read(html: html, address: nil, name: nil, page: nil)
        #expect(drop.isPhoto && drop.images.isEmpty && drop.inlinePicture == photo)
        let record = try await run(drop)
        #expect(record.status == .done && record.width == 300 && record.title == "Inside")
        let saved = try Data(contentsOf: folder.appendingPathComponent(try #require(files.first)))
        #expect(files.count == 1 && saved == photo)
        // It isn't written to the history.
        let kept = try Data(contentsOf: root.appendingPathComponent("support/history.json"))
        #expect(kept.count < 2000)
    }

    @Test func aPlaceholderIsNotAPhoto() {
        let dot = picture(1, 1).base64EncodedString()
        let drop = DropReader.read(html: "<a href=\"https://a.example/post\"><img src=\"data:image/png;base64,\(dot)\"></a>", address: nil, name: nil, page: nil)
        #expect(!drop.isPhoto && drop.link?.path() == "/post")
        let blank = DropReader.read(html: #"<img src="data:image/svg+xml,%3Csvg%20xmlns='http://www.w3.org/2000/svg'/%3E">"#, address: nil, name: nil, page: nil)
        #expect(blank.isEmpty)
    }

    /// An image search shows a preview, and names the real picture in the link around it.
    @Test func anImageSearchLeadsToTheOriginal() async throws {
        let site = try await TestSite()
        site["/full.png"] = .init(type: "image/png", body: picture(900, 600))
        let preview = picture(90, 60).base64EncodedString()
        func search(_ file: String) -> DropPayload {
            let link = "https://www.google.com/imgres?imgurl=\(site.base.appending(path: file).absoluteString)&amp;imgrefurl=\(site.base.appending(path: "about").absoluteString)&amp;w=900&amp;h=600"
            return DropReader.read(html: "<a href=\"\(link)\"><img src=\"data:image/png;base64,\(preview)\" alt=\"Dunes\"></a>", address: nil, name: nil, page: nil)
        }
        let found = try await run(search("full.png"))
        #expect(found.status == .done && found.width == 900 && found.isOriginal)
        #expect(found.payload.page?.path() == "/about")
        // The link alone leads there too.
        let link = try await run(DropPayload(link: search("full.png").link))
        #expect(link.status == .done && link.width == 900 && link.isOriginal)
        // When the site won't hand it over, the preview is still better than nothing, and is marked.
        let fallback = try await run(search("gone.png"))
        #expect(fallback.status == .done && fallback.width == 90 && !fallback.isOriginal)
    }

    @Test func findsTheMainPhotoOfALinkedPage() async throws {
        let site = try await TestSite()
        site["/post"] = .init(body: Data(#"""
        <title>My Post</title><meta property="og:image" content="/pic-200x100.png">
        <img src="/logo.png"><img src="/pic-200x100.png" srcset="/pic-200x100.png 200w, /pic-800x400.png 800w">
        """#.utf8))
        site["/logo.png"] = .init(type: "image/png", body: picture(2000, 2000))
        site["/pic-200x100.png"] = .init(type: "image/png", body: picture(200, 100))
        site["/pic-800x400.png"] = .init(type: "image/png", body: picture(800, 400))
        let record = try await run(DropPayload(link: site.base.appending(path: "post")))
        #expect(record.status == .done && record.width == 800 && record.isOriginal)
        #expect(files.first?.contains("My Post") == true)
    }

    /// Without a named main photo, the largest photo counts. Icons and logos don't.
    @Test func iconsAreNotTheMainPhoto() async throws {
        let site = try await TestSite()
        site["/icon.svg"] = .init(type: "image/svg+xml", body: Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8))
        site["/logo.png"] = .init(type: "image/png", body: picture(600, 60))
        site["/pic.png"] = .init(type: "image/png", body: picture(400, 300))
        site["/post"] = .init(body: Data(#"<title>Post</title><img src="/icon.svg"><img src="/logo.png"><img src="/pic.png">"#.utf8))
        site["/empty"] = .init(body: Data(#"<title>Nothing</title><img src="/icon.svg"><img src="/logo.png">"#.utf8))
        let photo = try await run(DropPayload(link: site.base.appending(path: "post")))
        #expect(photo.status == .done && photo.width == 400)
        // A photo that opens a larger one stands for that one.
        site["/big.png"] = .init(type: "image/png", body: picture(1200, 900))
        site["/day"] = .init(body: Data(#"<title>Day</title><a href="/big.png"><img src="/pic.png"></a>"#.utf8))
        let day = try await run(DropPayload(link: site.base.appending(path: "day")))
        #expect(day.width == 1200)
        let none = try await run(DropPayload(link: site.base.appending(path: "empty")))
        #expect(none.status == .failed && none.failureKind == .noMedia)
        // Dropping the drawing itself still saves it.
        let drawing = try await run(DropPayload(images: [OfferedImage(url: site.base.appending(path: "icon.svg"))]))
        #expect(drawing.status == .done && files.contains { $0.hasSuffix(".svg") })
    }

    @Test func photosAreNamedAfterTheirPage() async throws {
        let site = try await TestSite()
        site["/p.png"] = .init(type: "image/png", body: picture(50, 50))
        site["/page"] = .init(body: Data("<title>Dune Study</title>".utf8))
        site["/gate"] = .init(body: Data("<title>Log in to continue</title>".utf8))
        let image = [OfferedImage(url: site.base.appending(path: "p.png"))]
        let named = try await run(DropPayload(images: image, page: site.base.appending(path: "page"), altText: "Alt"))
        #expect(named.title == "Dune Study")
        let gated = try await run(DropPayload(images: image, page: site.base.appending(path: "gate"), altText: "Alt"))
        #expect(gated.title == "Alt")
    }

    @Test func titlesInOlderEncodingsAreReadable() async throws {
        func bytes(_ text: String, _ name: String) -> Data {
            let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringConvertIANACharSetNameToEncoding(name as CFString))
            return text.data(using: String.Encoding(rawValue: encoding))!
        }
        let russian = "<title>Чёрная дыра</title><img src='/p.png'>"
        #expect(Web.text(bytes(russian, "windows-1251"), charset: "windows-1251") == russian)
        let japanese = "<meta charset=\"Shift_JIS\"><title>砂丘①</title>"
        #expect(Web.text(bytes(japanese, "windows-31j"), charset: nil) == japanese)
        let korean = "<meta http-equiv='Content-Type' content='text/html; charset=euc-kr'><title>검은 구멍</title>"
        #expect(Web.text(bytes(korean, "euc-kr"), charset: nil) == korean)
        #expect(Web.text(Data("<title>Café – ☕️</title>".utf8), charset: nil) == "<title>Café – ☕️</title>")
        #expect(Web.text(bytes("“Café”", "windows-1252"), charset: "iso-8859-1") == "“Café”")
        #expect(Web.text(Data("Café".utf8), charset: "made-up") == "Café")
        // One broken byte must not spoil the rest.
        #expect(Web.text(bytes(japanese, "windows-31j") + Data([0x81]), charset: nil).contains("砂丘"))

        let site = try await TestSite()
        site["/p.png"] = .init(type: "image/png", body: picture(400, 300))
        site["/page"] = .init(type: "text/html; charset=windows-1251", body: bytes(russian, "windows-1251"))
        let record = try await run(DropPayload(link: site.base.appending(path: "page")))
        #expect(record.status == .done && record.displayName.contains("Чёрная дыра"))
    }

    @Test func animationsKeepTheirFrames() async throws {
        let site = try await TestSite()
        site["/a.gif"] = .init(type: "image/gif", body: picture(60, 60, .gif, frames: 3))
        let record = try await run(DropPayload(images: [OfferedImage(url: site.base.appending(path: "a.gif"))]))
        #expect(record.mediaType == .animation && files.first?.hasSuffix(".gif") == true)
    }

    @Test func failuresSayWhyAndLeaveNothingBehind() async throws {
        let site = try await TestSite()
        site["/locked.png"] = .init(status: 401)
        let locked = try await run(DropPayload(images: [OfferedImage(url: site.base.appending(path: "locked.png"))]))
        #expect(locked.status == .failed && locked.failureKind == .signInRequired && locked.canRetry)
        site["/empty"] = .init(body: Data("<title>Nothing here</title>".utf8))
        let empty = try await run(DropPayload(link: site.base.appending(path: "empty")))
        #expect(empty.status == .failed && empty.failureKind == .noMedia)
        for (path, status, header) in [("cloudflare", 403, "cf-mitigated: challenge\r\n"), ("amazon", 202, "x-amzn-waf-action: challenge\r\n")] {
            site["/" + path] = .init(status: status, body: Data("<title>Just a moment</title>".utf8), headers: header)
            let checked = try await run(DropPayload(link: site.base.appending(path: path)))
            #expect(checked.failureReason == DownloadFailure.browserOnly.message)
        }
        #expect(files.isEmpty)
    }

    @Test func aDroppedConnectionIsRetried() async throws {
        let site = try await TestSite()
        let whole = picture(300, 300)
        site["/p.png"] = .init(type: "image/png", body: whole.prefix(whole.count / 2), truncated: true)
        let job = DownloadJob(web: Web(), engine: nil, payload: DropPayload(images: [OfferedImage(url: site.base.appending(path: "p.png"))]),
                              destination: folder, date: Date(), retryDelays: [.milliseconds(300), .milliseconds(300), .milliseconds(300)])
        site.afterFirstVisit("/p.png", .init(type: "image/png", body: whole))
        let output = try await job.run { _ in }.get()
        #expect(output.width == 300 && files.count == 1)
        #expect(site.visits("/p.png") == 3) // cut short, then measured and saved on the second try
    }

    @Test func threeAtOnceThenInOrder() async throws {
        let site = try await TestSite()
        let manager = manager()
        var order: [String] = []
        manager.onFinish = { order.append($0.title) }
        for number in 1...6 {
            site["/\(number).png"] = .init(type: "image/png", body: picture(20, 20), delay: 0.3)
            manager.add(DropPayload(images: [OfferedImage(url: site.base.appending(path: "\(number).png"))], pageTitle: "same"))
        }
        #expect(manager.records.filter { $0.status == .downloading }.count == 3)
        #expect(manager.records.filter { $0.status == .queued }.count == 3)
        try await settle(manager)
        #expect(site.mostAtOnce <= 3 && order.count == 6)
        // Same title and date six times over: every file still gets its own name.
        #expect(files.count == 6 && files.contains { $0.contains("(6)") })
    }

    @Test func cancelThenRetryUpdatesTheSameEntry() async throws {
        let site = try await TestSite()
        site["/slow.png"] = .init(type: "image/png", body: picture(50, 50), delay: 1.5)
        let manager = manager()
        let id = manager.add(DropPayload(images: [OfferedImage(url: site.base.appending(path: "slow.png"))]))
        try await Task.sleep(for: .milliseconds(200))
        manager.cancel(id)
        try await settle(manager)
        #expect(manager.record(id)?.status == .cancelled && files.isEmpty)

        site["/slow.png"] = .init(type: "image/png", body: picture(50, 50))
        manager.retry(id)
        try await settle(manager)
        #expect(manager.records.count == 1 && manager.record(id)?.status == .done && files.count == 1)
    }

    @Test func historySurvivesARestart() async throws {
        let site = try await TestSite()
        site["/p.png"] = .init(type: "image/png", body: picture(50, 50))
        site["/slow.png"] = .init(type: "image/png", body: picture(50, 50), delay: 3)
        let first = manager()
        let done = first.add(DropPayload(images: [OfferedImage(url: site.base.appending(path: "p.png"))]))
        try await settle(first)
        let cut = first.add(DropPayload(images: [OfferedImage(url: site.base.appending(path: "slow.png"))]))

        let second = manager()
        #expect(second.record(done)?.fileExists == true)
        #expect(second.record(cut)?.failureKind == .interrupted && second.record(cut)?.canRetry == true)
        second.remove(done)
        #expect(files.count == 1, "removing an entry keeps its file")
        second.clearHistory()
        #expect(manager().records.isEmpty)
        first.cancelAll()
    }

    @Test func quittingStopsEverythingAndOffersRetry() async throws {
        let site = try await TestSite()
        for number in 1...4 { site["/\(number).png"] = .init(type: "image/png", body: picture(50, 50), delay: 5) }
        let first = manager()
        let ids = (1...4).map { first.add(DropPayload(images: [OfferedImage(url: site.base.appending(path: "\($0).png"))])) }
        try await Task.sleep(for: .milliseconds(200))
        let start = Date()
        await first.close()
        #expect(Date().timeIntervalSince(start) < 2, "quitting doesn't wait for the downloads")
        #expect(site.hits["/4.png"] == nil, "nothing new starts while quitting")
        #expect(files.isEmpty)
        let second = manager()
        #expect(ids.allSatisfy { second.record($0)?.failureKind == .interrupted && second.record($0)?.canRetry == true })
    }

    @Test func oneUnreadableEntryDoesNotLoseTheHistory() async throws {
        let site = try await TestSite()
        site["/p.png"] = .init(type: "image/png", body: picture(50, 50))
        let first = manager()
        let id = first.add(DropPayload(images: [OfferedImage(url: site.base.appending(path: "p.png"))]))
        try await settle(first)
        let file = root.appendingPathComponent("support/history.json")
        var entries = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        var strange = entries[0]
        strange["id"] = UUID().uuidString
        strange["status"] = "from a later version"
        entries.insert(strange, at: 0)
        try JSONSerialization.data(withJSONObject: entries).write(to: file)
        #expect(manager().records.map(\.id) == [id])

        try Data("not a history".utf8).write(to: file)
        #expect(manager().records.isEmpty)
        #expect(try String(contentsOf: root.appendingPathComponent("support/history.unreadable.json"), encoding: .utf8) == "not a history")
    }

    @Test func protectedMediaOffersNoRetry() {
        var record = DownloadRecord(payload: DropPayload(link: URL(string: "https://a.example")))
        record.status = .failed
        record.failureKind = .protected
        #expect(!record.canRetry)
    }
}
