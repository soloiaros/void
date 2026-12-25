import QuickLookThumbnailing
import SwiftUI
import VoidCore

struct DropdownActions {
    var chooseFolder: () -> Void
    var showPermissions: () -> Void
    var setLaunchAtLogin: (Bool) -> Bool
    var launchesAtLogin: () -> Bool
    var bendsScreen: () -> Bool
    var allowBending: () -> Void
    /// How tall the dropdown may be on the display it opens on.
    var room: () -> CGFloat
}

/// Counts how often the dropdown was opened. Its view stays alive in between, so `onAppear` runs only the first time.
@MainActor
final class Openings: ObservableObject {
    @Published var count = 0
}

struct DropdownView: View {
    @ObservedObject var settings: VoidSettings
    @ObservedObject var downloads: DownloadManager
    let tweaks: TweakSettings
    @ObservedObject var openings: Openings
    let actions: DropdownActions
    @State private var showsAll = false
    #if BETA
    @AppStorage("showsTweaks", store: Profile.defaults) private var isTuning = false
    #else
    private let isTuning = false
    #endif
    @State private var launchesAtLogin = false
    @State private var bendsScreen = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !bendsScreen { bendingOffer.padding(.bottom, 12) }
            recent
            Divider().padding(.vertical, 10)
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Void size")
                        Spacer()
                        Picker("Void size", selection: $settings.size) { ForEach(VoidSize.allCases, id: \.self) { Text($0.label) } }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    Text("Drag the void to where you want it. It opens there from now on.").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Save to")
                    Spacer()
                    Text(settings.folder.lastPathComponent).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .help(settings.folder.path)
                    Button("Change…", action: actions.chooseFolder)
                }
            }
            #if BETA
            Divider().padding(.vertical, 10)
            TweaksSection(tweaks: tweaks)
            #endif
            Divider().padding(.vertical, 10)
            VStack(alignment: .leading, spacing: 9) {
                option("Pause Void", $settings.isPaused)
                option("Sounds", $settings.playsSound)
                option("Notifications", $settings.notifies)
                option("Launch at login", Binding(get: { launchesAtLogin }, set: { launchesAtLogin = actions.setLaunchAtLogin($0) }))
            }
            Divider().padding(.vertical, 10)
            HStack {
                Button("Permissions…", action: actions.showPermissions)
                Spacer()
                Button("Quit Void") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 340)
        .frame(maxHeight: actions.room())
        .onChange(of: openings.count, initial: true) {
            launchesAtLogin = actions.launchesAtLogin()
            bendsScreen = actions.bendsScreen()
        }
    }

    /// Without this permission the void is only a hole; bending the screen is most of what makes it one.
    private var bendingOffer: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Let the void bend your screen").fontWeight(.medium)
                Text("Needs Screen Recording. Used only while the void is open. Nothing is saved or sent.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Allow", action: actions.allowBending).buttonStyle(.borderedProminent)
        }
        .padding(10)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 9))
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recent downloads").font(.headline)
                Spacer()
                if downloads.records.contains(where: { !$0.status.isActive }) {
                    Button("Clear history") { downloads.clearHistory() }.buttonStyle(.link).font(.callout)
                }
            }
            if downloads.records.isEmpty {
                Text("Drag a photo or link from your browser. The void opens on its own.")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
            } else if showsAll {
                ScrollView { LazyVStack(spacing: 2) { ForEach(downloads.records) { row($0) } } }.frame(minHeight: 100, idealHeight: 300, maxHeight: 300)
                Button("Show fewer") { showsAll = false }.buttonStyle(.link).font(.callout)
            } else {
                let shown = isTuning ? 2 : 5 // the open tweaks need the room
                VStack(spacing: 2) { ForEach(downloads.records.prefix(shown)) { row($0) } }
                if downloads.records.count > shown {
                    Button("Show all \(downloads.records.count)") { showsAll = true }.buttonStyle(.link).font(.callout)
                }
            }
        }
    }

    private func row(_ record: DownloadRecord) -> some View {
        RecordRow(record: record, progress: downloads.progress[record.id], downloads: downloads, timesOpened: openings.count)
    }

    private func option(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) { Text(title).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).controlSize(.small)
    }
}

