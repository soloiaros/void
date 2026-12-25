import AppKit
import Foundation
import Testing
@testable import VoidCore

private func url(_ text: String) -> URL { URL(string: text)! }

@Suite struct NamingTests {
    @Test func namesFollowThePolicy() {
        let date = DateComponents(calendar: .current, year: 2026, month: 12, day: 24, hour: 12).date!
        #expect(FileNaming.baseName(site: "pinterest", title: "Sunset Beach | Pinterest", date: date) == "pinterest - Sunset Beach - 2026-12-24")
        #expect(FileNaming.stripSiteSuffix("Dunes.JPG - Wikimedia Commons", site: "wikimedia") == "Dunes.JPG")
        #expect(FileNaming.stripSiteSuffix("Boards - Pinterest is down again", site: "pinterest") == "Boards - Pinterest is down again")
        #expect(FileNaming.baseName(site: "a", title: "one/two: three\n four", date: date) == "a - one-two- three four - 2026-12-24")
        #expect(FileNaming.baseName(site: "a", title: "  ", date: date) == "a - untitled - 2026-12-24")
        #expect(FileNaming.baseName(site: "a", title: String(repeating: "é", count: 400), date: date).utf8.count <= 225)
    }

    @Test func siteNames() {
        #expect(FileNaming.siteName(url("https://www.pinterest.com/pin/1")) == "pinterest")
        #expect(FileNaming.siteName(url("https://news.bbc.co.uk/x")) == "bbc")
        #expect(FileNaming.siteName(url("https://youtu.be/abc")) == "youtube")
        #expect(FileNaming.siteName(url("http://127.0.0.1:8000/")) == "127.0.0.1")
        #expect(FileNaming.siteName(url("https://pbs.twimg.com/media/a.jpg")) == "x")
        #expect(FileNaming.siteName(url("https://i.redd.it/a.jpg")) == "reddit")
    }

    @Test func picturesWithoutATitleKeepTheirFileName() {
        #expect(FileNaming.title(of: url("https://a.example/pics/sunset.beach.jpg?w=2")) == "sunset.beach")
        #expect(FileNaming.title(of: url("https://substackcdn.com/image/fetch/https%3A%2F%2Fa.example%2Fimages%2Fd9e4_848x544.jpeg")) == "d9e4_848x544")
        #expect(FileNaming.title(of: url("https://a.example/http-basics.png")) == "http-basics")
    }

    @Test func takenNamesGetANumber() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for expected in ["name.jpg", "name (2).jpg", "name (3).jpg"] {
            let free = FileNaming.freeURL(in: folder, base: "name", ext: "jpg")
            #expect(free.lastPathComponent == expected)
            try Data().write(to: free)
        }
    }
}

