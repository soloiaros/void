import Foundation

/// Finds the best file behind a drop.
struct Resolver: Sendable {
    enum Media: Sendable {
        case image(URL)
        case file(URL)
        case stream(VideoEngine.Info)
        case local(URL)
        case inline(Data)
    }

    struct Resolution: Sendable {
        var media: Media
        var type: MediaType
        var isOriginal: Bool
        var title: String?
        var page: URL?
        var width: Int?
        var height: Int?
        /// "2 of 4", for one of several from the same post.
        var part: String?
    }

    let web: Web
    let engine: VideoEngine?
    /// The post, when it was already read for another item of the same drop.
    var post: ThreadsPost?
    /// Called when a drop turns out to hold several photos or videos. This resolver goes on with the first.
    var onSeveral: @Sendable (ThreadsPost) async -> Void = { _ in }

    func resolve(_ payload: DropPayload, folder: URL) async throws -> Resolution {
        if let found = try await threads(payload) { return found }
        if payload.isPhoto { return try await photo(payload) }
        guard let link = payload.link ?? payload.page else { throw DownloadFailure.noMedia }
        return try await page(link, folder: folder)
    }

    // MARK: Threads

    /// Nil when the drop isn't from a Threads post, or is a picture that isn't part of it (someone's profile photo, say).
    private func threads(_ payload: DropPayload) async throws -> Resolution? {
        guard let (code, page) = [payload.link, payload.page].compactMap({ $0.flatMap(ThreadsPost.address) }).first else { return nil }
        var post = self.post
        do { if post == nil { post = try await web.open(page, headers: ThreadsPost.headers).html.flatMap { ThreadsPost(html: $0, code: code) } } } catch {
            // The dropped picture itself can still be saved without its page.
            if payload.images.isEmpty || error is CancellationError || Web.isNetworkLoss(error) { throw error }
            return nil
        }

        // A dropped picture means that picture; a link means everything in the post.
        if !payload.images.isEmpty {
            guard let post, let item = post.items.first(where: { item in payload.images.contains { item.shows($0.url) } }) else { return nil }
            return try await file(for: item, title: post.title, page: page)
        }
        guard let post else { throw DownloadFailure(.noMedia, "That post is gone, or needs a sign-in") }
        let index = payload.item ?? 0
        guard post.items.indices.contains(index) else { throw DownloadFailure.noMedia }
        if payload.item == nil, post.items.count > 1 { await onSeveral(post) }
        var found = try await file(for: post.items[index], title: post.title, page: page)
        if post.items.count > 1 { found.part = "\(index + 1) of \(post.items.count)" }
        return found
    }

    private func file(for item: ThreadsPost.Item, title: String?, page: URL) async throws -> Resolution {
        guard let video = item.video else { return try await largest(of: item.pictures, page: page, title: title) }
        return Resolution(media: .file(video), type: .video, isOriginal: true, title: title, page: page, width: item.width, height: item.height)
    }

    // MARK: Photos

    private func photo(_ payload: DropPayload) async throws -> Resolution {
        var offered = payload.images
        // A thumbnail that links straight to an image file is a lightbox link to the full-size photo.
        if let link = payload.link, Self.isImageFile(link) { offered.append(OfferedImage(url: link)) }
        do {
            async let title = pageTitle(payload)
            var found = try await largest(of: offered, page: payload.page ?? payload.link, title: nil)
            found.title = await title ?? payload.altText
            return found
        } catch {
            if error is CancellationError || Web.isNetworkLoss(error) { throw error }
            let media: Media
            if let copy = payload.browserCopy, FileManager.default.fileExists(atPath: copy.path) { media = .local(copy) }
            else if let picture = payload.inlinePicture { media = .inline(picture) } else { throw error }
            return Resolution(media: media, type: .photo, isOriginal: payload.images.isEmpty,
                              title: payload.pageTitle ?? payload.altText, page: payload.page ?? payload.link)
        }
    }

