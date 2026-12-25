import Combine
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The queue and the history. Three downloads run at once; the rest wait in the order they were dropped.
@MainActor
public final class DownloadManager: ObservableObject {
    public static let maxRunning = 3
    public static let historyLimit = 100

    /// Newest first.
    @Published public private(set) var records: [DownloadRecord] = []
    /// 0...1 for running downloads. Missing while the original is still being looked for.
    @Published public private(set) var progress: [UUID: Double] = [:]

    public var onFinish: ((DownloadRecord) -> Void)?

    private let folder: () -> URL
    private let historyFile: URL
    private let web: Web
    private var waiting: [UUID] = []
    /// Posts already read, for the other items of the same drop.
    private var posts: [UUID: ThreadsPost] = [:]
    private var running: [UUID: Task<Void, Never>] = [:]
    private var isClosing = false

    public convenience init(supportFolder: URL = Profile.supportFolder, folder: @escaping () -> URL) {
        self.init(supportFolder: supportFolder, web: Web(), folder: folder)
    }

    init(supportFolder: URL, web: Web, folder: @escaping () -> URL) {
        self.web = web
        self.folder = folder
        historyFile = supportFolder.appendingPathComponent("history.json")
        load()
    }

    public var activeCount: Int { records.count { $0.status.isActive } }

    /// Average over everything queued or running, for the menu bar icon.
    public var overallProgress: Double? {
        let active = records.filter { $0.status.isActive }
        guard !active.isEmpty else { return nil }
        return active.reduce(0) { $0 + (progress[$1.id] ?? 0) } / Double(active.count)
    }

    // MARK: Whole drops

    /// Everything one drop is saving or has saved. `id` is what `add` returned.
    public func drop(_ id: UUID) -> [DownloadRecord] { records.filter { $0.id == id || $0.drop == id } }

    /// 0...1 over the whole drop. Nil while nothing has started to arrive.
    public func progress(ofDrop id: UUID) -> Double? {
        let all = drop(id)
        guard all.contains(where: { progress[$0.id] != nil || !$0.status.isActive }) else { return nil }
        return all.reduce(0) { $0 + ($1.status.isActive ? progress[$1.id] ?? 0 : 1) } / Double(all.count)
    }

    public func outcome(ofDrop id: UUID) -> DropOutcome? { Self.outcome(of: drop(id)) }

    /// Nil while any of it is still going, or when none of it is left in the history.
    public static func outcome(of all: [DownloadRecord]) -> DropOutcome? {
        guard !all.isEmpty, !all.contains(where: { $0.status.isActive }) else { return nil }
        let saved = all.filter { $0.status == .done }
        if let failed = all.first(where: { $0.status == .failed }) {
            let reason = failed.failureReason ?? "The download failed"
            return .failed(all.count == 1 ? reason : "Saved \(saved.count) of \(all.count). \(reason)")
        }
        return saved.count == all.count ? .saved(count: saved.count, original: saved.allSatisfy(\.isOriginal)) : .cancelled
    }

    public func cancelDrop(_ id: UUID) { drop(id).filter { $0.status.isActive }.forEach { cancel($0.id) } }

    /// The first record turned out to be one of several, so the others get their own, next in line.
    private func split(_ id: UUID, into post: ThreadsPost) {
        guard running[id]?.isCancelled == false, let index = records.firstIndex(where: { $0.id == id }), records[index].payload.item == nil else { return }
        records[index].payload.item = 0
        records[index].drop = id
        if let title = post.title { records[index].title = title }
        let others = post.items.indices.dropFirst().map { item in
            var record = DownloadRecord(payload: records[index].payload, createdAt: records[index].createdAt)
            record.payload.item = item
            record.drop = id
            record.title = records[index].title
            return record
        }
        records.insert(contentsOf: others, at: index + 1)
        waiting.insert(contentsOf: others.map(\.id), at: 0)
        others.forEach { posts[$0.id] = post }
        save()
        startNext()
    }

    // MARK: Actions

