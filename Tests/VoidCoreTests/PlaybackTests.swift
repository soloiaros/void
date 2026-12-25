import AVFoundation
import Foundation
import Testing
@testable import VoidCore

/// What sites serve, and whether it can be watched once it has been saved.
@Suite(.serialized) struct PlaybackTests {
    static let playback = VideoEngine.locate()?.playback
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("void-play-\(UUID().uuidString)")

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    /// A second of moving picture and a tone, made the way a site would have made it.
    private func sample(_ name: String, _ options: [String], sound: Bool = true) async throws -> URL {
        let file = folder.appendingPathComponent(name)
        let tone = sound ? ["-f", "lavfi", "-i", "sine=duration=1"] : []
        let made = try await ChildProcess(try #require(Self.playback).ffmpeg, ["-y", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=320x240:rate=24:duration=1"]
            + tone + options + [file.path], environment: [:]).run()
        try #require(made.status == 0, "\(made.errors)")
        return file
    }

    private func shape(_ file: URL) async throws -> (size: CGSize, seconds: Double, hasSound: Bool) {
        let asset = AVURLAsset(url: file)
        let picture = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let sounds = try await asset.loadTracks(withMediaType: .audio)
        return (try await picture.load(.naturalSize), try await asset.load(.duration).seconds, !sounds.isEmpty)
    }

    @Test("Formats a Mac refuses come out playable, at the same size, with their sound", .enabled(if: playback != nil), arguments: [
        ("vp9.mp4", ["-c:v", "libvpx-vp9", "-pix_fmt", "yuv420p", "-c:a", "aac"]),
        ("deep.webm", ["-c:v", "libvpx-vp9", "-profile:v", "2", "-pix_fmt", "yuv420p10le", "-c:a", "libopus"]),
        ("hev1.mp4", ["-c:v", "libx265", "-x265-params", "log-level=error", "-tag:v", "hev1", "-pix_fmt", "yuv420p", "-c:a", "aac"]),
        ("h264.mkv", ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac"]),
        ("song.mp4", ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "libmp3lame"]),
    ])
    func becomesPlayable(name: String, options: [String]) async throws {
        let file = try await sample(name, options)
        let result = try await #require(Self.playback).madePlayable(file, in: folder) { _ in }
        // A newer macOS may play some of these by itself, and then they are left alone.
        let saved: URL
        switch result {
        case .converted(let made): saved = made
        case .fine: saved = file
        case .asItIs: Issue.record("\(name) was left unplayable"); return
        }
        #expect(await Playback.plays(saved))
        let shape = try await shape(saved)
        #expect(shape.size == CGSize(width: 320, height: 240) && abs(shape.seconds - 1) < 0.15 && shape.hasSound)
    }

