import SwiftUI
import VoidCore

struct WelcomeView: View {
    @ObservedObject var permissions: Permissions
    @ObservedObject var settings: VoidSettings
    let finish: () -> Void

    private var step: Int { min(max(settings.welcomeStep, 0), 2) }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case 0: page("Drag it in. It's saved.",
                             "Void lives in your menu bar. Start dragging a photo or link in your browser and a black hole opens in the corner of the screen. Let go near it, and Void downloads the original.") { VoidDemo(asset: .photo) }
                case 1: page("For a video, drag the address",
                             "Browsers don't let you pick up a playing video. Drag the icon at the left of the address bar, or any link to the video, and Void finds it.") { VoidDemo(asset: .address) }
                default:
                    VStack(alignment: .leading, spacing: 18) {
                        Text("What Void needs").font(.title2.weight(.semibold))
                        ScrollView { PermissionsView(permissions: permissions).padding(.trailing, 8) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            HStack {
                if step > 0 { Button("Back") { settings.welcomeStep = step - 1 } }
                Spacer()
                Button(step < 2 ? "Continue" : "Start using Void") { if step < 2 { settings.welcomeStep = step + 1 } else { finish() } }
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
