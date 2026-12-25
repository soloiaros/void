import Foundation
import Testing
@testable import VoidCore

@Suite struct ThreadsTests {
    private func page(_ posts: String...) -> String {
        // A shell script first, then one block per post, the way the real page has them.
        "<html><script>var x = \"MAIN\";</script>" + posts.map { "<script type=\"application/json\" data-sjs>{\"a\":[{\"media\":\($0)}]}</script>" }.joined() + "</html>"
    }
    private func pictures(_ name: String, _ widths: Int...) -> String {
        "{\"candidates\":[" + widths.map { "{\"width\":\($0),\"height\":\($0),\"url\":\"https:\\/\\/cdn.example\\/\(name).jpg?s=\($0)\"}" }.joined(separator: ",") + "]}"
    }
    private func video(_ name: String) -> String {
        "[{\"type\":102,\"width\":640,\"height\":360,\"url\":\"https://cdn.example/\(name)-small.mp4\"},{\"type\":101,\"width\":1280,\"height\":720,\"url\":\"https://cdn.example/\(name).mp4\"}]"
    }

    @Test func addresses() {
        for text in ["https://www.threads.com/@a.b/post/MAIN/media", "https://www.threads.com/@a.b/post/MAIN?xmt=1", "https://threads.net/@a.b/post/MAIN"] {
            let found = ThreadsPost.address(in: URL(string: text)!)
            #expect(found?.code == "MAIN" && found?.page.absoluteString == "https://www.threads.com/@a.b/post/MAIN")
        }
        #expect(ThreadsPost.address(in: URL(string: "https://www.threads.net/t/MAIN/")!)?.page.absoluteString == "https://www.threads.com/t/MAIN")
        for text in ["https://www.threads.com/@a.b", "https://www.threads.com/", "https://www.threads.com/@a/post", "https://threads.example/@a/post/MAIN"] {
            #expect(ThreadsPost.address(in: URL(string: text)!) == nil)
        }
    }

    @Test func takesTheRightPostAndTheLargestVideo() {
        let html = page("{\"code\":\"OTHER\",\"image_versions2\":\(pictures("o", 640)),\"video_versions\":\(video("other"))}",
                        "{\"code\":\"MAIN\",\"caption\":{\"text\":\"\\n First line \\nsecond\"},\"image_versions2\":\(pictures("m", 640)),\"video_versions\":\(video("main"))}")
        let post = ThreadsPost(html: html, code: "MAIN")
        #expect(post?.title == "First line")
        #expect(post?.items.map(\.video) == [URL(string: "https://cdn.example/main.mp4")])
        #expect(post?.items.first?.width == 1280)
        #expect(ThreadsPost(html: html, code: "GONE") == nil)
    }

    @Test func aDroppedPictureFindsItsSlide() {
        let html = page("{\"code\":\"MAIN\",\"user\":{\"username\":\"a.b\"},\"caption\":null,\"image_versions2\":\(pictures("one", 640)),\"carousel_media\":["
            + "{\"image_versions2\":\(pictures("one", 640)),\"video_versions\":\(video("clip"))},{\"image_versions2\":\(pictures("two", 3072, 640)),\"video_versions\":null}]}")
        let post = ThreadsPost(html: html, code: "MAIN")!
        #expect(post.title == "a.b" && post.items.count == 2)
        let second = post.items.first { $0.shows(URL(string: "https://elsewhere.example/v/two.jpg?s=320")!) }
        #expect(second?.video == nil && second?.pictures.map(\.declaredWidth) == [3072, 640])
        // A video's cover stands for the video.
        #expect(post.items.first { $0.shows(URL(string: "https://elsewhere.example/one.jpg")!) }?.video != nil)
        #expect(!post.items.contains { $0.shows(URL(string: "https://elsewhere.example/avatar.jpg")!) })
    }

    @Test func textPostsFallBackToWhatTheyQuote() {
        let quoted = "{\"code\":\"Q\",\"image_versions2\":\(pictures("q", 1080))}"
        let html = page("{\"code\":\"MAIN\",\"image_versions2\":{\"candidates\":[]},\"text_post_app_info\":{\"linked_inline_media\":null,\"share_info\":{\"quoted_post\":\(quoted)}}}",
                        "{\"code\":\"PLAIN\",\"image_versions2\":{\"candidates\":[]},\"text_post_app_info\":{\"share_info\":{\"quoted_post\":null}}}")
        #expect(ThreadsPost(html: html, code: "MAIN")?.items.first?.pictures.first?.url.lastPathComponent == "q.jpg")
        #expect(ThreadsPost(html: html, code: "PLAIN")?.items.isEmpty == true)
    }
}