    @Test(.enabled(if: playback != nil)) func whatAlreadyPlaysIsLeftAlone() async throws {
        let file = try await sample("plain.mp4", ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac"])
        #expect(try await #require(Self.playback).madePlayable(file, in: folder) { _ in } == .fine)
        let silent = try await sample("silent.mp4", ["-c:v", "libx264", "-pix_fmt", "yuv420p"], sound: false)
        #expect(try await #require(Self.playback).madePlayable(silent, in: folder) { _ in } == .fine)
    }

    @Test(.enabled(if: playback != nil)) func aFileThatIsNoVideoIsNotSaved() async throws {
        let file = folder.appendingPathComponent("page.mp4")
        try Data("<html>Please sign in</html>".utf8).write(to: file)
        await #expect(throws: DownloadFailure.self) { try await #require(Self.playback).madePlayable(file, in: folder) { _ in } }
    }

    @MainActor @Test(.enabled(if: playback != nil)) func aDroppedVideoIsSavedPlayable() async throws {
        let site = try await TestSite()
        let file = try await sample("clip.webm", ["-c:v", "libvpx-vp9", "-pix_fmt", "yuv420p", "-c:a", "libopus"])
        site["/clip.webm"] = .init(type: "video/webm", body: try Data(contentsOf: file))
        let saved = folder.appendingPathComponent("saved")
        let manager = DownloadManager(supportFolder: folder.appendingPathComponent("support")) { saved }
        manager.add(DropPayload(link: site.base.appending(path: "clip.webm")))
        for _ in 0..<1200 where manager.activeCount > 0 { try await Task.sleep(for: .milliseconds(50)) }
        let record = try #require(manager.records.first)
        #expect(record.status == .done && record.isOriginal, "\(record.failureReason ?? "")")
        #expect(record.width == 320 && record.height == 240)
        #expect(await Playback.plays(try #require(record.fileURL)))
        #expect(try FileManager.default.contentsOfDirectory(atPath: saved.path).count == 1)
    }

    @Test("A helper program that ends at once is never waited for forever", .timeLimit(.minutes(2)))
    func quickHelpersAreNoticed() async throws {
        for _ in 0..<25 {
            try await withThrowingTaskGroup(of: Int32.self) { group in
                for _ in 0..<8 { group.addTask { try await ChildProcess(URL(fileURLWithPath: "/usr/bin/true"), [], environment: [:]).run().status } }
                for try await status in group { #expect(status == 0) }
            }
        }
        await #expect(throws: DownloadFailure.self) { try await ChildProcess(URL(fileURLWithPath: "/nowhere/at/all"), [], environment: [:]).run() }
    }

    @Test func readsWhatIsInAFile() {
        let reel = Playback.Contents("""
          Duration: 00:01:53.58, start: 0.000000, bitrate: 1572 kb/s
          Stream #0:0[0x1](und): Video: vp9 (Profile 0) (vp09 / 0x39307076), yuv420p(tv, bt709), 1440x1080, 1570 kb/s, 24 fps (default)
        """)
        #expect(reel.video == "vp9" && reel.audio == nil && !reel.isDeep && !reel.hasOddSides && reel.seconds == 113.58)
        let deep = Playback.Contents("""
          Stream #0:0: Audio: opus, 48000 Hz, stereo, fltp
          Stream #0:1: Video: mjpeg, yuvj420p, 300x300 (attached pic)
          Stream #0:2: Video: vp9 (Profile 2), yuv420p10le(tv, bt2020nc/bt2020/smpte2084), 641x480, 24 fps
        """)
        #expect(deep.video == "vp9" && deep.audio == "opus" && deep.isDeep && deep.hasOddSides && deep.seconds == nil)
        #expect(Playback.Contents("Invalid data found when processing input").video == nil)
    }

    @Test func asksForAVideoNotAPage() throws {
        let page = "text/html,application/xhtml+xml,*/*;q=0.8"
        let info: [String: Any] = ["title": "cat", "http_headers": ["Accept": page, "Referer": "https://a.b"],
                                   "formats": [["height": 720, "http_headers": ["Accept": page]], ["http_headers": ["Accept": "video/mp4"]]]]
        let asked = try #require(VideoEngine.askingForVideo(info) as? [String: Any])
        #expect(asked["http_headers"] as? [String: String] == ["Accept": "*/*", "Referer": "https://a.b"] && asked["title"] as? String == "cat")
        let formats = try #require(asked["formats"] as? [[String: Any]])
        #expect(formats.map { ($0["http_headers"] as? [String: String])?["Accept"] } == ["*/*", "video/mp4"] && formats[0]["height"] as? Int == 720)
    }

    @Test("Of several versions, picks the largest, then one that plays", .enabled(if: VideoEngine.locate() != nil)) func picksTheLargest() async throws {
        let engine = try #require(VideoEngine.locate())
        func version(_ id: String, _ height: Int, _ codec: String, _ rate: Double) -> [String: Any] {
            ["format_id": id, "url": "https://a.b/\(id).mp4", "ext": "mp4", "protocol": "https", "width": height * 16 / 9, "height": height,
             "tbr": rate, "vcodec": codec, "acodec": "mp4a.40.2"]
        }
        func choice(_ versions: [[String: Any]]) async throws -> String {
            let info: [String: Any] = ["id": "1", "title": "t", "extractor": "test", "extractor_key": "Test", "webpage_url": "https://a.b/", "formats": versions]
            let file = folder.appendingPathComponent("\(UUID().uuidString).json")
            try JSONSerialization.data(withJSONObject: info).write(to: file)
            let result = try await ChildProcess(engine.ytdlp, engine.common + ["--load-info-json", file.path, "--format", engine.format, "--print", "%(format_id)s"],
                                                environment: ["PATH": "/usr/bin:/bin"]).run()
            #expect(result.status == 0, "\(result.errors)")
            return String(decoding: result.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        #expect(try await choice([version("tall", 2160, "vp09.00.51.08", 4000), version("dense", 1080, "avc1.640032", 9000)]) == "tall")
        #expect(try await choice([version("plays", 1080, "avc1.640032", 4000), version("doesNot", 1080, "vp09.00.40.08", 6000), version("neither", 1080, "av01.0.08M.08", 5000)]) == "plays")
    }

    @Test("A cover that links to a video stands for the video", arguments: [
        ("https://www.instagram.com/someone/reel/DhFJMbVPsNO/", true), ("https://www.instagram.com/reel/DhFJMbVPsNO/", true),
        ("https://www.instagram.com/reels/DhMo2fHvHgv/", true), ("https://www.instagram.com/someone/reels/", false),
        ("https://www.instagram.com/reels/", false), ("https://www.instagram.com/reels/audio/123/", false), ("https://www.instagram.com/someone/", false),
        ("https://www.facebook.com/share/v/1AbC/", true), ("https://fb.watch/abc/", true), ("https://www.facebook.com/share/p/1AbC/", false),
        ("https://www.youtube.com/watch?v=aqz-KE-bpKQ", true), ("https://www.youtube.com/@someone", false),
    ]) func coversStandForTheirVideo(link: String, isVideo: Bool) throws {
        let cover = OfferedImage(url: try #require(URL(string: "https://cdn.example/cover.jpg")))
        #expect(DropPayload(images: [cover], link: URL(string: link)).isPhoto == !isVideo)
    }

    @Test func aPageAboutAPictureIsNotAboutAVideo() {
        let gif = VideoEngine.picture(["ext": "gif", "url": "https://a.b/earth.gif", "title": "Earth"])
        #expect(gif == VideoEngine.Picture(url: URL(string: "https://a.b/earth.gif")!))
        #expect(VideoEngine.picture(["ext": "mp4", "url": "https://a.b/earth.mp4"]) == nil && VideoEngine.picture([:]) == nil)
    }

    @Test func takesTheLargestVersionOfAPagesFirstVideo() {
        func first(_ html: String) -> String? { Resolver.videoFiles(HTMLScan(html), base: URL(string: "https://a.b/")!).first?.lastPathComponent }
        #expect(first("""
        <video poster="p.jpg"><source src="s.webm" data-width="426" data-height="240"><source src="l.webm" data-width="854" data-height="480"><source src="m.mov" data-width="640"></video>
        <video><source src="other.mp4" height="2160"></video>
        """) == "l.webm")
        #expect(first(#"<video><source src="a.mp4" label="360p"><source src="b.mp4" label="1080p"><source src="c.mp4" label="720p"></video>"#) == "b.mp4")
        #expect(first(#"<video><source src="mp4.mp4" type="video/mp4"><source src="webm.webm" type="video/webm"></video>"#) == "mp4.mp4")
        #expect(first(#"<video src="own.mp4" height="300"></video>"#) == "own.mp4")
    }

    @Test func onlyRelabelsWhatIsAlreadyFine() throws {
        let hevc = Playback.Contents("Stream #0:0: Video: hevc (Main) (hev1 / 0x31766568), yuv420p(tv), 1920x1080\nStream #0:1: Audio: aac (LC), 44100 Hz")
        let repack = try #require(Playback.arguments(.repack, hevc))
        #expect(repack.contains("hvc1") && zip(repack, repack.dropFirst()).filter { $0 == ("-c:v", "copy") || $0 == ("-c:a", "copy") }.count == 2)
        let vp9 = Playback.Contents("Stream #0:0: Video: vp9 (Profile 0), yuv420p(tv), 641x480\nStream #0:1: Audio: opus, 48000 Hz")
        #expect(Playback.arguments(.repack, vp9) == nil)
        let convert = try #require(Playback.arguments(.convert, vp9))
        #expect(convert.contains("crop=trunc(iw/2)*2:trunc(ih/2)*2") && convert.contains("256k"))
    }

    @Test func expectsALongerWaitOnlyForFormatsThatNeedIt() {
        #expect(Playback.mayNeedConverting(codecs: ["vp09.00.40.08", "none"]) && Playback.mayNeedConverting(codecs: ["av01.0.08M.08", "mp4a.40.2"]))
        #expect(!Playback.mayNeedConverting(codecs: ["avc1.640028", "mp4a.40.2"]) && !Playback.mayNeedConverting(codecs: []))
        #expect(Playback.mayNeedConverting(ext: "WEBM") && !Playback.mayNeedConverting(ext: "mp4"))
    }
}
