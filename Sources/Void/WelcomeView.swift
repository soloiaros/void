import SwiftUI

struct WelcomeView: View {
    @ObservedObject var permissions: Permissions
    let finish: () -> Void
    @State private var step = 0

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case 0: page("Drag it in. It's saved.",
                             "Void lives in your menu bar. Start dragging a photo or link in your browser and a small void opens in the corner of the screen. Drop it in, and Void downloads the original.") { Demo(asset: .photo) }
                case 1: page("For a video, drag the address",
                             "Browsers don't let you pick up a playing video. Drag the icon at the left of the address bar, or any link to the video, and Void finds it.") { Demo(asset: .address) }
                default:
                    VStack(alignment: .leading, spacing: 18) {
                        Text("What Void needs").font(.title2.weight(.semibold))
                        ScrollView { PermissionsView(permissions: permissions).padding(.trailing, 8) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            HStack {
                if step > 0 { Button("Back") { step -= 1 } }
                Spacer()
                Button(step < 2 ? "Continue" : "Start using Void") { if step < 2 { step += 1 } else { finish() } }
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 500, height: 450)
    }

    private func page(_ title: String, _ text: String, @ViewBuilder demo: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            demo().frame(maxWidth: .infinity).frame(height: 200)
            Text(title).font(.title2.weight(.semibold)).padding(.top, 8)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A small loop: something is dragged from a page into the void.
private struct Demo: View {
    enum Asset { case photo, address }
    let asset: Asset
    private static let whirl = VoidMetalView.still(pixels: 360, pull: 0.4, radius: 0.95)

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.2) / 3.2
            let travel = min(max((t - 0.15) / 0.45, 0), 1)
            let eased = travel * travel * (3 - 2 * travel)
            let swallowed = min(max((t - 0.6) / 0.12, 0), 1)
            GeometryReader { area in
                let start = CGPoint(x: area.size.width * 0.26, y: area.size.height * (asset == .photo ? 0.5 : 0.24))
                let end = CGPoint(x: area.size.width * 0.8, y: area.size.height * 0.62)
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(.quaternary.opacity(0.6))
                    if let whirl = Self.whirl {
                        Image(decorative: whirl, scale: 2).resizable().frame(width: 120, height: 120)
                            .rotationEffect(.degrees(-t * 360 / 3))
                            .scaleEffect(0.75 + 0.25 * eased - 0.25 * sin(swallowed * .pi))
                            .position(end)
                    }
                    item.scaleEffect(1 - swallowed)
                        .position(x: start.x + (end.x - start.x) * eased, y: start.y + (end.y - start.y) * eased)
                        .opacity(t > 0.95 ? 0 : 1)
                }
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var item: some View {
        switch asset {
        case .photo:
            RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [.orange, .teal], startPoint: .top, endPoint: .bottom))
                .frame(width: 84, height: 60).shadow(radius: 4, y: 2)
        case .address:
            Label("example.com/video", systemImage: "globe").font(.callout).padding(.horizontal, 12).padding(.vertical, 6)
                .background(.background, in: Capsule()).shadow(radius: 3, y: 1)
        }
    }
}
