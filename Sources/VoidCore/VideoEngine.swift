import Foundation
import UniformTypeIdentifiers

/// Finds and downloads streaming video with yt-dlp, joining picture and sound with ffmpeg.
/// yt-dlp refuses DRM-protected media, and Void passes that refusal on.
public struct VideoEngine: Sendable {
    let ytdlp: URL
    let ffmpeg: URL?

    private static let folders = [
        Bundle.main.resourceURL?.appendingPathComponent("bin").path,
        "/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin",
    ].compactMap { $0 }

    public static func locate() -> VideoEngine? {
        func find(_ name: String) -> URL? {
            folders.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
                .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        }
        guard let ytdlp = find("yt-dlp") else { return nil }
        return VideoEngine(ytdlp: ytdlp, ffmpeg: find("ffmpeg"))
    }

    var playback: Playback? { ffmpeg.map(Playback.init) }

    struct Info: Sendable {
        let file: URL
        let title: String?
        let page: URL?
        let isGeneric: Bool
        /// The first of several clips found lying around on an ordinary page, rather than the video a page is about.
        var isOneOfSeveral = false
        let width: Int?
        let height: Int?
        let isOriginal: Bool
        /// Share of the total bytes in each part (picture, then sound).
        let weights: [Double]
        var codecs: [String] = []
    }

    func probe(_ url: URL, folder: URL) async throws -> Info {
        let result = try await ChildProcess(ytdlp, common + [
            "--dump-single-json", "--no-playlist", "--playlist-items", "1", "--format", format, "--", url.absoluteString,
        ], environment: environment).run()
        guard result.status == 0 else { throw Self.failure(result.errors) }
        guard var json = try? JSONSerialization.jsonObject(with: result.output) as? [String: Any] else { throw DownloadFailure.noMedia }
        let isOrdinaryPage = json["extractor_key"] as? String == "Generic"
        let count = json["playlist_count"] as? Int ?? 1
        if let entries = json["entries"] as? [[String: Any]] {
            guard let first = entries.first else { throw DownloadFailure.noMedia }
            json = first
        }

        let all = json["formats"] as? [[String: Any]] ?? []
        if json["_has_drm"] as? Bool == true, json["requested_formats"] == nil, json["url"] == nil { throw DownloadFailure.protected }
        let parts = json["requested_formats"] as? [[String: Any]] ?? [json]
        if let failure = Self.withoutPicture(parts, from: json["extractor_key"] as? String) { throw failure }
        if let picture = Self.picture(json) { throw picture }

        let file = folder.appendingPathComponent("info.json")
        try JSONSerialization.data(withJSONObject: Self.askingForVideo(json)).write(to: file)
        let height = json["height"] as? Int
        let tallest = all.filter { $0["has_drm"] as? Bool != true && ($0["vcodec"] as? String) != "none" }
            .compactMap { $0["height"] as? Int }.max()
        let sizes = parts.map { ($0["filesize"] as? Double) ?? ($0["filesize_approx"] as? Double) ?? 0 }
        let total = sizes.reduce(0, +)
        let weights = parts.count < 2 ? [1] : (sizes.contains(0) ? [0.9, 0.1] : sizes.map { $0 / total })
        return Info(
            file: file, title: json["title"] as? String,
            page: (json["webpage_url"] as? String).flatMap(URL.init(string:)),
            isGeneric: Self.isGeneric(json["extractor_key"] as? String),
            isOneOfSeveral: isOrdinaryPage && count > 1,
            width: json["width"] as? Int, height: height,
            isOriginal: height == nil || tallest == nil || height! >= tallest!, weights: weights,
            codecs: parts.flatMap { [$0["vcodec"], $0["acodec"]].compactMap { $0 as? String } })
    }

    /// Thrown when the page turns out to be about a picture or a GIF. yt-dlp reports those as videos too, with the address of the original.
    struct Picture: Error, Equatable { let url: URL }

    static func picture(_ json: [String: Any]) -> Picture? {
        guard let ext = json["ext"] as? String, UTType(filenameExtension: ext)?.conforms(to: .image) == true else { return nil }
        return (json["url"] as? String).flatMap(URL.init(string:)).map(Picture.init)
    }

    /// yt-dlp asks for everything as if it were a web page, and some sites then send a page about the video instead of the video.
    static func askingForVideo(_ value: Any) -> Any {
        if let list = value as? [Any] { return list.map(askingForVideo) }
        guard var fields = value as? [String: Any] else { return value }
        for (key, inner) in fields {
            if key == "http_headers", var headers = inner as? [String: Any] {
                if (headers["Accept"] as? String)?.hasPrefix("text/html") == true { headers["Accept"] = "*/*" }
                fields[key] = headers
            } else if inner is [Any] || inner is [String: Any] {
                fields[key] = askingForVideo(inner)
            }
        }
        return fields
    }

    /// On a site for music, only having sound is the answer. On an ordinary page it is a clip next to whatever the page is about.
    static func withoutPicture(_ parts: [[String: Any]], from extractor: String?) -> DownloadFailure? {
        guard !parts.contains(where: { ($0["vcodec"] as? String) != "none" }) else { return nil }
        return isGeneric(extractor) ? .noMedia : .audioOnly
    }

    private static func isGeneric(_ extractor: String?) -> Bool { ["Generic", "HTML5MediaEmbed"].contains(extractor) }

