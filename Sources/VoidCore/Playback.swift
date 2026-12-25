import AVFoundation

/// Makes sure a saved video can be watched. Sites often serve their sharpest version in a format that only browsers play, which
/// on a Mac looks like a broken file. That version is still the one to save, so it is converted, at full size, and only then.
struct Playback: Sendable {
    let ffmpeg: URL

    /// Whether macOS itself can play everything in it. That depends on the Mac, so it is asked instead of guessed.
    /// It doesn't mention sound it can't play, so say when there should be some.
    static func plays(_ file: URL, withSound: Bool = false) async -> Bool {
        let asset = AVURLAsset(url: file)
        guard (try? await asset.load(.isPlayable)) == true, let tracks = try? await asset.load(.tracks) else { return false }
        let media = tracks.filter { [.video, .audio].contains($0.mediaType) }
        guard media.contains(where: { $0.mediaType == .video }) else { return false }
        if withSound, !media.contains(where: { $0.mediaType == .audio }) { return false }
        for track in media where (try? await track.load(.isDecodable)) != true { return false }
        return true
    }

    /// The size it is shown at. What a site says about it isn't always true.
    static func size(of file: URL) async -> CGSize? {
        guard let track = try? await AVURLAsset(url: file).loadTracks(withMediaType: .video).first,
              let (size, turn) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let shown = CGRect(origin: .zero, size: size).applying(turn).size
        return shown.width >= 1 && shown.height >= 1 ? shown : nil
    }

    /// Formats macOS may not play, going by what a site says about them. Only for guessing how long a download will take.
    static func mayNeedConverting(codecs: [String]) -> Bool {
        codecs.contains { codec in ["vp8", "vp08", "vp9", "vp09", "av01", "av1", "opus", "vorbis", "theora", "mp3"].contains { codec.lowercased().hasPrefix($0) } }
    }
    static func mayNeedConverting(ext: String) -> Bool { ["webm", "mkv", "ogv", "ogg", "flv", "avi", "wmv", "ts"].contains(ext.lowercased()) }

    /// What is in a file, as ffmpeg describes it.
    struct Contents: Equatable {
        var video: String?
        var audio: String?
        var isDeep = false      // more than 8 bits for each colour, as in HDR
        var hasOddSides = false // which the usual formats don't allow
        var seconds: Double?

        init(_ description: String) {
            for line in description.split(whereSeparator: \.isNewline) {
                if seconds == nil, let match = line.firstMatch(of: #/Duration: (\d+):(\d+):(\d+(?:\.\d+)?)/#),
                   let hours = Double(match.1), let minutes = Double(match.2), let rest = Double(match.3) {
                    seconds = hours * 3600 + minutes * 60 + rest
                }
                guard line.contains("Stream #"), !line.contains("(attached pic)"), let match = line.firstMatch(of: #/: (Video|Audio): (\w+)/#) else { continue }
                if match.1 == "Audio" {
                    if audio == nil { audio = String(match.2) }
                } else if video == nil {
                    video = String(match.2)
                    isDeep = line.firstMatch(of: #/yuv\w*(10|12)(le|be)|p010|gbrp1[02]/#) != nil
                    if let size = line.firstMatch(of: #/, (\d{2,5})x(\d{2,5})/#), let width = Int(size.1), let height = Int(size.2) {
                        hasOddSides = width % 2 != 0 || height % 2 != 0
                    }
                }
            }
        }
    }

    func contents(of file: URL) async throws -> Contents {
        // It ends with a complaint that there is nothing to do, after saying what is in the file.
        Contents(try await ChildProcess(ffmpeg, ["-hide_banner", "-nostdin", "-i", file.path], environment: [:]).run().errors)
    }

    enum Way: CaseIterable, Sendable { case repack, convert, convertSlowly }

    /// `repack` keeps the picture as it is and only changes what is around it. The last way doesn't need the Mac's own converter.
    static func arguments(_ way: Way, _ contents: Contents) -> [String]? {
        var out = ["-map", "0:V:0", "-map", "0:a:0?", "-map_metadata", "0", "-sn", "-dn"]
        switch way {
        case .repack:
            guard let video = contents.video, ["h264", "hevc"].contains(video) else { return nil }
            out += ["-c:v", "copy"]
            if video == "hevc" { out += ["-tag:v", "hvc1"] }
        case .convert:
            out += ["-c:v", "hevc_videotoolbox", "-allow_sw", "1", "-tag:v", "hvc1"]
            #if arch(arm64)
            out += ["-q:v", "65"]
            #else
            out += ["-b:v", "20M"]
            #endif
            out += contents.isDeep ? ["-profile:v", "main10", "-pix_fmt", "p010le"] : ["-pix_fmt", "nv12"]
        case .convertSlowly:
            out += ["-c:v", "libx264", "-preset", "medium", "-crf", "17", "-pix_fmt", "yuv420p"]
        }
        if way != .repack, contents.hasOddSides { out += ["-vf", "crop=trunc(iw/2)*2:trunc(ih/2)*2"] }
        if let audio = contents.audio { out += ["aac", "alac"].contains(audio) ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "256k"] }
        return out + ["-movflags", "+faststart", "-f", "mp4"]
    }

    enum Result: Equatable, Sendable {
        case fine             // it plays as it is
        case converted(URL)
        case asItIs           // it doesn't play here, and nothing could be done about that
    }

    func madePlayable(_ file: URL, in folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Result {
        let contents = try await contents(of: file)
        let hasSound = contents.audio != nil
        if await Self.plays(file, withSound: hasSound) { return .fine }
        // Not a video at all, whatever the site called it. Better to say so than to leave a file that opens nowhere.
        guard contents.video != nil else { throw contents.audio == nil ? DownloadFailure(.site, "The site sent a damaged video") : DownloadFailure.audioOnly }
        for (index, way) in Way.allCases.enumerated() {
            guard let arguments = Self.arguments(way, contents) else { continue }
            let out = folder.appendingPathComponent("playable-\(index).mp4")
            let result = try await ChildProcess(ffmpeg, ["-hide_banner", "-nostdin", "-y", "-v", "error", "-i", file.path] + arguments
                + ["-progress", "pipe:1", "-nostats", out.path], environment: [:]).run { line in
                if let whole = contents.seconds, whole > 0, line.hasPrefix("out_time_us="), let done = Double(line.dropFirst(12)) {
                    progress(min(max(done / 1_000_000 / whole, 0), 1))
                }
            }
            if result.status == 0, await Self.plays(out, withSound: hasSound) { return .converted(out) }
            try? FileManager.default.removeItem(at: out)
            if result.errors.lowercased().contains("no space left") { throw DownloadFailure(.disk, "The disk is full") }
        }
        return .asItIs
    }
}