    /// The browser usually says which page a photo is on but not what it is called.
    private func pageTitle(_ payload: DropPayload) async -> String? {
        if let title = payload.pageTitle { return title }
        guard let page = payload.page, let opened = try? await web.open(page), let scan = opened.html.map(HTMLScan.init),
              let title = scan.meta("og:title").first ?? scan.title else { return nil }
        // Without the user's sign-in some sites answer with a gate instead of the page. Its title says nothing about the photo.
        let gate = #"\b(log ?in|sign ?(in|up)|just a moment|access denied|attention required|are you a robot|captcha)\b"#
        let isGate = title.range(of: gate, options: [.regularExpression, .caseInsensitive]) != nil
        return isGate || title.lowercased() == FileNaming.siteName(page) ? nil : title
    }

    /// Measures every address the page offers, plus the likely full-size ones, and keeps the one with the most pixels.
    /// `photosOnly` passes over drawings and anything small, for pages that don't say which picture is the main one.
    private func largest(of offered: [OfferedImage], page: URL?, title: String?, photosOnly: Bool = false) async throws -> Resolution {
        var candidates: [OfferedImage] = []
        func add(_ image: OfferedImage) {
            if !candidates.contains(where: { $0.url == image.url }) { candidates.append(image) }
        }
        let byWidth = offered.sorted { ($0.declaredWidth ?? 0) > ($1.declaredWidth ?? 0) }
        for image in byWidth.prefix(3) + offered.suffix(1) { OriginalImage.guesses(for: image.url).forEach { add(OfferedImage(url: $0)) } }
        byWidth.forEach(add)
        candidates = Array(candidates.prefix(14))
        guard !candidates.isEmpty else { throw DownloadFailure.noMedia }

        let results = await withTaskGroup(of: (Int, Result<Web.ImageInfo, Error>).self) { group in
            var out: [Int: Result<Web.ImageInfo, Error>] = [:]
            // A few at a time: sites answer a burst of requests by refusing them.
            for (index, candidate) in candidates.enumerated() {
                if index >= 3, let (done, result) = await group.next() { out[done] = result }
                group.addTask {
                    do { return (index, .success(try await web.measure(candidate.url, referer: page))) }
                    catch { return (index, .failure(error)) }
                }
            }
            for await (index, result) in group { out[index] = result }
            return out
        }
        try Task.checkCancellation()

        var best: (index: Int, info: Web.ImageInfo)?
        for index in candidates.indices {
            if photosOnly, case .success(let info) = results[index], info.isVector || min(info.width, info.height) < 150 { continue }
            if case .success(let info) = results[index], info.area > (best?.info.area ?? 0) { best = (index, info) }
        }
        guard let best else {
            let errors = results.values.compactMap { result -> Error? in if case .failure(let error) = result { error } else { nil } }
            throw errors.first(where: Web.isNetworkLoss) ?? errors.first { $0 is DownloadFailure } ?? DownloadFailure.noMedia
        }
        let missedLarger = candidates.indices.contains { index in
            guard case .failure(let error) = results[index] else { return false }
            if let width = candidates[index].declaredWidth { return width > best.info.width }
            // A better guess that was never really answered might exist, so the photo can't be called original.
            return index < best.index && ((error as? DownloadFailure) == .busy || Web.isNetworkLoss(error))
        }
        let vector = best.info.isVector
        return Resolution(media: .image(candidates[best.index].url), type: .photo, isOriginal: !missedLarger, title: title, page: page,
                          width: vector ? nil : best.info.width, height: vector ? nil : best.info.height)
    }

    // MARK: Pages, links and tabs

