import AppKit
import SwiftUI

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    var rgb: UInt32? {
        guard let color = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        return [color.redComponent, color.greenComponent, color.blueComponent]
            .reduce(0) { ($0 << 8) | UInt32((min(1, max(0, $1)) * 255).rounded()) }
    }
}

struct PaletteButton: View {
    let title: String
    let value: UInt32?
    let fallback: Color
    var previewOpen = false
    let set: (UInt32?) -> Void

    var body: some View {
        ActionMenuButton(accessibilityTitle: title, previewOpen: previewOpen) {
            Image(systemName: "paintpalette").font(.system(size: 13)).foregroundStyle(Color.sub)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        } items: { close in
            ColorPalette(title: title, current: value, fallback: fallback) { set($0); close() }
        }
    }
}

struct ColorPalette: View {
    static let swatches: [(String, UInt32)] = [
        ("石灰", 0x878482), ("粉", 0xDB749C), ("紫", 0x9667B7), ("红", 0xDC4D62),
        ("橙", 0xF17B52), ("黄", 0xDFAB31), ("绿", 0x36A67B), ("青", 0x359CB6), ("靛蓝", 0x686DAD)
    ]
    let title: String
    let current: UInt32?
    let fallback: Color
    let apply: (UInt32?) -> Void
    @State private var hue = 0.06
    @State private var saturation = 0.62
    @State private var brightness = 0.93
    @State private var hex = ""

    private var color: Color { Color(hue: hue, saturation: saturation, brightness: brightness) }
    private var picked: UInt32? { color.rgb }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("默认") { apply(nil) }.buttonStyle(QuietButton()).font(.system(size: 12)).foregroundStyle(Color.sub)
            }
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    LinearGradient(colors: [.white, Color(hue: hue, saturation: 1, brightness: 1)], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    Circle().fill(color).frame(width: 24, height: 24)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2)).shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        .position(x: saturation * geo.size.width, y: (1 - brightness) * geo.size.height) // grid: ok position is the selected color
                }
                .clipShape(RoundedRectangle(cornerRadius: Corners.card))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    saturation = min(1, max(0, event.location.x / max(1, geo.size.width)))
                    brightness = 1 - min(1, max(0, event.location.y / max(1, geo.size.height)))
                    updateHex()
                })
                .accessibilityHidden(true)
            }.frame(height: 140)
            HStack(spacing: 4) {
                ForEach(Self.swatches, id: \.1) { name, rgb in
                    Button { choose(rgb) } label: {
                        Circle().fill(Color(rgb: rgb)).frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(.white.opacity(picked == rgb ? 0.95 : 0.25), lineWidth: 2))
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }.buttonStyle(QuietButton()).help(name).accessibilityLabel(name)
                }
            }
            GeometryReader { geo in
                let width = max(1, geo.size.width - 12)
                ZStack(alignment: .leading) {
                    LinearGradient(colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 0.78, brightness: 0.92) },
                                   startPoint: .leading, endPoint: .trailing)
                        .clipShape(Capsule()).frame(height: 8).padding(.horizontal, 6) // grid: ok hue track inset
                    Circle().fill(Color(hue: hue, saturation: 0.78, brightness: 0.92)).frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2)).offset(x: hue * width) // grid: ok hue knob follows selection
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        hue = min(1, max(0, (event.location.x - 6) / width)); updateHex()
                    })
            }.frame(height: 16).accessibilityElement(children: .ignore).accessibilityLabel("色相")
                .accessibilityValue("\(Int(hue * 360))°").accessibilityAdjustableAction { direction in
                    hue = min(1, max(0, hue + (direction == .increment ? 0.02 : -0.02))); updateHex()
                }
            HStack(spacing: 8) {
                TextField("#RRGGBB", text: $hex).textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                    .padding(8).background(Color.lane, in: RoundedRectangle(cornerRadius: Corners.control))
                    .onSubmit { if let rgb = parseHex() { apply(rgb) } }
                Button { if let rgb = parseHex() { apply(rgb) } } label: {
                    Text("应用").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 28).background(Color.primaryButton, in: RoundedRectangle(cornerRadius: Corners.control))
                }.buttonStyle(QuietButton()).disabled(parseHex() == nil)
            }
        }.padding(12).frame(width: 276).background(Color.menuSurface)
            .foregroundStyle(Color.ink).onAppear { choose(current ?? fallback.rgb ?? 0x3978BE) }
    }

    private func parseHex() -> UInt32? {
        let text = hex.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard text.count == 6 else { return nil }
        return UInt32(text, radix: 16)
    }
    private func choose(_ rgb: UInt32) {
        guard let c = NSColor(Color(rgb: rgb)).usingColorSpace(.sRGB) else { return }
        hue = c.hueComponent; saturation = c.saturationComponent; brightness = c.brightnessComponent
        hex = String(format: "#%06X", rgb)
    }
    private func updateHex() { if let picked { hex = String(format: "#%06X", picked) } }
}