@Suite struct OriginalImageTests {
    @Test(arguments: [
        ("https://pbs.twimg.com/media/AbC?format=jpg&name=small", "https://pbs.twimg.com/media/AbC?format=jpg&name=orig"),
        ("https://i.pinimg.com/236x/aa/bb/cc/x.jpg", "https://i.pinimg.com/originals/aa/bb/cc/x.png"),
        ("https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/F.jpg/300px-F.jpg", "https://upload.wikimedia.org/wikipedia/commons/a/ab/F.jpg"),
        ("https://thumb.wikimedia.org/wikipedia/commons/thumb/a/ab/F.jpg/300px-F.jpg?utm_source=x", "https://upload.wikimedia.org/wikipedia/commons/a/ab/F.jpg"),
        ("https://preview.redd.it/abc.jpg?width=640&s=1", "https://i.redd.it/abc.jpg"),
        ("https://lh3.googleusercontent.com/abc=w400-h300-no", "https://lh3.googleusercontent.com/abc=s0"),
        ("https://blog.example/wp-content/photo-300x200.jpg", "https://blog.example/wp-content/photo.jpg"),
        ("https://cdn.example/photo_600x.jpg?v=3", "https://cdn.example/photo.jpg?v=3"),
        ("https://img.example/p.jpg?w=400&q=80&id=7", "https://img.example/p.jpg?id=7"),
        ("https://site.example/_next/image?url=%2Fpics%2Fa.png&w=640&q=75", "https://site.example/pics/a.png"),
        ("https://site.example/cdn-cgi/image/width=300/pics/a.png", "https://site.example/pics/a.png"),
        ("https://files.social.example/media_attachments/files/117/8/small/7e47.jpg", "https://files.social.example/media_attachments/files/117/8/original/7e47.jpg"),
        ("https://cdn.bsky.app/img/feed_thumbnail/plain/did:plc:z7/bafk", "https://cdn.bsky.app/img/feed_fullsize/plain/did:plc:z7/bafk"),
        ("https://m.media-amazon.com/images/M/MV5B@._V1_SX300.jpg", "https://m.media-amazon.com/images/M/MV5B@.jpg"),
        ("https://m.media-amazon.com/images/I/61zA._AC_SX679_.jpg", "https://m.media-amazon.com/images/I/61zA.jpg"),
        ("https://miro.medium.com/v2/resize:fit:700/format:webp/1*8E6L-z_U.png", "https://miro.medium.com/1*8E6L-z_U.png"),
        ("https://cdn-images-1.medium.com/fit/c/150/150/1*8E6L.png", "https://miro.medium.com/1*8E6L.png"),
        ("https://substackcdn.com/image/fetch/$s_!kCh0!,w_848,c_limit,f_auto/https%3A%2F%2Fa.example%2Fp_848x544.jpeg", "https://substackcdn.com/image/fetch/https%3A%2F%2Fa.example%2Fp_848x544.jpeg"),
        ("https://static.wixstatic.com/media/53d6~mv2.jpg/v1/fill/w_300,h_200,al_c/name.jpg", "https://static.wixstatic.com/media/53d6~mv2.jpg"),
        ("https://i0.wp.com/site.example/2026/a.png?resize=1024%2C703&ssl=1", "https://site.example/2026/a.png"),
        ("https://1.bp.blogspot.com/-x/Y/AAA/s320/pic.jpg", "https://1.bp.blogspot.com/-x/Y/AAA/s0/pic.jpg"),
        ("https://blogger.googleusercontent.com/img/b/R29v/AVv/w640-h360/pic.png", "https://blogger.googleusercontent.com/img/b/R29v/AVv/s0/pic.png"),
    ])
    func findsTheFullSizeAddress(given: String, expected: String) {
        #expect(OriginalImage.guesses(for: url(given)).contains(url(expected)))
    }

    @Test func leavesPlainAddressesAlone() {
        #expect(OriginalImage.guesses(for: url("https://a.example/photo.jpg")).isEmpty)
        #expect(OriginalImage.guesses(for: url("https://a.example/photo.jpg?token=abc")).isEmpty)
    }
}

@Suite struct DropTests {
    @Test func chromePhoto() {
        let drop = DropReader.read(
            html: #"<meta charset='utf-8'><img src="https://a.example/s.jpg" srcset="https://a.example/m,1.jpg 800w, https://a.example/l.jpg 1600w" alt="Tom &amp; Ann">"#,
            address: "https://a.example/s.jpg", name: "s.jpg", page: nil)
        #expect(drop.isPhoto && drop.link == nil)
        #expect(drop.images.map(\.url.lastPathComponent) == ["m,1.jpg", "l.jpg", "s.jpg"])
        #expect(drop.images[1].declaredWidth == 1600)
        #expect(drop.altText == "Tom & Ann")
    }

    @Test func videoThumbnailMeansTheVideo() {
        let html = #"<a href="https://www.youtube.com/watch?v=x"><img src="https://i.ytimg.com/vi/x/hq.jpg"></a>"#
        #expect(!DropReader.read(html: html, address: nil, name: nil, page: nil).isPhoto)
        let photo = #"<a href="https://a.example/post/1"><img src="https://a.example/1.jpg"></a>"#
        #expect(DropReader.read(html: photo, address: nil, name: nil, page: nil).isPhoto)
    }

    @Test func tabOrLink() {
        let drop = DropReader.read(html: nil, address: "https://a.example/post", name: "A post", page: nil)
        #expect(!drop.isPhoto && drop.link == url("https://a.example/post") && drop.pageTitle == "A post")
        #expect(DropReader.read(html: nil, address: "file:///etc/hosts", name: nil, page: nil).isEmpty)
        #expect(DropReader.read(html: nil, address: "javascript:alert(1)", name: nil, page: nil).isEmpty)
    }

