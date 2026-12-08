import AppKit
import AVFoundation
import AVKit
import ImageIO
import LinkPresentation
import OiSpaceKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

extension DocumentEmbed.Kind {
    var label: String {
        switch self { case .image: "图片"; case .video: "视频"; case .bilibili: "哔哩哔哩"; case .youtube: "YouTube"; case .bookmark: "网页卡片" }
    }
    var icon: String {
        switch self { case .image: "photo"; case .video: "film"; case .bilibili: "play.tv"; case .youtube: "play.rectangle"; case .bookmark: "globe" }
    }
    var editorKind: Self { self == .bilibili || self == .youtube ? .video : self }
    var fileType: UTType? { self == .image ? .image : self == .video ? .movie : nil }
}

struct EmbedRequest: Identifiable {
    let id = UUID()
    let kind: DocumentEmbed.Kind
    var original: DocumentEmbed? = nil
}

struct EmbedEditor: View {
    let kind: DocumentEmbed.Kind
    let assets: URL
    let onInsert: (DocumentEmbed) -> Void
    let close: () -> Void
    @FocusState private var focused: Bool
    @State private var link: String
    @State private var error: String?
    @State private var working = false
    @State private var importer = false
    @State private var insertion: Task<Void, Never>?

    init(kind: DocumentEmbed.Kind, original: DocumentEmbed? = nil, assets: URL, close: @escaping () -> Void, onInsert: @escaping (DocumentEmbed) -> Void) {
        self.kind = kind.editorKind; self.assets = assets; self.onInsert = onInsert; self.close = close
        _link = State(initialValue: original?.source?.absoluteString ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("嵌入\(kind.label)", systemImage: kind.icon).font(.title3.bold())
            TextField(kind == .video ? "粘贴 B 站、YouTube 或视频文件链接" : "粘贴链接", text: $link).textFieldStyle(.plain).focused($focused).onSubmit(insertLink)
                .sheetFieldSurface()
                .accessibilityLabel("粘贴链接").disabled(working)
            if let error { Text(error).font(.caption).foregroundStyle(Color.red) }
            HStack(spacing: 8) {
                if kind.fileType != nil {
                    SheetButton(title: "选择本地文件") { importer = true }.disabled(working)
                }
                Spacer(minLength: 0)
                if working { ProgressView().controlSize(.small) }
                SheetButton(title: "取消", action: close)
                SheetButton(title: "插入", primary: true, action: insertLink).keyboardShortcut(.defaultAction)
                    .disabled(working || link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 448)
            .foregroundStyle(Color.ink).focusEffectDisabled().background(NativeFocusAppearance())
            .task { focused = true }
            .onDisappear { insertion?.cancel() }
            .fileImporter(isPresented: $importer, allowedContentTypes: [kind.fileType ?? .data], onCompletion: importFile)
    }

    private func insertLink() {
        guard !working else { return }
        guard let url = DocumentEmbed.webURL(link) else { error = "请输入有效的网页链接"; return }
        error = nil; working = true
        insertion = Task {
            var source = url
            if kind == .video, url.host?.lowercased() == "b23.tv" {
                do {
                    let config = URLSessionConfiguration.ephemeral
                    config.timeoutIntervalForRequest = 6; config.timeoutIntervalForResource = 8
                    let session = URLSession(configuration: config)
                    defer { session.finishTasksAndInvalidate() }
                    var request = URLRequest(url: url); request.httpMethod = "HEAD"
                    let (_, response) = try await session.data(for: request)
                    guard let resolved = response.url, DocumentEmbed.videoProvider(for: resolved) == .bilibili else {
                        if !Task.isCancelled { fail("短链接未指向 B 站视频，请粘贴视频页链接") }
                        return
                    }
                    source = resolved
                } catch { if !Task.isCancelled { fail("无法展开短链接，请粘贴哔哩哔哩视频页链接") }; return }
            }
            guard !Task.isCancelled else { return }
            var embed = DocumentEmbed(kind, source: source)
            if kind == .video {
                guard let video = DocumentEmbed.videoLink(source) else {
                    let provider = DocumentEmbed.videoProvider(for: source)
                    fail(provider.map { "请粘贴有效的\($0.label)视频链接" } ?? "请输入有效的视频链接")
                    return
                }
                embed = video
            }
            if kind == .bookmark {
                let provider = LPMetadataProvider()
                provider.timeout = 5
                // Fetch only on explicit insertion; even an unavailable site has a usable card.
                embed.title = await withCheckedContinuation { continuation in
                    provider.startFetchingMetadata(for: url) { metadata, _ in
                        continuation.resume(returning: metadata?.title)
                    }
                }
            }
            if !Task.isCancelled { insert(embed) }
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        working = true; error = nil
        insertion = Task {
            do {
                let name = try await Self.copyFile(url, into: assets, kind: kind)
                if Task.isCancelled { try? FileManager.default.removeItem(at: assets.appendingPathComponent(name)); return }
                insert(DocumentEmbed(kind, file: name, title: url.lastPathComponent))
            } catch { if !Task.isCancelled { fail("无法导入这个文件") } }
        }
    }

    private func fail(_ message: String) { error = message; working = false }
    private func insert(_ embed: DocumentEmbed) { onInsert(embed); close() }

    nonisolated private static func copyFile(_ source: URL, into directory: URL, kind: DocumentEmbed.Kind) async throws -> String {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              kind != .image || CGImageSourceCreateWithURL(source as CFURL, nil) != nil else { throw CocoaError(.fileReadCorruptFile) }
        if kind == .video {
            let asset = AVURLAsset(url: source)
            guard try await asset.load(.isPlayable), !((try await asset.loadTracks(withMediaType: .video)).isEmpty) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        let suffix = source.pathExtension.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(12)
        let name = UUID().uuidString + (suffix.isEmpty ? "" : "." + suffix)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: directory.appendingPathComponent(name))
        return name
    }
}

struct EmbedFace: View {
    let embed: DocumentEmbed
    let local: URL?
    let edit: () -> Void
    var imageMeasured: (CGFloat) -> Void = { _ in }
    @State private var playing = false
    @State private var picture: NSImage?
    @State private var imageFailed = false
    @State private var playerFailed = false
    @State private var playerReady = false
    private var url: URL? { embed.source ?? local }
    private var title: String { embed.title ?? (embed.kind == .bookmark ? embed.source?.host : nil) ?? embed.kind.label }
    private var isWebVideo: Bool { embed.kind == .youtube || embed.kind == .bilibili }

    var body: some View {
        Group {
            if embed.kind == .image { image }
            else if isWebVideo { webVideo }
            else if embed.kind == .bookmark { framed(bookmark) }
            else { framed(localVideo) }
        }
        .focusEffectDisabled()
        .task(id: url) {
            guard embed.kind == .image, let url else { imageFailed = embed.kind == .image; return }
            let loaded = await Self.loadImage(url)
            guard !Task.isCancelled else { return }
            if let loaded {
                imageMeasured(CGFloat(loaded.height) / CGFloat(loaded.width))
                picture = NSImage(cgImage: loaded, size: .zero)
            } else { imageFailed = true }
        }
    }

    private var image: some View {
        Group {
            if let picture {
                Image(nsImage: picture).resizable().scaledToFit().accessibilityLabel("图片")
            } else if imageFailed {
                placeholder("无法加载图片", icon: "photo.badge.exclamationmark")
            } else { ProgressView().controlSize(.small) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var webVideo: some View {
        Group {
            if let player = embed.playerURL, !playerFailed {
                ProviderPlayer(url: player, kind: embed.kind, ready: { playerReady = true }, failed: { playerFailed = true })
                    .overlay {
                        if !playerReady {
                            Color.shell.overlay { ProgressView().controlSize(.small) }.allowsHitTesting(false)
                        }
                    }
                    .task {
                        do { try await Task.sleep(for: .seconds(16)) } catch { return }
                        if !playerReady { playerFailed = true }
                    }
            } else {
                VStack(spacing: 8) {
                    placeholder("无法加载\(embed.kind.label)播放器", icon: "play.slash")
                    if let url {
                        SheetButton(title: "打开原链接") { NSWorkspace.shared.open(url) }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.shell)
            }
        }.accessibilityLabel("\(embed.kind.label)播放器")
    }

    private var localVideo: some View {
        VStack(spacing: 0) {
            Group {
                if playing, let url {
                    LocalVideoPlayer(url: url)
                } else {
                    Button { playing = true } label: {
                        placeholder("播放视频", icon: "play.circle.fill")
                            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                    }.buttonStyle(.plain).pointingCursor().disabled(url == nil)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.shell)
            HStack(spacing: 8) {
                Image(systemName: embed.kind.icon).foregroundStyle(Color.sub)
                Text(title).lineLimit(1).foregroundStyle(Color.sub)
                Spacer(minLength: 4)
                if playing { IconButton(icon: "stop", label: "关闭播放器") { playing = false } }
                IconButton(icon: "pencil", label: "替换视频", action: edit)
                if let url {
                    IconButton(icon: "arrow.up.right", label: local != nil ? "打开文件" : "打开原链接") { NSWorkspace.shared.open(url) }
                }
            }.font(.system(size: 12)).padding(.horizontal, 8).frame(height: 32)
        }
    }

    private func framed<V: View>(_ view: V) -> some View {
        view.background(Color.page)
            .clipShape(RoundedRectangle(cornerRadius: Corners.card))
            .overlay(RoundedRectangle(cornerRadius: Corners.card).strokeBorder(Color.rule).allowsHitTesting(false))
    }

    private var bookmark: some View {
        HStack(spacing: 0) {
            Button {
                if let url { NSWorkspace.shared.open(url) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "globe").font(.system(size: 18)).foregroundStyle(Color.sub)
                        .frame(width: 36, height: 36).background(Color.shell, in: RoundedRectangle(cornerRadius: Corners.control))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                        Text(url?.absoluteString ?? "").font(.system(size: 11)).foregroundStyle(Color.sub).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.right").font(.system(size: 11)).foregroundStyle(Color.sub)
                }.padding(.horizontal, 12).frame(maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(QuietButton(hoverFill: Color.picked.opacity(0.55)))
            IconButton(icon: "pencil", label: "替换网页链接", action: edit).padding(.trailing, 8)
        }
    }

    private func placeholder(_ label: String, icon: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 32, weight: .light))
            Text(label).font(.system(size: 13, weight: .medium))
        }.foregroundStyle(Color.sub)
    }

    static func height(for kind: DocumentEmbed.Kind, width: CGFloat, imageRatio: CGFloat?) -> CGFloat {
        if kind == .bookmark { return 64 }
        if kind == .image { return imageRatio.map { max(1, (width * $0).rounded()) } ?? 160 }
        let player = max(200, (width * 9 / 16).rounded())
        return kind == .video ? player + 32 : player
    }

    nonisolated private static func loadImage(_ url: URL) async -> CGImage? {
        let source: CGImageSource?
        if url.isFileURL { source = CGImageSourceCreateWithURL(url as CFURL, nil) }
        else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForResource = 15
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }
            guard let (bytes, response) = try? await session.bytes(from: url),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  http.expectedContentLength <= 24_000_000 else { return nil }
            var data = Data()
            do {
                for try await byte in bytes {
                    guard data.count < 24_000_000 else { session.invalidateAndCancel(); return nil }
                    data.append(byte)
                }
            } catch { return nil }
            source = CGImageSourceCreateWithData(data as CFData, nil)
        }
        guard let source else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600
        ] as CFDictionary)
    }
}

private struct LocalVideoPlayer: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView(); view.controlsStyle = .inline
        view.player = AVPlayer(url: url); view.player?.play()
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player?.pause(); view.player = nil }
}

