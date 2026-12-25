// Runs the same download path as a drop, from the command line:  voidcli <folder> <url>...
import Foundation
import VoidCore

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count >= 2, let folderPath = arguments.first else {
    print("usage: voidcli <download folder> <url>...")
    exit(2)
}

Task { @MainActor in
    let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
    let support = FileManager.default.temporaryDirectory.appendingPathComponent("voidcli-\(UUID().uuidString)")
    let manager = DownloadManager(supportFolder: support) { folder }
    for argument in arguments.dropFirst() {
        guard let url = URL(string: argument) else { continue }
        manager.add(DropPayload(link: url))
    }
    while manager.activeCount > 0 { try? await Task.sleep(for: .milliseconds(100)) }
    for record in manager.records.reversed() {
        let size = record.width.map { "\($0)x\(record.height ?? 0)" } ?? "-"
        print([record.status.rawValue, record.mediaType?.rawValue ?? "-", size, (record.isOriginal ? "original" : "NOT original") + (record.isConverted == true ? ", converted" : ""),
               record.failureReason ?? record.displayName].joined(separator: "  |  "))
    }
    try? FileManager.default.removeItem(at: support)
    exit(manager.records.allSatisfy { $0.status == .done } ? 0 : 1)
}
dispatchMain()
