import AppKit
import SwiftUI
import OiSpaceKit

@main struct OiSpaceApp: App {
    @State private var store: WorkspaceStore
    @State private var settings = SettingsSelection()
    @AppStorage("workspaceAppearance") private var appearance: SpaceAppearance = .system
    private let env = ProcessInfo.processInfo.environment

    init() {
        let env = ProcessInfo.processInfo.environment
        let base = URL.applicationSupportDirectory.appending(path: "OiSpace", directoryHint: .isDirectory)
        let override = env["APP_STORE"].flatMap { $0.hasPrefix("/tmp/") ? URL(fileURLWithPath: $0) : nil }
        _store = State(initialValue: WorkspaceStore(url: override ?? base.appending(path: "Workspace.json")) {
            guard override != nil, env["APP_PAGE"] != "empty",
                  env["APP_SNAPSHOT"] != nil || env["APP_SEED"] == "1" else { return Library() }
            return SnapshotFixture.library(page: env["APP_PAGE"], snapshots: env["APP_SNAPSHOT"] != nil)
        })
    }

    var body: some Scene {
        // A primary Window scene quits with its window. Keep the workspace running after close.
        WindowGroup("oi-space", id: "main") {
            ContentView(store: store, appearance: $appearance, selectSettings: { id in
                settings.section = id == nil ? .general : .spaces
                settings.space = id
            })
                .focusEffectDisabled()
                .background(NativeFocusAppearance())
                .preferredColorScheme(env["APP_APPEARANCE"] == "dark" ? .dark : env["APP_APPEARANCE"] == "light" ? .light : appearance.scheme)
                .frame(minWidth: 760, minHeight: 520)
                .background {
                    if !isCaretSnapshot() {
                        Color.clear.noInitialFocus { window in
                            guard env["APP_STORE"] == nil, env["APP_SNAPSHOT"] == nil else { return }
                            WorkspaceWindowSize.migrateLegacyDefault(window)
                        }
                    }
                }
                .background(WindowSnapshot())
        }
        .defaultWindowPlacement { _, context in
            WindowPlacement(size: WorkspaceWindowSize.preferred(in: context.defaultDisplay.visibleRect))
        }
        .windowStyle(.hiddenTitleBar)
        .commands { CommandGroup(replacing: .newItem) {} }
        Settings {
            SettingsPage(store: store, appearance: $appearance, selection: settings)
                .preferredColorScheme(appearance.scheme)
        }
    }
}
