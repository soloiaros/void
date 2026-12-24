import SwiftUI

/// What the void is showing on top of the whirlpool.
@MainActor
final class VoidModel: ObservableObject {
    enum Mode: Equatable {
        case hidden
        case placing            // the dropdown is open: drag to move
        case inviting           // a drag has started somewhere
        case hovering           // the drag is over the void
        case swallowing
        case working(Double?)   // nil while the original is being looked for
        case succeeded(original: Bool)
        case failed(String)
    }

    @Published var mode: Mode = .hidden
    @Published var isPointerOver = false
    @Published var diameter: CGFloat = 150
}

struct VoidOverlay: View {
    @ObservedObject var model: VoidModel
    private let pale = Color(red: 0.86, green: 0.91, blue: 0.98)

    var body: some View {
        ZStack {
            switch model.mode {
            case .placing:
                Circle().strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 5])).foregroundStyle(.secondary)
                    .frame(width: model.diameter, height: model.diameter)
                caption("Drag to move").offset(y: model.diameter * 0.34)
            case .working(let value):
                ring(value)
                if model.isPointerOver {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(pale)
                } else if let value {
                    Text("\(Int(value * 100))").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(pale)
                }
            case .succeeded(let original):
                Image(systemName: "checkmark").font(.system(size: 18, weight: .bold)).foregroundStyle(pale)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel(original ? "Saved" : "Saved, not original quality")
            case .failed(let reason):
                Text(reason).font(.callout.weight(.medium)).multilineTextAlignment(.center).lineLimit(3)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: 250)
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.2), value: model.mode)
    }

    private func ring(_ value: Double?) -> some View {
        ZStack {
            Circle().stroke(Color.black.opacity(0.55), lineWidth: 5)
            Circle().stroke(pale.opacity(0.22), lineWidth: 3)
            if let value {
                Circle().trim(from: 0, to: max(value, 0.015)).stroke(pale, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            } else {
                Searching(color: pale)
            }
        }
        .padding(6)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())
    }
}

private struct Searching: View {
    let color: Color
    @State private var turning = false

    var body: some View {
        Circle().trim(from: 0, to: 0.22).stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
    }
}
