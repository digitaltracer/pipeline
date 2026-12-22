import AppIntents

/// The actions Siri, Spotlight and Shortcuts offer without any setup.
struct PipelineAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ImportIntoPipelineIntent(),
            phrases: [
                "Import into \(.applicationName)",
                "Add an import to \(.applicationName)",
                "Review an import in \(.applicationName)"
            ],
            shortTitle: "Import into Pipeline",
            systemImageName: "square.and.arrow.down"
        )
        AppShortcut(
            intent: ShowWaitingImportsIntent(),
            phrases: [
                "Show imports waiting in \(.applicationName)",
                "Show \(.applicationName) imports",
                "Review waiting imports in \(.applicationName)"
            ],
            shortTitle: "Waiting Imports",
            systemImageName: "tray"
        )
        AppShortcut(
            intent: OpenApplicationIntent(),
            phrases: [
                "Open \(\.$target) in \(.applicationName)",
                "Show \(\.$target) in \(.applicationName)",
                "Open an application in \(.applicationName)"
            ],
            shortTitle: "Open Application",
            systemImageName: "briefcase"
        )
    }

    static let shortcutTileColor: ShortcutTileColor = .grayBlue
}
