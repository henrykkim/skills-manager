import SkillsManagerCore
import Sparkle
import SwiftUI

@main
struct SkillsManagerApp: App {
    @State private var store = InventoryStore()
    @State private var usage = UsageStore()
    @State private var sourceUpdates = SourceUpdatesModel(
        paths: ClaudePaths(), github: URLSessionGitHubClient(), runner: ShellCommandRunner())
    /// Sparkle's standard updater: checks on its own schedule (release builds
    /// only — see SU_AUTOMATIC_CHECKS) and always asks before installing.
    /// Off in sandbox mode: it reads and writes the real app's settings.
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: !ClaudePaths().isSandboxed, updaterDelegate: nil, userDriverDelegate: nil)

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environment(store)
                .environment(usage)
                .environment(sourceUpdates)
                .task {
                    store.onReload = { usage.refresh() }
                    store.onScopeChange = { usage.setScope($0) }
                    store.onManualRefresh = { sourceUpdates.checkIfDue(.manual) }
                    sourceUpdates.onAnnounce = { SourceUpdatesNotifier.shared.announce(title: $0, body: $1) }
                    // Touch the notifier so its UNUserNotificationCenter delegate is set before any notification click arrives.
                    _ = SourceUpdatesNotifier.shared
                    store.start()
                    sourceUpdates.start()
                }
                .frame(minWidth: 760, minHeight: 480)
        }
        // Reload is automatic (FSEvents); ⌘R is a manual fallback.
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesView(updater: updaterController.updater)
            }
            CommandGroup(replacing: .newItem) {
                Button("Install…") { NotificationCenter.default.post(name: .showInstallSheet, object: nil) }
                    .keyboardShortcut("n")
                Button("Add Folder…") { NotificationCenter.default.post(name: .showAddFolder, object: nil) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                if !store.recommendations.isEmpty {
                    Divider()
                    Button("Recommended…") { NotificationCenter.default.post(name: .showRecommendations, object: nil) }
                }
            }
            CommandGroup(after: .toolbar) {
                Button("Refresh") { store.refresh() }
                    .keyboardShortcut("r")
                    .disabled(store.isLoading)
            }
        }

        Settings {
            SettingsView(updater: updaterController.updater).environment(usage)
        }
    }
}
