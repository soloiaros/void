import Foundation
import Testing
@testable import VoidCore

@Suite struct AppHomeTests {
    private let files = FileManager.default
    private let base: URL

    init() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("void-home-\(UUID().uuidString)", isDirectory: true)
        for folder in ["download", "Applications", "trash"] {
            try files.createDirectory(at: base.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
    }

    private func app(_ folder: String, _ text: String) throws -> URL {
        let app = base.appendingPathComponent(folder).appendingPathComponent("Void.app", isDirectory: true)
        try files.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: app.appendingPathComponent("Contents/version"))
        return app
    }

    private func version(_ app: URL) -> String? { try? String(contentsOf: app.appendingPathComponent("Contents/version"), encoding: .utf8) }

    @Test func knowsWhereItBelongs() {
        let folders = [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/Users/someone/Applications")]
        #expect(AppHome.isInstalled(URL(fileURLWithPath: "/Applications/Void.app"), folders: folders))
        #expect(AppHome.isInstalled(URL(fileURLWithPath: "/Applications/Tools/Void.app"), folders: folders))
        #expect(AppHome.isInstalled(URL(fileURLWithPath: "/Users/someone/Applications/Void.app"), folders: folders))
        #expect(!AppHome.isInstalled(URL(fileURLWithPath: "/Volumes/Void/Void.app"), folders: folders))
        #expect(!AppHome.isInstalled(URL(fileURLWithPath: "/Applications Old/Void.app"), folders: folders))
        #expect(!AppHome.isTemporary(files.temporaryDirectory))
    }

    @Test func copiesTheAppAndClearsTheDownloadMark() throws {
        defer { try? files.removeItem(at: base) }
        let source = try app("download", "new"), mark = Array("0083;0;Safari;".utf8)
        for item in [source, source.appendingPathComponent("Contents/version")] {
            #expect(setxattr(item.path, "com.apple.quarantine", mark, mark.count, 0, 0) == 0)
        }
        let home = try AppHome.install(source, into: base.appendingPathComponent("Applications"))
        #expect(version(home) == "new")
        #expect(version(source) == "new", "the one it came from is left alone")
        for item in [home, home.appendingPathComponent("Contents/version")] {
            #expect(getxattr(item.path, "com.apple.quarantine", nil, 0, 0, 0) == -1)
        }
    }

    @Test func movesAnOlderCopyOutOfTheWay() throws {
        defer { try? files.removeItem(at: base) }
        _ = try app("Applications", "old")
        let bin = base.appendingPathComponent("trash/Void.app")
        let home = try AppHome.install(try app("download", "new"), into: base.appendingPathComponent("Applications")) { try files.moveItem(at: $0, to: bin) }
        #expect(version(home) == "new")
        #expect(version(bin) == "old")
    }

    @Test func aFailureLeavesTheOlderCopyInPlace() throws {
        defer { try? files.removeItem(at: base) }
        let old = try app("Applications", "old")
        #expect(throws: (any Error).self) {
            try AppHome.install(try app("download", "new"), into: base.appendingPathComponent("Applications")) { _ in throw CocoaError(.fileWriteNoPermission) }
        }
        #expect(version(old) == "old")
        #expect(try files.contentsOfDirectory(atPath: base.appendingPathComponent("Applications").path) == ["Void.app"], "nothing half-copied is left behind")
        #expect(throws: (any Error).self) { try AppHome.install(base.appendingPathComponent("download/Gone.app"), into: base.appendingPathComponent("Applications")) }
    }
}
