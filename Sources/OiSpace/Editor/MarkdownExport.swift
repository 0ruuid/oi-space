import AppKit
import UniformTypeIdentifiers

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
