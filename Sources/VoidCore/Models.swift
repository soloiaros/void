import Foundation

public enum MediaType: String, Codable, Sendable {
    case photo, animation, video
}

public enum DownloadStatus: String, Codable, Sendable {
    case queued, downloading, done, failed, cancelled

    public var isActive: Bool { self == .queued || self == .downloading }
}

public enum FailureKind: String, Codable, Sendable {
    case protected, signInRequired, noMedia, network, missingEngine, disk, interrupted, site
}

/// A failure the user can read. `message` is shown on the void and in the history.
public struct DownloadFailure: Error, Equatable, Sendable {
    public let kind: FailureKind
    public let message: String

    public init(_ kind: FailureKind, _ message: String) {
        self.kind = kind
        self.message = message
    }

    public static let protected = DownloadFailure(.protected, "Protected media, can't be saved")
    public static let signIn = DownloadFailure(.signInRequired, "This site needs you to sign in")
    /// The site is rate-limiting or down, so nothing is known about the file yet.
    static let busy = DownloadFailure(.site, "The site is busy, try again in a minute")
    public static let noMedia = DownloadFailure(.noMedia, "No photo or video found there")
    /// X shares the videos in a post with other apps, but not its photos. A photo dragged out of the post works.
    static let photoPost = DownloadFailure(.noMedia, "No video in that post. For a photo, drag the photo itself")
    /// The site answered with a check that only a browser can pass. Void doesn't try to get around it.
    static let browserOnly = DownloadFailure(.site, "This site only opens in a browser. Drag the photo itself")
    /// A page about a song or a podcast. Its cover picture isn't what was asked for, and Void doesn't save audio.
    static let audioOnly = DownloadFailure(.noMedia, "Only audio was found there")
    public static let missingEngine = DownloadFailure(.missingEngine, "Streaming video needs yt-dlp and ffmpeg")
}

/// One image address the page offered, with the width it claimed (from `srcset`), if any.
public struct OfferedImage: Codable, Equatable, Sendable {
    public var url: URL
    public var declaredWidth: Int?

    public init(url: URL, declaredWidth: Int? = nil) {
        self.url = url
        self.declaredWidth = declaredWidth
    }
}

/// What the user dropped, reduced to addresses. Saved with the history entry so Retry can start over from it.
public struct DropPayload: Codable, Equatable, Sendable {
    public var images: [OfferedImage]
    /// The dropped link, tab or address, or the link wrapped around a dropped photo.
    public var link: URL?
    /// The page the drag came from, when known.
    public var page: URL?
    public var pageTitle: String?
    public var altText: String?
    /// The browser's own copy of a dropped photo. Used only when no address can be downloaded.
    public var browserCopy: URL?
    /// A photo the page carries inside itself instead of linking to it. Too large to keep in the history.
    public var inlinePicture: Data?
    /// Which photo or video of a post that has several, counted from 0. Nil means all of them.
    public var item: Int?

    private enum CodingKeys: String, CodingKey { case images, link, page, pageTitle, altText, browserCopy, item }

    public init(images: [OfferedImage] = [], link: URL? = nil, page: URL? = nil,
                pageTitle: String? = nil, altText: String? = nil, browserCopy: URL? = nil) {
        self.images = images
        self.link = link
        self.page = page
        self.pageTitle = pageTitle
        self.altText = altText
        self.browserCopy = browserCopy
    }

    public var hasPicture: Bool { !images.isEmpty || browserCopy != nil || inlinePicture != nil }
    public var isEmpty: Bool { !hasPicture && link == nil }

    /// A thumbnail that links to a video page stands for that video, not for the thumbnail image.
    public var isPhoto: Bool {
        guard hasPicture else { return false }
        if let link, VideoPages.matches(link) { return false }
        return true
    }

    public var sourceURL: URL? {
        isPhoto ? (page ?? link ?? images.first?.url) : (link ?? page ?? images.first?.url)
    }
}

public struct DownloadRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var payload: DropPayload
    public var site: String
    public var title: String
    public var mediaURL: URL?
    public var mediaType: MediaType?
    public var filePath: String?
    public var fileSize: Int64?
    public var width: Int?
    public var height: Int?
    public var isOriginal: Bool
    /// The site's own file doesn't play on this Mac, so this is a copy that does, at the same size.
    public var isConverted: Bool?
    public var status: DownloadStatus
    public var failureKind: FailureKind?
    public var failureReason: String?
    public var createdAt: Date
    /// Shared by everything one drop saved. Nil when the drop was a single file.
    public var drop: UUID?

    public init(id: UUID = UUID(), payload: DropPayload, createdAt: Date = Date()) {
        self.id = id
        self.payload = payload
        self.site = payload.sourceURL.map(FileNaming.siteName) ?? "web"
        self.title = payload.pageTitle ?? payload.altText ?? payload.sourceURL?.absoluteString ?? "Dropped item"
        self.isOriginal = true
        self.status = .queued
        self.createdAt = createdAt
    }

    public var fileURL: URL? { filePath.map { URL(fileURLWithPath: $0) } }
    public var fileExists: Bool { filePath.map { FileManager.default.fileExists(atPath: $0) } ?? false }
    public var displayName: String { fileURL?.lastPathComponent ?? title }

    /// Protected media fails the same way every time, so Retry is not offered for it.
    public var canRetry: Bool {
        switch status {
        case .cancelled: return payload.sourceURL != nil
        case .failed: return failureKind != .protected && payload.sourceURL != nil
        default: return false
        }
    }
}

/// How a whole drop ended, however many files it held.
public enum DropOutcome: Equatable, Sendable {
    case saved(count: Int, original: Bool)
    case failed(String)
    case cancelled
}
