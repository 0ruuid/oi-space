import AppKit
import SwiftUI

@MainActor func isCaretSnapshot() -> Bool {
    let env = ProcessInfo.processInfo.environment
    return ["editor-caret", "editor-menu"].contains(env["APP_PAGE"] ?? "") && env["APP_SNAPSHOT"]?.hasPrefix("/tmp/") == true
        && env["APP_STORE"]?.hasPrefix("/tmp/") == true
}

struct WindowSnapshot: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { CaptureView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class CaptureView: NSView {
        private var queued = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let env = ProcessInfo.processInfo.environment
            guard !queued, let window, let path = env["APP_SNAPSHOT"], path.hasPrefix("/tmp/"),
                  env["APP_STORE"]?.hasPrefix("/tmp/") == true else { return }
            queued = true
            NSApp.appearance = NSAppearance(named: env["APP_APPEARANCE"] == "dark" ? .darkAqua : .aqua)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                window.setContentSize(NSSize(width: 1120, height: 720))
                window.center()
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                try? await Task.sleep(for: .milliseconds(300))
                for _ in 0..<3 where !window.isKeyWindow {
                    NSApp.activate(ignoringOtherApps: true)
                    window.makeKeyAndOrderFront(nil)
                    try? await Task.sleep(for: .milliseconds(200))
                }
                let shot = Process()
                shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                shot.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
                do { try shot.run(); shot.waitUntilExit() } catch { exit(1) }
                guard shot.terminationStatus == 0, FileManager.default.fileExists(atPath: path) else { exit(1) }
                let layout = path.replacingOccurrences(of: ".png", with: "-layout.json")
                GridProbes.shared.write(to: layout, window: window.contentView?.bounds.size ?? .zero)
                exit(0)
            }
        }
    }
}
