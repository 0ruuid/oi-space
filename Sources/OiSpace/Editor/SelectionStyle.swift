import AppKit
import SwiftUI

@MainActor func makeEditorPanel(in parent: NSWindow) -> NSPanel {
    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear
    panel.hasShadow = true; panel.hidesOnDeactivate = true
    parent.addChildWindow(panel, ordered: .above)
    return panel
}

@MainActor func installSelectionPanel(_ panel: NSPanel, content: AnyView, anchor: NSRect, in parent: NSWindow) {
    let host = NSHostingView(rootView: content.focusEffectDisabled())
    panel.contentView = host
    let size = host.fittingSize
    let screen = (parent.screen ?? NSScreen.main)?.visibleFrame ?? parent.frame
    let x = min(max(screen.minX + 8, anchor.minX), screen.maxX - size.width - 8)
    let above = anchor.maxY + 8
    let y = above + size.height <= screen.maxY - 8 ? above : max(screen.minY + 8, anchor.minY - size.height - 8)
    panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
    if parent.isVisible { panel.orderFront(nil) }
}

struct InlineStyleButton: View {
    let glyph: String
    let label: String
    var underlined = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(glyph).font(.system(size: 13, weight: .semibold))
                .underline(underlined)
                .foregroundStyle(Color.sub)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }.buttonStyle(QuietButton()).help(label).accessibilityLabel(label)
    }
}

struct InlineColorChoices: View {
    let title: String
    let apply: (UInt32?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.sub)
                Spacer()
                Button("恢复默认") { apply(nil) }.buttonStyle(QuietButton()).font(.system(size: 12))
            }
            HStack(spacing: 4) {
                ForEach(ColorPalette.swatches, id: \.1) { name, rgb in
                    Button { apply(rgb) } label: {
                        Circle().fill(Color(rgb: rgb)).frame(width: 16, height: 16)
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }.buttonStyle(QuietButton()).help(name).accessibilityLabel(name)
                }
            }
        }.padding(8).frame(width: 264)
            .background(Color.menuSurface, in: RoundedRectangle(cornerRadius: Corners.popover))
            .overlay(RoundedRectangle(cornerRadius: Corners.popover).strokeBorder(Color.menuBorder).allowsHitTesting(false))
    }
}

extension NSAttributedString.Key {
    static let inlineCodeChip = Self("OiSpace.inlineCodeChip")
    static let inlineCodeTint = Self("OiSpace.inlineCodeTint")
}

/// Give code a real typographic gutter without adding characters to the document.
extension NSMutableAttributedString {
    func spaceInlineCode(in range: NSRange) {
        var spans: [NSRange] = []
        enumerateAttribute(.inlineCodeChip, in: range) { value, run, _ in
            guard value as? Bool == true else { return }
            if let last = spans.last, NSMaxRange(last) == run.location {
                spans[spans.count - 1].length += run.length
            } else { spans.append(run) }
        }
        let source = string as NSString
        for span in spans {
            let end = NSMaxRange(span)
            if span.location > range.location {
                let previous = source.rangeOfComposedCharacterSequence(at: span.location - 1)
                if source.substring(with: previous).rangeOfCharacter(from: .whitespacesAndNewlines) == nil {
                    addAttribute(.kern, value: InlineCodeLayoutManager.boundarySpace, range: previous)
                }
            }
            if end < NSMaxRange(range) {
                let last = source.rangeOfComposedCharacterSequence(at: end - 1)
                addAttribute(.kern, value: InlineCodeLayoutManager.boundarySpace, range: last)
            }
        }
    }
}

/// The visual chip tracks glyph advances, not the full width of a selected paragraph.
final class InlineCodeLayoutManager: NSLayoutManager {
    static let boundarySpace: CGFloat = 6
    private static let padding: CGFloat = 2.5

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        drawCodeChips(in: glyphsToShow, at: origin)
        // Keep native selection and marked-text feedback above the chip.
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }

    private func drawCodeChips(in visible: NSRange, at origin: NSPoint) {
        guard visible.length > 0, let storage = textStorage,
              let container = textContainer(forGlyphAt: visible.location, effectiveRange: nil) else { return }
        let characters = characterRange(forGlyphRange: visible, actualGlyphRange: nil)
        storage.enumerateAttribute(.inlineCodeChip, in: characters) { value, range, _ in
            guard value as? Bool == true else { return }
            storage.enumerateAttribute(.inlineCodeTint, in: range) { tint, segment, _ in
                self.drawCodeChip(segment, color: tint as? NSColor ?? NSColor(Color.inlineCodePaper),
                                  visible: visible, in: container, origin: origin)
            }
        }
    }

    private func drawCodeChip(_ range: NSRange, color: NSColor, visible: NSRange, in container: NSTextContainer, origin: NSPoint) {
        guard let storage = textStorage else { return }
        let source = storage.string as NSString
        let glyphs = NSIntersectionRange(glyphRange(forCharacterRange: range, actualCharacterRange: nil), visible)
        guard glyphs.length > 0 else { return }
        enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, lineRange, _ in
            let part = self.characterRange(forGlyphRange: NSIntersectionRange(glyphs, lineRange), actualGlyphRange: nil)
            var end = NSMaxRange(part)
            while end > part.location, let scalar = UnicodeScalar(source.character(at: end - 1)), CharacterSet.newlines.contains(scalar) { end -= 1 }
            guard end > part.location else { return }
            let textGlyphs = self.glyphRange(forCharacterRange: NSRange(location: part.location, length: end - part.location), actualCharacterRange: nil)
            let rect = self.boundingRect(forGlyphRange: textGlyphs, in: container)
            let reachesBoundary = end < storage.length
                && (storage.attribute(.kern, at: end - 1, effectiveRange: nil) as? NSNumber)?.doubleValue == Self.boundarySpace
            let right = min(fragment.maxX + Self.padding, rect.maxX - (reachesBoundary ? Self.boundarySpace : 0) + Self.padding)
            // Do not draw into the marker gutter when code begins the line.
            let left = max(-Self.padding, rect.minX - Self.padding)
            guard right > left else { return }
            let font = storage.attribute(.font, at: part.location, effectiveRange: nil) as? NSFont ?? .monospacedSystemFont(ofSize: 13, weight: .regular)
            let height = max(1, min(fragment.height - 2, font.ascender - font.descender + 3))
            let baseline = fragment.minY + self.location(forGlyphAt: textGlyphs.location).y
            let top = max(fragment.minY + 1, min(baseline - font.ascender - 1, fragment.maxY - height - 1))
            let chip = NSRect(x: left + origin.x, y: top + origin.y, width: right - left, height: height)
            color.setFill()
            NSBezierPath(roundedRect: chip, xRadius: 3, yRadius: 3).fill()
        }
    }
}