    func download(_ info: Info, folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if info.weights.count > 1, ffmpeg == nil { throw DownloadFailure.missingEngine }
        let meter = PartMeter(weights: info.weights)
        let result = try await ChildProcess(ytdlp, common + [
            "--load-info-json", info.file.path, "--format", format,
            "--output", folder.appendingPathComponent("media.%(ext)s").path,
            "--progress", "--newline", "--no-simulate",
            "--progress-template", "download:VOID|%(progress.status)s|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s",
            "--print", "after_move:VOIDFILE|%(filepath)s",
        ], environment: environment).run { line in
            if let value = meter.read(line) { progress(value) }
        }
        guard result.status == 0 else { throw Self.failure(result.errors) }
        let lines = String(decoding: result.output, as: UTF8.self).split(separator: "\n")
        guard let line = lines.last(where: { $0.hasPrefix("VOIDFILE|") }) else { throw DownloadFailure.noMedia }
        return URL(fileURLWithPath: String(line.dropFirst("VOIDFILE|".count)))
    }

    /// Best picture plus best sound, joined without re-encoding.
    let format = "bv*+ba/b"

    var common: [String] {
        var out = ["--ignore-config", "--no-warnings", "--no-cache-dir", "--socket-timeout", "20", "--retries", "3",
                   // Resolution decides; between equal resolutions prefer the one a Mac plays as it is.
                   // Not the bitrate: sites get it wrong. X calls a 1.5 Mbps file 10 Mbps.
                   "--format-sort", "res,fps,vcodec:h265,acodec:aac,ext"]
        if let ffmpeg { out += ["--ffmpeg-location", ffmpeg.path] }
        return out
    }

    private var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (Self.folders + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        return env
    }

    static func failure(_ errors: String) -> DownloadFailure {
        let text = errors.lowercased()
        func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }
        if has("drm") { return .protected }
        if has("could be found in this tweet") || (has("[twitter]") && has("is not a video")) { return .photoPost }
        if has("sign in", "log in", "login", "logged-in", "--cookies", "private video", "account", "members-only") { return .signIn }
        if has("unsupported url", "no video", "there is no", "no media", "no formats", "is not a valid url") { return .noMedia }
        if has("timed out", "failed to resolve", "nodename nor servname", "network is", "connection reset", "connection refused",
               "connection aborted", "temporary failure", "internet connection") {
            return DownloadFailure(.network, "The network connection was lost")
        }
        if has("not available in your country", "geo") { return DownloadFailure(.site, "The site blocks this video in your region") }
        if has("no space left") { return DownloadFailure(.disk, "The disk is full") }
        if has("http error 404", "not found", "removed", "unavailable") { return DownloadFailure(.noMedia, "The video is no longer there") }
        return DownloadFailure(.site, "The site did not allow the download")
    }
}

/// Turns per-part progress lines into one 0...1 value that never moves backwards.
private final class PartMeter: @unchecked Sendable {
    private let weights: [Double]
    private var part = 0
    private var best = 0.0

    init(weights: [Double]) { self.weights = weights }

    func read(_ line: String) -> Double? {
        let fields = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 5, fields[0] == "VOID" else { return nil }
        let before = weights.prefix(part).reduce(0, +)
        let weight = part < weights.count ? weights[part] : 0
        var share = 0.0
        if fields[1] == "finished" {
            share = 1
            part += 1
        } else if let done = Double(fields[2]), let total = Double(fields[3]) ?? Double(fields[4]), total > 0 {
            share = min(done / total, 1)
        }
        best = max(best, min(before + weight * share, 1))
        return best
    }
}

/// Runs a helper program, streaming its output. Cancelling the task interrupts it and waits for it to exit.
final class ChildProcess: @unchecked Sendable {
    struct Result { let status: Int32; let output: Data; let errors: String }

    private let process = Process()
    private let lock = NSLock()
    private var cancelled = false

    init(_ program: URL, _ arguments: [String], environment: [String: String]) {
        process.executableURL = program
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
    }

    func run(onLine: (@Sendable (String) -> Void)? = nil) async throws -> Result {
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Result, Error>) in
                start(onLine: onLine, continuation)
            }
        } onCancel: { stop() }
        try Task.checkCancellation()
        return result
    }

    private func start(onLine: (@Sendable (String) -> Void)?, _ continuation: CheckedContinuation<Result, Error>) {
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err

        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return continuation.resume(throwing: CancellationError()) }
        // Told by the system when it ends. Waiting with waitUntilExit can miss a program that ends quickly, and then never returns.
        let group = DispatchGroup()
        group.enter()
        process.terminationHandler = { _ in group.leave() }
        do { try process.run() } catch {
            group.leave()
            return continuation.resume(throwing: DownloadFailure.missingEngine)
        }

        let output = Box(), errors = Box()
        DispatchQueue.global().async(group: group) {
            var pending = Data()
            while case let chunk = out.fileHandleForReading.availableData, !chunk.isEmpty {
                output.data.append(chunk)
                guard let onLine else { continue }
                pending.append(chunk)
                while let end = pending.firstIndex(of: 10) {
                    onLine(String(decoding: pending[pending.startIndex..<end], as: UTF8.self))
                    pending = Data(pending[pending.index(after: end)...])
                }
            }
        }
        DispatchQueue.global().async(group: group) { errors.data = err.fileHandleForReading.readDataToEndOfFile() }
        group.notify(queue: .global()) { [process] in
            continuation.resume(returning: Result(status: process.terminationStatus, output: output.data,
                                                  errors: String(decoding: errors.data, as: UTF8.self)))
        }
    }

    private func stop() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        guard process.isRunning else { return }
        process.interrupt()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [process] in
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    private final class Box: @unchecked Sendable { var data = Data() }
}
