#if BETA
import SwiftUI
import VoidCore

/// Every setting of the shader, changing the void on screen as it is moved. Only beta builds have it.
struct TweaksSection: View {
    @ObservedObject var tweaks: TweakSettings
    @AppStorage("showsTweaks", store: Profile.defaults) private var isOpen = false
    @State private var copies = 0
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { isOpen.toggle() } label: {
                HStack {
                    Text("Shader tweaks (beta)").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { ForEach(Tweak.groups) { group($0) } }
                        .padding(.trailing, 12)
                }
                // Gives way when the display is too short for the whole dropdown.
                .frame(minHeight: 120, idealHeight: 300, maxHeight: 300)
                HStack {
                    Button(isCopied ? "Copied" : "Copy all", action: copyAll)
                    Spacer()
                    Button("Reset to defaults") { tweaks.reset() }.disabled(!tweaks.isChanged)
                }
            }
        }
        .task(id: copies) {
            guard copies > 0 else { return }
            isCopied = true
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { isCopied = false }
        }
    }

    private func group(_ group: TweakGroup) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(group.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(group.tweaks) { TweakRow(tweak: $0, current: tweaks.values[$0], tweaks: tweaks) }
        }
    }

    private func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(tweaks.values.json(build: BuildName.text), forType: .string)
        copies += 1
    }
}

private struct TweakRow: View {
    let tweak: Tweak
    let current: [Float] // passed in, so a row is drawn again when its own value changes, and only then
    let tweaks: TweakSettings

    var body: some View {
        switch tweak.kind {
        case .number(let range):
            HStack(spacing: 8) {
                name
                Slider(value: Binding(get: { value }, set: { set(rounded($0, in: range)) }), in: Double(range.lowerBound)...Double(range.upperBound))
                    .controlSize(.small).labelsHidden().accessibilityLabel(tweak.name)
                // Typed values may be finer than the slider's steps; the setting keeps them in range.
                TextField(tweak.name, value: Binding(get: { value }, set: set), format: .number.precision(.fractionLength(0...3)).grouping(.never))
                    .textFieldStyle(.plain).multilineTextAlignment(.trailing).font(.callout.monospacedDigit())
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 5))
                    .frame(width: 54)
            }
            .help("From \(text(range.lowerBound)) to \(text(range.upperBound)). Default \(text(tweak.standard[0])).")
        case .color:
            ColorPicker(selection: Binding(get: { color }, set: { set($0) }), supportsOpacity: false) { name.frame(maxWidth: .infinity, alignment: .leading) }
        case .toggle:
            Toggle(isOn: Binding(get: { value > 0.5 }, set: { set($0 ? 1 : 0) })) { name.frame(maxWidth: .infinity, alignment: .leading) }
                .toggleStyle(.switch).controlSize(.mini)
        }
    }

    private var name: some View {
        Text(tweak.name).font(.callout).lineLimit(1).frame(width: 128, alignment: .leading)
            .foregroundStyle(current == tweak.standard ? .secondary : .primary)
    }

    private var value: Double { Double(text(current[0])) ?? 0 }
    private func set(_ value: Double) { tweaks.set(tweak, to: [Float(value)]) }

    /// The slider moves in steps a person would type.
    private func rounded(_ value: Double, in range: ClosedRange<Float>) -> Double {
        let step = pow(10, floor(log10(Double(range.upperBound - range.lowerBound) / 200)))
        return (value / step).rounded() * step
    }

    private func text(_ number: Float) -> String { "\(number)" }

    // The shader works in the same colour space, so what the picker shows is what it draws.
    private static let space = CGColorSpace(name: CGColorSpace.displayP3)!
    private var color: CGColor { CGColor(colorSpace: Self.space, components: current.map { CGFloat($0) } + [1])! }
    private func set(_ color: CGColor) {
        guard let parts = color.converted(to: Self.space, intent: .relativeColorimetric, options: nil)?.components, parts.count >= 3 else { return }
        tweaks.set(tweak, to: parts.prefix(3).map { (Float($0) * 1000).rounded() / 1000 })
    }
}
#endif
