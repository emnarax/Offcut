import SwiftUI

@main
struct OffcutApp: App {
    @State private var library = ProjectLibrary()
    var body: some Scene {
        WindowGroup {
            HomeView(library: library)
                .preferredColorScheme(.dark)
                .tint(Theme.accent.color)
        }
    }
}

enum Theme {
    static let accent = RGBA(hex: 0xFF4B33)
    static let canvas = RGBA(hex: 0x1B1B1C)     // neutral, so it never tints how a photo looks
    static let panel = RGBA(hex: 0x111112)
    static let raised = RGBA(hex: 0x2A2A2C)
    static let quiet = RGBA(hex: 0xA3A3A8)
}

/// Icon above label, used in every toolbar.
struct ToolButton: View {
    let title: String
    let symbol: String
    var active = false
    var role: ButtonRole?
    let action: () -> Void
    var body: some View {
        Button(role: role, action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 20)).frame(height: 24)
                Text(title).font(.caption2).lineLimit(1)
            }
            .frame(minWidth: 62, minHeight: 56)
            .foregroundStyle(role == .destructive ? Theme.accent.color : (active ? Theme.accent.color : Color.white))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// A slider with its name and value. Double-tap the row to reset it.
struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var reset = 0.0
    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.footnote).foregroundStyle(Theme.quiet.color).frame(width: 82, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
            Slider(value: $value, in: range).accessibilityLabel(title)
            Text("\(Int((value / max(abs(range.lowerBound), range.upperBound) * 100).rounded()))")
                .font(.footnote.monospacedDigit()).frame(width: 38, alignment: .trailing)
        }
        .frame(minHeight: 40)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { value = reset; Haptic.tick() }
    }
}

/// Swatches, the system picker and an eyedropper.
struct ColorRow: View {
    let title: String
    @Binding var color: RGBA
    var editor: Editor?
    static let swatches: [UInt32] = [0xFFFFFF, 0x000000, 0xFF4B33, 0xFF9F1C, 0xFFE14D, 0x4CC96B, 0x1FB6B0, 0x3D7BFF, 0x7A5CFF, 0xFF6FB5, 0x8A5A3C, 0x8E8E93]
    var body: some View {
        HStack(spacing: 10) {
            if !title.isEmpty { Text(title).font(.footnote).foregroundStyle(Theme.quiet.color).frame(width: 82, alignment: .leading) }
            ColorPicker(title, selection: Binding(get: { color.color }, set: { color = RGBA($0) })).labelsHidden()
            if let editor {
                Button { editor.onPick = { color = $0 }; editor.picking = true } label: {
                    Image(systemName: "eyedropper").frame(width: 40, height: 40).foregroundStyle(editor.picking ? Theme.accent.color : Color.white)
                }.buttonStyle(.plain).accessibilityLabel("Pick a color from the photo")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.swatches, id: \.self) { h in
                        let c = RGBA(hex: h)
                        Button { color = c } label: {
                            Circle().fill(c.color).frame(width: 28, height: 28)
                                .overlay(Circle().strokeBorder(Color.white.opacity(color == c ? 1 : 0.25), lineWidth: color == c ? 3 : 1))
                                .frame(width: 36, height: 40)
                        }.buttonStyle(.plain).accessibilityLabel("Color \(String(h, radix: 16))")
                    }
                }
            }
        }
    }
}

/// A row of text chips.
struct Chips<T: Hashable>: View {
    let items: [T]
    let title: (T) -> String
    @Binding var selection: T
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items, id: \.self) { i in
                    Button { selection = i } label: {
                        Text(title(i)).font(.footnote.weight(.medium)).padding(.horizontal, 13).frame(height: 34)
                            .background(selection == i ? Color.white : Theme.raised.color, in: Capsule())
                            .foregroundStyle(selection == i ? Color.black : Color.white)
                            .frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 16)
        }
    }
}