/// Answers for www.threads.com, so whole drops can be tested without it.
private final class FakeThreads: URLProtocol {
    nonisolated(unsafe) static var pages: [String: String] = [:]
    nonisolated(unsafe) static var opened: [String: Int] = [:]
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == "www.threads.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let path = request.url!.path()
        // Like the real one: without this header there is no post in the answer.
        let asked = request.value(forHTTPHeaderField: "Sec-Fetch-Mode") == "navigate"
        let html = Self.lock.withLock { Self.opened[path, default: 0] += 1; return asked ? Self.pages[path] : nil } ?? "<title>Threads</title>"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"])!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(html.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite @MainActor struct ThreadsDropTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("void-\(UUID().uuidString)")
    let code = "C" + UUID().uuidString.prefix(8)
    var folder: URL { root.appendingPathComponent("saved") }
    var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
    var link: URL { URL(string: "https://www.threads.com/@a.b/post/\(code)")! }
    private var opened: Int { FakeThreads.lock.withLock { FakeThreads.opened["/@a.b/post/\(code)"] ?? 0 } }

    private func manager() -> DownloadManager {
        DownloadManager(supportFolder: root.appendingPathComponent("support"), web: Web(protocols: [FakeThreads.self])) { folder }
    }

    private func settle(_ manager: DownloadManager) async throws {
        for _ in 0..<400 where manager.activeCount > 0 { try await Task.sleep(for: .milliseconds(25)) }
        #expect(manager.activeCount == 0)
    }

    /// A post with four photos, 100 to 400 pixels wide.
    private func post(_ site: TestSite, delay: Double = 0) {
        let slides = (1...4).map { number in
            site["/\(code)-\(number).png"] = .init(type: "image/png", body: picture(number * 100, 50), delay: delay)
            return "{\"code\":\"S\(number)\",\"image_versions2\":{\"candidates\":[{\"width\":\(number * 100),\"height\":50,\"url\":\"\(site.base)/\(code)-\(number).png\"}]}}"
        }
        let json = "{\"code\":\"\(code)\",\"caption\":{\"text\":\"Trip\"},\"image_versions2\":{\"candidates\":[]},\"carousel_media\":[\(slides.joined(separator: ","))]}"
        FakeThreads.lock.withLock { FakeThreads.pages["/@a.b/post/\(code)"] = "<script type=\"application/json\">\(json)</script>" }
    }

    @Test func aLinkSavesEverythingInThePost() async throws {
        let site = try await TestSite()
        post(site, delay: 0.1)
        let manager = manager()
        let id = manager.add(DropPayload(link: link))
        #expect(manager.progress(ofDrop: id) == nil && manager.outcome(ofDrop: id) == nil)
        try await settle(manager)
        #expect(manager.outcome(ofDrop: id) == .saved(count: 4, original: true) && manager.progress(ofDrop: id) == 1)
        #expect(manager.records.map(\.width) == [100, 200, 300, 400], "in the post's order")
        let day = files.first?.components(separatedBy: " - ").dropFirst(2).first ?? ""
        #expect(files == (1...4).map { "threads - Trip - \(day) - \($0) of 4.png" })
        #expect(opened == 1, "the post is read once, not once per photo")
        #expect(site.mostAtOnce <= DownloadManager.maxRunning)
    }

    @Test func cancellingStopsTheWholeDrop() async throws {
        let site = try await TestSite()
        post(site, delay: 1)
        let manager = manager()
        let id = manager.add(DropPayload(link: link))
        for _ in 0..<200 where manager.records.count < 4 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(manager.drop(id).count == 4)
        manager.cancelDrop(id)
        try await settle(manager)
        #expect(manager.outcome(ofDrop: id) == .cancelled && manager.records.allSatisfy { $0.status == .cancelled } && files.isEmpty)
    }

    @Test func oneFailureIsReportedAndRetriedAlone() async throws {
        let site = try await TestSite()
        post(site)
        site["/\(code)-3.png"] = .init(status: 403)
        let manager = manager()
        let id = manager.add(DropPayload(link: link))
        try await settle(manager)
        #expect(manager.outcome(ofDrop: id) == .failed("Saved 3 of 4. The site refused the download"))
        let failed = try #require(manager.records.first { $0.status == .failed })
        #expect(failed.payload.item == 2 && files.count == 3)

        site["/\(code)-3.png"] = .init(type: "image/png", body: picture(300, 50))
        // The history has to remember which one it was, even after a restart.
        let later = self.manager()
        later.retry(failed.id)
        try await settle(later)
        #expect(later.records.count == 4 && later.record(failed.id)?.width == 300)
        #expect(files.count == 4 && files.contains { $0.hasSuffix(" - 3 of 4.png") })
    }

    @Test func aDraggedPictureSavesOnlyItself() async throws {
        let site = try await TestSite()
        post(site)
        let manager = manager()
        let small = URL(string: "https://elsewhere.example/\(code)-2.png?s=150")!
        manager.add(DropPayload(images: [OfferedImage(url: small)], link: link))
        try await settle(manager)
        #expect(manager.records.map(\.width) == [200] && files.count == 1 && files.first?.contains(" of ") == false)
    }
}