private struct RecordRow: View {
    let record: DownloadRecord
    let progress: Double?
    let downloads: DownloadManager
    /// Makes the row look again whether the file is still there each time the dropdown opens.
    let timesOpened: Int
    @State private var isHovered = false
    @State private var thumbnail: NSImage?

    private var isMissing: Bool { record.status == .done && !record.fileExists }
    private var canOpen: Bool { record.status == .done && !isMissing }

    var body: some View {
        HStack(spacing: 10) {
            preview.frame(width: 36, height: 36).clipShape(RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 2) {
                Text(record.displayName).lineLimit(1).truncationMode(.middle)
                detail.font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            buttons
        }
        .padding(5)
        .background(isHovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .gesture(TapGesture(count: 2).onEnded { open() }.exclusively(before: TapGesture().onEnded { reveal() }))
        .contextMenu {
            if canOpen {
                Button("Show in Finder", action: reveal)
                Button("Open", action: open)
            }
            if record.canRetry { Button("Retry") { downloads.retry(record.id) } }
            if record.status.isActive { Button("Cancel") { downloads.cancel(record.id) } }
            else { Button("Remove from history") { downloads.remove(record.id) } }
        }
        .help(canOpen ? "Click to show in Finder, double-click to open" : record.title)
        .task(id: canOpen ? record.filePath : nil) { await loadThumbnail() }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Show in Finder", reveal)
    }

    @ViewBuilder private var detail: some View {
        switch record.status {
        case .queued: Text("Waiting")
        case .downloading:
            if let progress { ProgressView(value: progress).progressViewStyle(.linear).controlSize(.small) }
            else { Text("Finding the original…") }
        case .done:
            if isMissing { Text("File not found") } else {
                HStack(spacing: 5) {
                    Text([record.site, record.fileSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) },
                          record.width.map { "\($0) × \(record.height ?? 0)" }].compactMap { $0 }.joined(separator: " · "))
                    if !record.isOriginal {
                        Text("Not original").padding(.horizontal, 5).background(.orange.opacity(0.22), in: Capsule())
                    }
                    if record.isConverted == true {
                        Text("Converted").padding(.horizontal, 5).background(.primary.opacity(0.1), in: Capsule())
                            .help("The site's own file doesn't play on this Mac, so Void saved a copy that does, at the same size.")
                    }
                }
            }
        case .failed: Text(record.failureReason ?? "Failed").foregroundStyle(.orange).help(record.failureReason ?? "")
        case .cancelled: Text("Cancelled")
        }
    }

    @ViewBuilder private var buttons: some View {
        if record.status.isActive {
            icon("xmark.circle.fill", "Cancel") { downloads.cancel(record.id) }
        } else {
            if record.canRetry { Button("Retry") { downloads.retry(record.id) }.controlSize(.small) }
            if isHovered { icon("minus.circle.fill", "Remove from history") { downloads.remove(record.id) } }
        }
    }

    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).foregroundStyle(.secondary) }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    @ViewBuilder private var preview: some View {
        if let thumbnail {
            Image(nsImage: thumbnail).resizable().scaledToFill()
        } else {
            ZStack {
                Rectangle().fill(.quaternary)
                Image(systemName: record.status == .failed ? "exclamationmark.triangle" : (record.mediaType == .video ? "film" : "photo"))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func reveal() { if canOpen, let url = record.fileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
    private func open() { if canOpen, let url = record.fileURL { NSWorkspace.shared.open(url) } }

    private func loadThumbnail() async {
        guard canOpen, let url = record.fileURL else { return thumbnail = nil }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 36, height: 36), scale: 2, representationTypes: .thumbnail)
        thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }
}
