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