    @Test func safariArchiveNamesThePage() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let archive: [String: Any] = ["WebMainResource": [
            "WebResourceData": Data(#"<img src="/big.jpg" alt="Big">"#.utf8), "WebResourceURL": "https://a.example/gallery"]]
        pasteboard.declareTypes([DropReader.webArchive, .URL], owner: nil)
        pasteboard.setData(try PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0), forType: DropReader.webArchive)
        pasteboard.setString("https://a.example/big.jpg", forType: .URL)
        #expect(DropReader.looksLikeMedia(pasteboard.types ?? []))
        let drop = DropReader.read(pasteboard)
        #expect(drop.page == url("https://a.example/gallery"))
        #expect(drop.images.map(\.url) == [url("https://a.example/big.jpg")])
    }

    /// Safari's engine keeps offering the last dragged photo when a link is dragged after it.
    @Test func linkDraggedAfterAPhotoStaysALink() {
        let board = NSPasteboard(name: .init("void-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        let photo = "https://a.example/photo.jpg"
        let archive: [String: Any] = ["WebMainResource": ["WebResourceData": Data("<img src=\"\(photo)\">".utf8), "WebResourceURL": "https://a.example/"]]
        board.setString(photo, forType: .URL)
        board.setData(try! PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0), forType: DropReader.archiveType)

        let link = DropReader.read(board, firstAddress: "https://a.example/clip.html")
        #expect(link.link == url("https://a.example/clip.html"))
        #expect(!link.isPhoto && link.images.isEmpty)
        // A real photo drag shows nothing early, or the photo's own address.
        for first in [nil, photo, "not an address"] {
            let same = DropReader.read(board, firstAddress: first)
            #expect(same.isPhoto && same.images.map(\.url) == [url(photo)])
        }
    }

    @Test func anArticleWithClipsIsAboutItsPhoto() {
        func clip(_ several: Bool) -> VideoEngine.Info {
            VideoEngine.Info(file: url("file:///x"), title: nil, page: nil, isGeneric: true, isOneOfSeveral: several, width: nil, height: nil, isOriginal: true, weights: [1])
        }
        let article = HTMLScan(#"<meta property="og:type" content="website"><meta property="og:image" content="https://a.example/1.jpg">"#)
        #expect(Resolver.isAboutAPhoto(article, clip: clip(true)))
        #expect(!Resolver.isAboutAPhoto(article, clip: clip(false)))
        #expect(!Resolver.isAboutAPhoto(HTMLScan("<title>Clips</title>"), clip: clip(true)))
        let video = HTMLScan(#"<meta property="og:image" content="https://a.example/1.jpg"><meta property="og:video" content="https://a.example/1.mp4">"#)
        #expect(!Resolver.isAboutAPhoto(video, clip: clip(true)))
    }

    @Test func imageSearchLinks() {
        func picture(_ link: String) -> String? { SearchResult(url(link))?.picture.url.absoluteString }
        #expect(picture("https://www.google.co.uk/imgres?imgurl=https%3A%2F%2Fa.example%2F1.jpg&w=10") == "https://a.example/1.jpg")
        #expect(picture("https://www.bing.com/images/search?view=detailV2&mediaurl=https%3a%2f%2fa.example%2f1.jpg&expw=1200") == "https://a.example/1.jpg")
        #expect(SearchResult(url("https://www.bing.com/images/search?mediaurl=https%3a%2f%2fa.example%2f1.jpg&expw=1200"))?.picture.declaredWidth == 1200)
        #expect(picture("https://yandex.com.tr/gorsel/search?pos=0&img_url=https%3A%2F%2Fa.example%2F1.jpg") == "https://a.example/1.jpg")
        #expect(picture("https://www.google.com/search?q=dunes") == nil)
        #expect(picture("https://notgoogle.example/imgres?imgurl=https%3A%2F%2Fa.example%2F1.jpg") == nil)
    }

    @Test func websitesRunAsAppsCountAsTheirBrowser() {
        let browsers: Set = ["com.google.Chrome", "com.apple.Safari"]
        #expect(DropReader.isBrowser("com.google.Chrome", among: browsers))
        #expect(DropReader.isBrowser("com.google.Chrome.app.abcdef", among: browsers))
        #expect(DropReader.isBrowser("com.apple.Safari.WebApp.1B2C", among: browsers))
        #expect(!DropReader.isBrowser("com.google.ChromeRemoteDesktop", among: browsers))
        #expect(!DropReader.isBrowser("com.apple.finder", among: browsers))
    }

    @Test func selectedTextIsNotMedia() {
        #expect(!DropReader.looksLikeMedia([.html, .string, .rtf]))
    }
}

@Suite struct EngineTests {
    @Test func aSongIsNotItsCover() {
        let sound: [[String: Any]] = [["vcodec": "none", "acodec": "mp3"]], video: [[String: Any]] = [["vcodec": "h264"], ["vcodec": "none"]]
        #expect(VideoEngine.withoutPicture(sound, from: "Soundcloud") == .audioOnly)
        #expect(VideoEngine.withoutPicture(sound, from: "Generic") == .noMedia, "an article with a recording still has its photo")
        #expect(VideoEngine.withoutPicture(video, from: "Youtube") == nil)
        #expect(VideoEngine.withoutPicture([["ext": "mp4"]], from: "Generic") == nil, "an unknown picture track counts as one")
    }

    @Test func readableReasons() {
        #expect(VideoEngine.failure("ERROR: [x] This video is DRM protected") == .protected)
        #expect(VideoEngine.failure("ERROR: Sign in to confirm your age") == .signIn)
        #expect(VideoEngine.failure("ERROR: [twitter] 1: No video could be found in this tweet") == .photoPost)
        #expect(VideoEngine.failure("ERROR: [twitter] 1: Media #1 is not a video") == .photoPost, "a link to one photo of the post")
        #expect(VideoEngine.failure("ERROR: Unsupported URL: https://a.example") == .noMedia)
        #expect(VideoEngine.failure("<urlopen error [Errno 8] nodename nor servname provided>").kind == .network)
        #expect(DownloadJob.describe(URLError(.cannotFindHost)) == DownloadFailure(.network, "That site can't be found"))
        #expect(DownloadJob.describe(URLError(.timedOut)).message == "The site took too long to answer")
        let full = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        #expect(DownloadJob.describe(full).message == "The disk is full")
        #expect(DownloadJob.describe(CocoaError(.fileWriteOutOfSpace)).message == "The disk is full")
        #expect(DownloadJob.describe(URLError(.cannotWriteToFile, userInfo: [NSUnderlyingErrorKey: full])).message == "The disk is full")
        #expect(DownloadJob.describe(URLError(.cannotWriteToFile)).kind == .disk)
        #expect(DownloadJob.describe(URLError(.serverCertificateUntrusted)).message == "Void can't connect to that site securely")
        #expect(DownloadJob.describe(URLError(.notConnectedToInternet)).message == "The network connection was lost")
    }
}

@Suite @MainActor struct SettingsTests {
    @Test func placementPersists() {
        let suite = FileManager.default.temporaryDirectory.appendingPathComponent("void-tests-\(UUID().uuidString)").path
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = VoidSettings(defaults: defaults)
        #expect(settings.anchor == .bottomRight && settings.size == .medium && !settings.isPaused)
        settings.anchor = VoidAnchor(x: 0.05, y: 0.9)
        settings.size = .large
        let reopened = VoidSettings(defaults: defaults)
        #expect(reopened.anchor == VoidAnchor(x: 0.05, y: 0.9) && reopened.size == .large)
    }

    @Test func staysExactlyWhereItIsPut() {
        let room = VoidAnchor.room(in: CGRect(x: 0, y: 70, width: 1470, height: 850), reach: 175)
        for point in [CGPoint(x: 700, y: 500), CGPoint(x: 200, y: 260), CGPoint(x: 1290, y: 740), CGPoint(x: 183, y: 700)] {
            let place = VoidAnchor(point, in: room).point(in: room)
            #expect(abs(place.x - point.x) < 0.01 && abs(place.y - point.y) < 0.01, "it is not pulled to an edge")
        }
        // Too far out, it comes back only as far as it takes to be whole.
        #expect(VoidAnchor(CGPoint(x: 20, y: 500), in: room).point(in: room) == CGPoint(x: 175, y: 500))
        #expect(VoidAnchor(CGPoint(x: 1460, y: 5), in: room).point(in: room) == CGPoint(x: 1295, y: 245))
    }

    @Test func isWholeAtEverySize() {
        let area = CGRect(x: 0, y: 70, width: 1470, height: 850)
        for reach in [CGFloat(130), 175, 240, 400] {
            let room = VoidAnchor.room(in: area, reach: reach)
            for (x, y) in [(0, 0), (1, 1), (0, 1), (1, 0), (0.03, 0.97), (0.5, 0.5)] {
                let middle = VoidAnchor(x: x, y: y).point(in: room)
                #expect(area.insetBy(dx: -0.01, dy: -0.01).contains(CGRect(x: middle.x - reach, y: middle.y - reach, width: reach * 2, height: reach * 2)))
            }
        }
        // A display it doesn't fit on has it in the middle.
        #expect(VoidAnchor(x: 1, y: 0).point(in: VoidAnchor.room(in: CGRect(x: 0, y: 0, width: 300, height: 200), reach: 400)) == CGPoint(x: 150, y: 100))
    }
}