    private func page(_ link: URL, folder: URL) async throws -> Resolution {
        if Self.isImageFile(link) {
            // Not every address ending in .jpg is a picture (some are pages about one), so a miss here is not final.
            do { return try await largest(of: [OfferedImage(url: link)], page: nil, title: nil) } catch {
                if error is CancellationError || Web.isNetworkLoss(error) { throw error }
            }
        }

        let opened: Result<Web.Page, Error>
        // The engine takes a few seconds to answer, so it starts while the page itself is loading.
        let probe = Task { [engine] () throws -> VideoEngine.Info in
            guard let engine else { throw DownloadFailure.missingEngine }
            return try await engine.probe(link, folder: folder)
        }
        do { opened = .success(try await web.open(link)) } catch { opened = .failure(error) }

        if case .success(let page) = opened, page.html == nil {
            probe.cancel()
            if page.mime.hasPrefix("image/") {
                return try await largest(of: [OfferedImage(url: page.url)], page: nil, title: nil)
            }
            if page.mime.hasPrefix("video/") {
                return Resolution(media: .file(page.url), type: .video, isOriginal: true, page: page.url)
            }
            // Anything else (a playlist file, say) is left for the engine to recognise.
            if !page.mime.contains("mpegurl"), !page.mime.contains("dash") { throw DownloadFailure.noMedia }
            return try await stream(engine.orThrow().probe(link, folder: folder), pageTitle: nil, link: link)
        }

        let scan = (try? opened.get().html).flatMap { $0 }.map(HTMLScan.init)
        let base = (try? opened.get().url) ?? link
        let title = scan.flatMap { $0.meta("og:title").first ?? $0.title }

        let found: Result<VideoEngine.Info, Error>
        do {
            found = .success(try await withTaskCancellationHandler { try await probe.value } onCancel: { probe.cancel() })
        } catch { found = .failure(error) }
        try Task.checkCancellation()

        if case .success(let info) = found {
            if let scan, Self.isAboutAPhoto(scan, clip: info) {
                do { return try await mainPhoto(scan, base: base, title: title) } catch {
                    if error is CancellationError || Web.isNetworkLoss(error) { throw error }
                }
            }
            return stream(info, pageTitle: title, link: link)
        }
        guard case .failure(let engineError) = found else { throw DownloadFailure.noMedia }
        if let picture = engineError as? VideoEngine.Picture {
            do { return try await largest(of: [OfferedImage(url: picture.url)], page: base, title: title) } catch {
                if error is CancellationError || Web.isNetworkLoss(error) { throw error }
            }
        }
        let engineFailure = engineError as? DownloadFailure
        // Falling back to a preview picture would hide the real answer for these.
        if let engineFailure, engineFailure.kind == .protected || engineFailure == .audioOnly { throw engineFailure }

        guard let scan else {
            // The page's own error tells a missing site from a missing connection.
            if case .failure(let error) = opened, Web.isNetworkLoss(error) || error as? DownloadFailure == .browserOnly { throw error }
            if let engineFailure, [.signInRequired, .network].contains(engineFailure.kind) { throw engineFailure }
            if case .failure(let error) = opened { throw error }
            throw DownloadFailure.noMedia
        }

        let videos = Self.videoFiles(scan, base: base)
        if let video = videos.first {
            return Resolution(media: .file(video), type: .video, isOriginal: true, title: title, page: base)
        }
        if VideoPages.matches(link) || scan.meta("og:type").contains(where: { $0.hasPrefix("video") }) {
            throw engineFailure ?? DownloadFailure.noMedia
        }

        do {
            return try await mainPhoto(scan, base: base, title: title)
        } catch let failure as DownloadFailure where failure.kind == .noMedia {
            // Nothing to save: the engine's reason ("needs sign-in", "network lost") says more than "nothing found".
            if let engineFailure, [.signInRequired, .network].contains(engineFailure.kind) || engineFailure == .photoPost { throw engineFailure }
            throw failure
        }
    }

    private func stream(_ info: VideoEngine.Info, pageTitle: String?, link: URL) -> Resolution {
        Resolution(media: .stream(info), type: .video, isOriginal: info.isOriginal,
                   title: info.isGeneric ? (pageTitle ?? info.title) : (info.title ?? pageTitle),
                   page: info.page ?? link, width: info.width, height: info.height)
    }

