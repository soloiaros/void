import SwiftUI

/// What the void is showing on top of the hole. Progress itself is drawn by the ring of light.
@MainActor
final class VoidModel: ObservableObject {
    enum Mode: Equatable {
        case hidden
        case placing            // the dropdown is open: drag to move
        case inviting           // a drag has started somewhere
        case swallowing
        case working(Double?)   // nil while the original is being looked for
        case succeeded(original: Bool)
        case failed(String)
    }

    @Published var mode: Mode = .hidden
    @Published var isPointerOver = false
    @Published var diameter: CGFloat = 150
    @Published var holeRadius: CGFloat = 28
    @Published var labelShift = CGSize.zero
}

struct VoidOverlay: View {
    @ObservedObject var model: VoidModel
    private let pale = Color(red: 1.0, green: 0.96, blue: 0.90)

    var body: some View {
        ZStack {
            switch model.mode {
            case .placing:
                caption("Drag to move").offset(y: max(model.diameter * 0.5, model.holeRadius + 16))
            case .working(let value):
                if model.isPointerOver {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(pale)
                } else if let value {
                    Text("\(Int(value * 100))").font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(pale)
                }
            case .succeeded(let original):
                Image(systemName: "checkmark").font(.system(size: 16, weight: .bold)).foregroundStyle(pale)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel(original ? "Saved" : "Saved, not original quality")
            case .failed(let reason):
                Text(reason).font(.callout.weight(.medium)).multilineTextAlignment(.center).lineLimit(3)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .frame(maxWidth: 250)
                    .offset(model.labelShift)
            default:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.2), value: model.mode)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())
    }
}