    @discardableResult
    public func add(_ payload: DropPayload) -> UUID {
        var payload = payload
        if let link = payload.link, let result = SearchResult(link) {
            payload.images.append(result.picture)
            payload.page = result.page
            payload.link = nil
        }
        let record = DownloadRecord(payload: payload)
        records.insert(record, at: 0)
        waiting.append(record.id)
        trim()
        save()
        startNext()
        return record.id
    }

    public func cancel(_ id: UUID) {
        if let index = waiting.firstIndex(of: id) {
            waiting.remove(at: index)
            posts[id] = nil
            finish(id) { $0.status = .cancelled }
        } else {
            // The running task has the last word: if the file landed first, the entry ends as done.
            running[id]?.cancel()
        }
    }

    public func cancelAll() { records.filter { $0.status.isActive }.forEach { cancel($0.id) } }

    /// Stops everything because Void is quitting, and returns once the half-finished files are cleared away.
    /// The entries stay unfinished in the history file, so the next launch says why and offers Retry.
    public func close() async {
        isClosing = true
        let tasks = Array(running.values)
        tasks.forEach { $0.cancel() }
        for task in tasks { await task.value }
    }

    public func retry(_ id: UUID) {
        guard let record = record(id), record.canRetry else { return }
        update(id) {
            $0.status = .queued
            $0.failureKind = nil
            $0.failureReason = nil
            $0.drop = nil // it is on its own now
        }
        waiting.append(id)
        save()
        startNext()
    }

    /// Removes the entry only; the downloaded file stays where it is.
    public func remove(_ id: UUID) {
        cancel(id)
        records.removeAll { $0.id == id }
        save()
    }

    public func clearHistory() {
        records.removeAll { !$0.status.isActive }
        save()
    }

    public func record(_ id: UUID) -> DownloadRecord? { records.first { $0.id == id } }

    // MARK: Running

    private func startNext() {
        while !isClosing, running.count < Self.maxRunning, !waiting.isEmpty {
            let id = waiting.removeFirst()
            guard let record = record(id) else { continue }
            update(id) { $0.status = .downloading }
            var job = DownloadJob(web: web, engine: VideoEngine.locate(), payload: record.payload, destination: folder(), date: record.createdAt)
            job.post = posts.removeValue(forKey: id)
            job.onSeveral = { [weak self] post in await self?.split(id, into: post) }
            let report: @Sendable (Double) -> Void = { [weak self] value in
                Task { @MainActor [weak self] in
                    guard let self, self.running[id] != nil else { return }
                    self.progress[id] = max(value, self.progress[id] ?? 0)
                }
            }
            running[id] = Task { [weak self, job] in
                let result = await job.run(progress: report)
                self?.settle(id, result)
            }
        }
    }

    private func settle(_ id: UUID, _ result: Result<DownloadJob.Output, Error>) {
        running[id] = nil
        progress[id] = nil
        switch result {
        case .success(let output):
            finish(id) {
                $0.status = .done
                $0.site = output.site
                $0.title = output.title
                $0.mediaURL = output.mediaURL
                $0.mediaType = output.type
                $0.filePath = output.file.path
                $0.fileSize = output.size
                $0.width = output.width
                $0.height = output.height
                $0.isOriginal = output.isOriginal
                $0.isConverted = output.isConverted ? true : nil
            }
        case .failure where isClosing: return
        case .failure(let error) where error is CancellationError || (error as? URLError)?.code == .cancelled:
            finish(id) { $0.status = .cancelled }
        case .failure(let error):
            let failure = DownloadJob.describe(error)
            finish(id) {
                $0.status = .failed
                $0.failureKind = failure.kind
                $0.failureReason = failure.message
            }
        }
        startNext()
    }

    private func finish(_ id: UUID, _ change: (inout DownloadRecord) -> Void) {
        update(id, change)
        trim()
        save()
        if let record = record(id) { onFinish?(record) }
    }

    private func update(_ id: UUID, _ change: (inout DownloadRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[index])
    }

    // MARK: History file

    private func trim() {
        while records.count > Self.historyLimit, let last = records.lastIndex(where: { !$0.status.isActive }) {
            records.remove(at: last)
        }
    }

