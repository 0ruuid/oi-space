import AppKit
import SwiftUI

// Fog-informed hierarchy. Values are oi-space tokens, not measured Fog pixels.
enum Corners {
    static let panel: CGFloat = 12
    static let popover: CGFloat = 10
    static let card: CGFloat = 8
    static let navigation: CGFloat = 8
    static let control: CGFloat = 6
}

extension Color {
    static let shell = adaptive(0xF7F6F3, 0x20201E)
    static let page = adaptive(0xFFFFFF, 0x191919)
    static let menuSurface = adaptive(0xFFFFFF, 0x252524)
    static let menuBorder = adaptive(0xE5E3DF, 0x454340)
    static let placeholderInk = adaptive(0x817C73, 0xA7A197)
    static let codePaper = adaptive(0xF7F6F4, 0x252523)
    static let inlineCodePaper = adaptive(0xEEEAE5, 0x37312E)
    static let codeKeyword = adaptive(0x8B4486, 0xD7A4D2)
    static let codeLiteral = adaptive(0xAC4C3A, 0xE5A48C)
    static let codeComment = adaptive(0x666F61, 0xA4AD9D)
    static let quoteRule = adaptive(0x787670, 0xADA9A2)
    static let lane = adaptive(0xF7F6F3, 0x242423)
    static let card = adaptive(0xFFFFFF, 0x2C2C2B)
    static let rule = adaptive(0xE9E7E3, 0x383735)
    static let ink = adaptive(0x252522, 0xECEBE8)
    static let sub = adaptive(0x6F6C67, 0xADA9A2)
    static let actionBlue = adaptive(0x2468AB, 0x8BBCF0)
    static let destructiveButton = adaptive(0xA93432, 0xA63D39)
    static let primaryButton = adaptive(0x2468AB, 0x285F98)
    static let picked = adaptive(0xEBEAE7, 0x323230)
    static let tintBlue = adaptive(0xE7F1FA, 0x26384B)
    static let neutralGroup = adaptive(0xE7E5E1, 0x45423D)
    static let greenGroup = adaptive(0xDDEBE2, 0x2F4739)
    static let greenLane = adaptive(0xF2F7F3, 0x212B25)
    static let greenInk = adaptive(0x38664B, 0xA0CCB1)
    static let blueLane = adaptive(0xF1F6FB, 0x212A33)
    static let sand = adaptive(0xF4E8CD, 0x4C402A)
    static let sandInk = adaptive(0x74571D, 0xE0C484)

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let code = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double((code >> 16) & 255) / 255, green: Double((code >> 8) & 255) / 255, blue: Double(code & 255) / 255, alpha: 1)
        })
    }
}

func boardColumnColors(_ index: Int, rgb: UInt32? = nil) -> (lane: Color, chip: Color, text: Color, dot: Color) {
    if let rgb {
        let chosen = Color(rgb: rgb)
        let text = Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let source = NSColor(chosen).usingColorSpace(.sRGB) ?? .systemBlue
            return source.blended(withFraction: dark ? 0.45 : 0.38, of: dark ? .white : .black) ?? source
        })
        return (chosen.opacity(0.10), chosen.opacity(0.23), text, chosen)
    }
    return switch index % 3 {
    case 1: (Color.blueLane, Color.tintBlue, Color.actionBlue, Color.actionBlue)
    case 2: (Color.greenLane, Color.greenGroup, Color.greenInk, Color.greenInk)
    default: (Color.lane, Color.neutralGroup, Color.sub, Color.sub)
    }
}


enum Motion {
    static let hover = Animation.easeOut(duration: 0.10)
    static let reveal = Animation.smooth(duration: 0.20, extraBounce: 0)
    static let settle = Animation.smooth(duration: 0.16, extraBounce: 0)
    static let workspace = Animation.smooth(duration: 0.24, extraBounce: 0)
}

extension View {
    func pointingCursor(_ enabled: Bool = true) -> some View {
        modifier(PointingCursor(enabled: enabled))
    }
}

private struct PointingCursor: ViewModifier {
    let enabled: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.onContinuousHover { phase in
            switch phase {
            case .active:
                guard isEnabled else { return }
                if enabled { NSCursor.pointingHand.set() }
                else if NSCursor.current == .pointingHand { NSCursor.arrow.set() }
            case .ended:
                if isEnabled, NSCursor.current == .pointingHand { NSCursor.arrow.set() }
            }
        }
    }
}

struct QuietButton: ButtonStyle {
    var hoverFill: Color = .picked
    var fill: Color = .clear
    var showsPointer = true
    func makeBody(configuration: Configuration) -> some View { Surface(configuration: configuration, hoverFill: hoverFill, fill: fill, showsPointer: showsPointer) }
    private struct Surface: View {
        let configuration: Configuration
        let hoverFill: Color
        let fill: Color
        let showsPointer: Bool
        @Environment(\.isEnabled) var isEnabled
        @Environment(\.holdsMenuBackgroundAppearance) var holdsAppearance
        @State var hover = false
        var body: some View {
            configuration.label
                .background(configuration.isPressed || (hover && isEnabled) ? hoverFill : fill,
                            in: RoundedRectangle(cornerRadius: Corners.control))
                .overlay {
                    if configuration.isPressed {
                        RoundedRectangle(cornerRadius: Corners.control).fill(Color.ink.opacity(0.08)).allowsHitTesting(false)
                    }
                }
                .opacity(isEnabled || holdsAppearance ? 1 : 0.4)
                .onHover { hover = $0 }
                .modifier(ButtonPointer(enabled: isEnabled, showsPointer: showsPointer))
        }
    }
}

private struct ButtonPointer: ViewModifier {
    let enabled: Bool
    let showsPointer: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if showsPointer { content.pointingCursor(enabled) } else { content }
    }
}

/// The same compact action hierarchy for the app's editor sheets.
struct SheetButton: View {
    let title: String
    var primary = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 12).frame(height: 28).contentShape(Rectangle())
                .foregroundStyle(primary ? Color.white : Color.ink)
        }.buttonStyle(QuietButton(hoverFill: primary ? Color.primaryButton.opacity(0.88) : .picked,
                                 fill: primary ? .primaryButton : .shell))
    }
}

extension View {
    func sheetFieldSurface() -> some View {
        padding(.horizontal, 8).frame(height: 28)
            .background(Color.shell, in: RoundedRectangle(cornerRadius: Corners.control))
            .overlay(RoundedRectangle(cornerRadius: Corners.control).strokeBorder(Color.rule).allowsHitTesting(false))
    }
}

struct IconButton: View {
    let icon: String
    let label: String
    var foreground: Color = .sub
    var hoverFill: Color = .picked
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .regular)).frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuietButton(hoverFill: hoverFill)).foregroundStyle(foreground).help(label).accessibilityLabel(label)
    }
}
