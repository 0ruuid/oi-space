import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit
import OiSpaceKit

struct MarkdownPage: View {
    let title: String
    let source: String
    let save: (String) -> Bool
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var sourceFocused: Bool
    @State private var draft: String
    @State private var saved: String
    @State private var tab = Tab.edit
    @State private var importing = false
    @State private var fileError: String?
    @State private var confirmReplace = false
    @State private var importedSource: String?

    private enum Tab: String, CaseIterable { case edit = "源码", preview = "预览" }

    init(title: String, source: String, save: @escaping (String) -> Bool, close: @escaping () -> Void) {
        self.title = title; self.source = source; self.save = save; self.close = close
        _draft = State(initialValue: source); _saved = State(initialValue: source)
        let env = ProcessInfo.processInfo.environment
        if env["APP_PAGE"] == "markdown-preview", env["APP_SNAPSHOT"] != nil { _tab = State(initialValue: .preview) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("Markdown", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 128)
                Spacer()
                IconButton(icon: "square.and.arrow.down", label: "导入 Markdown") { importing = true }
                IconButton(icon: "square.and.arrow.up", label: "导出 Markdown") { exportMarkdown(draft, title: title) }
                Button { if store() { close() } } label: {
                    Text("完成").font(.system(size: 12, weight: .medium)).padding(.horizontal, 8).frame(height: 28)
                }.buttonStyle(QuietButton()).foregroundStyle(Color.actionBlue).keyboardShortcut("s", modifiers: .command)
            }.padding(.horizontal, 16).frame(height: 44)
            Rectangle().fill(Color.rule).frame(height: 1)
            if tab == .edit {
                TextEditor(text: $draft)
                    .focused($sourceFocused)
                    .font(.system(size: 14, design: .monospaced)).lineSpacing(4)
                    .scrollContentBackground(.hidden).scrollIndicators(.hidden).foregroundStyle(Color.ink)
                    .padding(12).accessibilityLabel("Markdown 源码")
            } else {
                MarkdownPreview(source: draft, dark: scheme == .dark).accessibilityLabel("Markdown 预览")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.page)
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "md") ?? .plainText, .plainText]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let content = try String(contentsOf: url, encoding: .utf8)
                if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = content; tab = .edit }
                else { importedSource = content; confirmReplace = true }
            } catch { fileError = error.localizedDescription }
        }
        .confirmationDialog("导入 Markdown", isPresented: $confirmReplace) {
            Button("追加") {
                if let incoming = importedSource { draft += "\n\n" + incoming; tab = .edit }
            }
            Button("替换正文", role: .destructive) {
                if let incoming = importedSource { draft = incoming; tab = .edit }
            }
            Button("取消", role: .cancel) {}
        }
        .alert("无法读取文件", isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
            Button("关闭") { fileError = nil }
        } message: { Text(fileError ?? "") }
        .onChange(of: isEnabled) { _, enabled in if !enabled { sourceFocused = false } }
        .task(id: draft) {
            do { try await Task.sleep(for: .milliseconds(450)); _ = store() } catch {}
        }
        .onDisappear { _ = store() }
    }

    @discardableResult private func store() -> Bool {
        guard draft != saved else { return true }
        guard save(draft) else { return false }
        saved = draft; return true
    }
}

@MainActor func exportMarkdown(_ content: String, title: String) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
    panel.nameFieldStringValue = title.replacingOccurrences(of: "/", with: "-") + ".md"
    panel.canCreateDirectories = true
    panel.begin { response in
        MainActor.assumeIsolated {
            guard response == .OK, let url = panel.url else { return }
            do { try content.write(to: url, atomically: true, encoding: .utf8) }
            catch { NSAlert(error: error).runModal() }
        }
    }
}

struct StoredMarkdownPreview: View {
    let source: String
    @Environment(\.colorScheme) private var scheme
    var body: some View { MarkdownPreview(source: source, dark: scheme == .dark) }
}

private struct MarkdownPreview: NSViewRepresentable {
    let source: String
    let dark: Bool
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.defaultWebpagePreferences.allowsContentJavaScript = false
        settings.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: settings)
        view.navigationDelegate = context.coordinator
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        guard source != context.coordinator.source || dark != context.coordinator.dark else { return }
        context.coordinator.source = source; context.coordinator.dark = dark
        let body = MarkdownDocument.html(source)
        // Raw HTML and automatic external requests are blocked. Keep remote-image labels readable offline.
        view.loadHTMLString("""
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
        <style>
        html{background:\(dark ? "#191919" : "#fff");color:\(dark ? "#ecebe8" : "#252522");color-scheme:\(dark ? "dark" : "light");}
        body{box-sizing:border-box;max-width:780px;margin:0 auto;padding:48px 48px 80px;font:16px/1.58 -apple-system,sans-serif;overflow-wrap:anywhere;}
        h1,h2,h3,h4,h5,h6{line-height:124%;margin:1.35em 0 .5em}h1:first-child{margin-top:0}p,ul,ol{margin:.65em 0}
        a{color:#4b91d3}a:focus-visible{outline:1px solid #8c8a84;outline-offset:2px}blockquote{margin:1em 0;padding:0 1em;border-left:3px solid #8c8a8466}hr{border:0;border-top:1px solid #8c8a8444;margin:1.5em 0}
        code,pre{font:13px/1.55 Menlo,monospace;background:#8c8a841b;border-radius:5px}code{padding:2px 4px}pre{padding:16px;overflow:auto}pre code{padding:0;background:none}
        table{border-collapse:collapse;margin:1em 0;font-size:14px;display:block;overflow:auto}th,td{border:1px solid #8c8a8444;padding:6px 12px}th{background:#8c8a841b;text-align:left}
        img{max-width:100%;}li:has(input[type=checkbox]){list-style:none}input[type=checkbox]{margin-right:.35em;accent-color:#3b7db9}
        </style></head><body>\(body)</body></html>
        """, baseURL: nil)
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var source: String?
        var dark: Bool?
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, let scheme = url.scheme else { return .cancel }
            if scheme == "about" { return .allow }
            if action.navigationType == .linkActivated, ["http", "https", "mailto"].contains(scheme) { NSWorkspace.shared.open(url) }
            return .cancel
        }
    }
}