    /// One entry that can't be read, from another version of Void say, must not take the rest with it.
    private struct Entry: Decodable {
        let record: DownloadRecord?
        init(from decoder: Decoder) { record = try? DownloadRecord(from: decoder) }
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: historyFile) else { return }
        guard let entries = try? decoder.decode([Entry].self, from: data) else {
            // Set aside, so the next save doesn't write over it.
            let aside = historyFile.deletingPathExtension().appendingPathExtension("unreadable.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: historyFile, to: aside)
            return
        }
        var saved = entries.compactMap(\.record)
        for index in saved.indices where saved[index].status.isActive {
            saved[index].status = .failed
            saved[index].failureKind = .interrupted
            saved[index].failureReason = "Void quit before this finished"
        }
        records = saved
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(records) else { return }
        try? FileManager.default.createDirectory(at: historyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: historyFile, options: .atomic)
    }
}

/// One download from drop to finished file. Everything is staged outside the download folder,
/// so a cancelled or failed download can never leave a partial file there.
struct DownloadJob: Sendable {
    struct Output: Sendable {
        let file: URL
        let site: String
        let title: String
        let mediaURL: URL?
        let type: MediaType
        let size: Int64
        let width: Int?
        let height: Int?
        let isOriginal: Bool
        var isConverted = false
    }

    let web: Web
    let engine: VideoEngine?
    let payload: DropPayload
    let destination: URL
    let date: Date
    var retryDelays: [Duration] = [.seconds(2), .seconds(4), .seconds(8)]
    var post: ThreadsPost?
    var onSeveral: @Sendable (ThreadsPost) async -> Void = { _ in }

    func run(progress: @escaping @Sendable (Double) -> Void) async -> Result<Output, Error> {
        var delays = retryDelays[...]
        while true {
            do {
                return .success(try await attempt(progress))
            } catch {
                guard !Task.isCancelled else { return .failure(CancellationError()) }
                guard Web.isNetworkLoss(error), let delay = delays.popFirst() else { return .failure(error) }
                do { try await Task.sleep(for: delay) } catch { return .failure(error) }
            }
        }
    }

    private func attempt(_ progress: @escaping @Sendable (Double) -> Void) async throws -> Output {
        let files = FileManager.default
        do { try files.createDirectory(at: destination, withIntermediateDirectories: true) } catch {
            throw DownloadFailure(.disk, "Void can't write to the download folder")
        }
        let staging = try (try? files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true))
            ?? { let url = files.temporaryDirectory.appendingPathComponent("Void-\(UUID().uuidString)")
                 try files.createDirectory(at: url, withIntermediateDirectories: true); return url }()
        defer { try? files.removeItem(at: staging) }

        let found = try await Resolver(web: web, engine: engine, post: post, onSeveral: onSeveral).resolve(payload, folder: staging)
        var staged = staging.appendingPathComponent("media")
        var mime = ""
        var mediaURL: URL?
        // A video that will have to be converted is only halfway there once it has been downloaded.
        let half = { (share: @escaping @Sendable (Double) -> Void) -> @Sendable (Double) -> Void in { share($0 * 0.5) } }
        var isLonger = false
        switch found.media {
        case .image(let url), .file(let url):
            mediaURL = url
            isLonger = found.type == .video && engine?.playback != nil && Playback.mayNeedConverting(ext: url.pathExtension)
            mime = try await web.download(url, referer: found.page, to: staged, progress: isLonger ? half(progress) : progress)
        case .stream(let info):
            guard let engine else { throw DownloadFailure.missingEngine }
            isLonger = engine.playback != nil && Playback.mayNeedConverting(codecs: info.codecs)
            staged = try await engine.download(info, folder: staging, progress: isLonger ? half(progress) : progress)
            mediaURL = found.page
        case .local(let url):
            try files.copyItem(at: url, to: staged)
        case .inline(let data):
            try data.write(to: staged)
        }