    /// The page's main photo is the one it names for previews; its full-size file is usually an <img> on the same page.
    private func mainPhoto(_ scan: HTMLScan, base: URL, title: String?) async throws -> Resolution {
        let previews = (scan.meta("og:image", "og:image:url", "og:image:secure_url", "twitter:image", "twitter:image:src")
            + scan.linkedData(type: "ImageObject", key: "contentUrl") + scan.linkedData(type: "ImageObject", key: "url"))
            .compactMap { HTMLScan.webURL($0, base: base) }
        let onPage: [OfferedImage] = scan.tags.filter { $0.name == "img" || $0.name == "source" }.flatMap { tag -> [OfferedImage] in
            var out = (tag["srcset"] ?? tag["data-srcset"]).map { HTMLScan.srcset($0, base: base) } ?? []
            if tag.name == "img", let src = (tag["data-src"] ?? tag["src"]).flatMap({ HTMLScan.webURL($0, base: base) }) {
                out.append(OfferedImage(url: src))
            }
            return out
        }
        let linked = scan.tags.filter { $0.name == "a" }.compactMap { $0["href"].flatMap { HTMLScan.webURL($0, base: base) } }
            .filter(Self.isImageFile).map { OfferedImage(url: $0) }

        guard let main = previews.first else {
            let widest = onPage.sorted { ($0.declaredWidth ?? 0) > ($1.declaredWidth ?? 0) }
            return try await largest(of: Array(widest.prefix(8) + linked.prefix(3)), page: base, title: title, photosOnly: true)
        }
        let stem = Self.stem(main)
        let same = (onPage + linked).filter { Self.stem($0.url) == stem }
        var result = try await largest(of: [OfferedImage(url: main)] + same, page: base, title: title)
        // With nothing but the preview picture to go on, there may well be a larger file that the page didn't reveal.
        if case .image(let chosen) = result.media, chosen == main, same.isEmpty { result.isOriginal = false }
        return result
    }

    /// An article with a few clips in it names a photo as its main picture, and no video.
    static func isAboutAPhoto(_ scan: HTMLScan, clip: VideoEngine.Info) -> Bool {
        clip.isOneOfSeveral && !scan.meta("og:image", "og:image:url", "twitter:image").isEmpty
            && scan.meta("og:video", "og:video:url", "og:video:secure_url", "twitter:player").isEmpty
            && !scan.meta("og:type").contains { $0.hasPrefix("video") }
    }

    /// The page's own video first, and of the sizes it comes in, the largest.
    static func videoFiles(_ scan: HTMLScan, base: URL) -> [URL] {
        var players: [[HTMLScan.Tag]] = []
        for tag in scan.tags {
            if tag.name == "video" { players.append(tag["src"] == nil ? [] : [tag]) }
            if tag.name == "source", tag["src"] != nil { if players.isEmpty { players.append([tag]) } else { players[players.count - 1].append(tag) } }
        }
        let files = players.flatMap { player in
            player.enumerated().sorted { (declaredHeight($0.element), -$0.offset) > (declaredHeight($1.element), -$1.offset) }.map(\.element)
        }
        let named = scan.meta("og:video:secure_url", "og:video:url", "og:video", "twitter:player:stream")
            + scan.linkedData(type: "VideoObject", key: "contentUrl")
            + files.compactMap { $0["src"] }
        return named.compactMap { HTMLScan.webURL($0, base: base) }
            .filter { ["mp4", "m4v", "mov", "webm", "ogv"].contains($0.pathExtension.lowercased()) }
    }

    /// Sites write the size of each version in their own way: height="720", res="720", label="720p", data-width="1280".
    private static func declaredHeight(_ tag: HTMLScan.Tag) -> Int {
        guard tag.name == "source" else { return 0 } // on the player itself it is the size of the player
        func number(_ keys: String...) -> Int? {
            keys.lazy.compactMap { tag[$0]?.firstMatch(of: #/\d{3,4}/#).flatMap { Int($0.output) } }.first
        }
        return number("data-height", "height", "res", "data-res", "size", "label", "title") ?? number("data-width", "width").map { $0 * 9 / 16 } ?? 0
    }

    static func isImageFile(_ url: URL) -> Bool {
        ["jpg", "jpeg", "png", "gif", "webp", "avif", "heic", "tif", "tiff", "svg", "bmp"].contains(url.pathExtension.lowercased())
    }

    /// "photo-300x200.jpg", "photo_1200x.jpg" and "photo.png" all share the stem "photo".
    static func stem(_ url: URL) -> String {
        let last = OriginalImage.guesses(for: url).last ?? url
        return last.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: #"^\d{2,5}px-|([-_@]\d{2,5}(x\d{0,5}|w|px)?)+$"#, with: "", options: .regularExpression).lowercased()
    }
}

private extension Optional where Wrapped == VideoEngine {
    func orThrow() throws -> VideoEngine {
        guard let self else { throw DownloadFailure.missingEngine }
        return self
    }
}