private struct ProviderPlayer: NSViewRepresentable {
    let url: URL
    let kind: DocumentEmbed.Kind
    let ready: () -> Void
    let failed: () -> Void
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        var request = URLRequest(url: url, timeoutInterval: 15)
        if kind == .youtube, let bundle = Bundle.main.bundleIdentifier {
            request.setValue("https://\(bundle.lowercased())", forHTTPHeaderField: "Referer")
        }
        view.load(request)
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) { view.stopLoading(); view.navigationDelegate = nil }
    func makeCoordinator() -> Coordinator { Coordinator(host: url.host, path: url.path, ready: ready, failed: failed) }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let host: String?
        let path: String
        let ready: () -> Void
        let failed: () -> Void
        init(host: String?, path: String, ready: @escaping () -> Void, failed: @escaping () -> Void) {
            self.host = host; self.path = path; self.ready = ready; self.failed = failed
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready()
        }
        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            if response.isForMainFrame, let http = response.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                failed(); return .cancel
            }
            return .allow
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            if (error as NSError).code != NSURLErrorCancelled { failed() }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { failed() }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed() }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if action.targetFrame?.isMainFrame == false { return .allow }
            guard action.targetFrame != nil, let target = action.request.url,
                  target.scheme == "https", target.host == host, target.path == path else { return .cancel }
            return .allow
        }
    }
}