        var details = try inspect(staged, found: found, mime: mime, mediaURL: mediaURL)
        var isConverted = false
        if details.type == .video {
            let named = staging.appendingPathComponent("video").appendingPathExtension(details.ext) // macOS goes by the name
            try files.moveItem(at: staged, to: named)
            staged = named
            let isLonger = isLonger
            if let playback = engine?.playback,
               case .converted(let file) = try await playback.madePlayable(staged, in: staging, progress: { if isLonger { progress(0.5 + $0 * 0.5) } }) {
                staged = file
                details.ext = "mp4"
                isConverted = true
            }
            if let size = await Playback.size(of: staged) { (details.width, details.height) = (Int(size.width.rounded()), Int(size.height.rounded())) }
        }
        let page = payload.page ?? found.page ?? payload.sourceURL
        let site = page.map(FileNaming.siteName) ?? "web"
        let title = [payload.isPhoto ? payload.pageTitle : nil, found.title, payload.pageTitle, payload.altText,
                     mediaURL.map(FileNaming.title)].compactMap { $0 }.first { !FileNaming.clean($0).isEmpty }
            ?? details.type.rawValue

        try Task.checkCancellation()
        let base = FileNaming.baseName(site: site, title: title, date: date, part: found.part)
        let file = try place(staged, base: base, ext: details.ext)
        let size = (try? files.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
        return Output(file: file, site: site, title: title, mediaURL: mediaURL, type: details.type, size: size,
                      width: details.width ?? found.width, height: details.height ?? found.height, isOriginal: found.isOriginal, isConverted: isConverted)
    }

    private static let placing = NSLock()

    /// Picking a free name and moving there happen as one step, so downloads that finish together can't take the same name.
    private func place(_ staged: URL, base: String, ext: String) throws -> URL {
        try Self.placing.withLock {
            let target = FileNaming.freeURL(in: destination, base: base, ext: ext)
            try FileManager.default.moveItem(at: staged, to: target)
            return target
        }
    }

    private func inspect(_ file: URL, found: Resolver.Resolution, mime: String, mediaURL: URL?) throws
        -> (type: MediaType, ext: String, width: Int?, height: Int?) {
        if found.type == .video {
            if !file.pathExtension.isEmpty { return (.video, file.pathExtension, nil, nil) }
            guard !mime.contains("html") else { throw DownloadFailure.noMedia }
            let ext = UTType(mimeType: mime)?.preferredFilenameExtension ?? mediaURL?.pathExtension ?? "mp4"
            return (.video, ext, nil, nil)
        }
        if mime.contains("svg") { return (.photo, "svg", nil, nil) }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { throw DownloadFailure.noMedia }
        // Asked before the size: once the size has been read, macOS calls an HDR JPEG a HEIC.
        let type = (CGImageSourceGetType(source) as String?).flatMap { UTType($0) }
        guard let size = Web.pixelSize(source) else { throw DownloadFailure.noMedia }
        let ext = type == .jpeg ? "jpg" : (type?.preferredFilenameExtension ?? "jpg")
        return (CGImageSourceGetCount(source) > 1 && type != .heic ? .animation : .photo, ext, size.width, size.height)
    }

    static func describe(_ error: Error) -> DownloadFailure {
        if let failure = error as? DownloadFailure { return failure }
        if Web.isNetworkLoss(error) { return DownloadFailure(.network, Web.reason(error)) }
        // The real cause is often wrapped inside a more general error.
        let causes = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }
        if causes.contains(where: { $0.domain == NSPOSIXErrorDomain && [ENOSPC, EDQUOT].contains(Int32($0.code))
            || $0.domain == NSCocoaErrorDomain && $0.code == NSFileWriteOutOfSpaceError }) {
            return DownloadFailure(.disk, "The disk is full")
        }
        if error is CocoaError { return DownloadFailure(.disk, "Void can't write to the download folder") }
        switch (error as? URLError)?.code {
        case .cannotCreateFile, .cannotOpenFile, .cannotWriteToFile, .cannotCloseFile, .cannotMoveFile:
            return DownloadFailure(.disk, "Void can't write to the disk")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
            return DownloadFailure(.site, "Void can't connect to that site securely")
        default:
            return DownloadFailure(.site, "The site did not allow the download")
        }
    }
}
