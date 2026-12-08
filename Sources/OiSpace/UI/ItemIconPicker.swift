import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import OiSpaceKit

struct ItemIconFace<Fallback: View>: View {
    let icon: Library.ItemIcon?
    let size: CGFloat
    let contentSize: CGFloat
    var circularImage = false
    @ViewBuilder var fallback: () -> Fallback

    var body: some View {
        Group {
            switch icon {
            case .emoji(let value):
                Text(value).font(.system(size: contentSize)).fixedSize()
            case .image(let data):
                if let image = NSImage(data: data) {
                    if circularImage {
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: size, height: size).clipShape(Circle())
                    } else {
                        Image(nsImage: image).resizable().scaledToFit()
                            .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size / 5))
                    }
                } else { fallback() }
            case .symbol(let symbol):
                Image(systemName: symbol).font(.system(size: contentSize)).foregroundStyle(Color.actionBlue)
            case nil: fallback()
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct EmojiGrid: View {
    let icon: Library.ItemIcon?
    let choose: (String) -> Void
    @State private var category: Int?

    private static let catalog: [(title: String, emoji: [String])] = {
        guard let url = Bundle.main.url(forResource: "EmojiCatalog", withExtension: "txt"),
              let contents = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return contents.split(separator: "\n").compactMap { line in
            let columns = line.split(separator: "\t", maxSplits: 1)
            guard columns.count == 2 else { return nil }
            return (String(columns[0]), columns[1].split(separator: " ").map(String.init))
        }
    }()

    var body: some View {
        let active = category ?? initialCategory
        if Self.catalog.indices.contains(active) {
            VStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(Self.catalog.indices, id: \.self) { index in
                        Button { category = index } label: {
                            Text(Self.catalog[index].title).font(.system(size: 12, weight: .medium))
                                .frame(maxWidth: .infinity).frame(height: 28).contentShape(Rectangle())
                        }.buttonStyle(QuietButton(fill: active == index ? .picked : .clear))
                            .accessibilityAddTraits(active == index ? .isSelected : [])
                    }
                }
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 10), spacing: 4) {
                        ForEach(Self.catalog[active].emoji, id: \.self) { emoji in
                            let selected = icon == .emoji(emoji)
                            Button { choose(emoji) } label: {
                                Text(emoji).font(.system(size: 21)).frame(maxWidth: .infinity).frame(height: 32)
                                    .contentShape(Rectangle())
                            }.buttonStyle(QuietButton(fill: selected ? .picked : .clear))
                                .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }.padding(8).background(HideNativeScrollTrack())
                }.scrollIndicators(.hidden).frame(height: 224)
                    .background(Color.shell, in: RoundedRectangle(cornerRadius: Corners.card))
                    .id(active)
            }
        }
    }

    private var initialCategory: Int {
        if case .emoji(let value) = icon { Self.catalog.firstIndex { $0.emoji.contains(value) } ?? 0 }
        else { 0 }
    }
}

@MainActor enum IconImagePicker {
    /// A cancelled file dialog leaves the current icon alone; nil denotes an unreadable image.
    static func open(_ completion: @escaping (Data?) -> Void) {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return }
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                          kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceCreateThumbnailWithTransform: true,
                          kCGImageSourceThumbnailMaxPixelSize: 192
                      ] as CFDictionary) else { completion(nil); return }
                completion(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            }
        }
    }
}
