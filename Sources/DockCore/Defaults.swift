import Foundation

extension DockConfig {
    /// Apps used when the system Dock layout can't be read.
    public static let fallbackApps = [
        "com.apple.finder", "com.apple.Safari", "com.apple.mail", "com.apple.MobileSMS",
        "com.apple.Music", "com.apple.Notes", "com.apple.systempreferences",
    ]

    /// The config created on first launch.
    /// - Parameter pinnedBundleIds: apps imported from the user's current system Dock.
    public static func makeDefault(pinnedBundleIds: [String] = fallbackApps) -> DockConfig {
        var apps = pinnedBundleIds
        // Like the real Dock, Finder always comes first.
        apps.removeAll { $0 == "com.apple.finder" }
        apps.insert("com.apple.finder", at: 0)

        let main = Profile(
            id: "main",
            name: "Main",
            symbol: "house.fill",
            items: apps.map { DockItem.app($0) } + [
                .runningApps,
                .separator,
                .folder("~/Downloads", display: .auto, sort: .dateAdded),
                .widget(.nowPlaying),
                .widget(.battery),
                .widget(.cpu),
                .widget(.ram),
                .profileSwitcher,
                .trash,
            ]
        )

        var focusAppearance = Appearance()
        focusAppearance.iconSize = 48
        focusAppearance.magnificationScale = 1.4
        var focusBehavior = Behavior()
        focusBehavior.showRunningApps = false

        let focus = Profile(
            id: "focus",
            name: "Focus",
            symbol: "moon.fill",
            tint: "#8E7CFF",
            items: [
                .app("com.apple.finder"),
                .app("com.apple.Notes"),
                .app("com.apple.Safari"),
                .separator,
                .widget(.clock),
                .widget(.nowPlaying, style: .expanded),
                .profileSwitcher,
                .trash,
            ],
            appearance: focusAppearance,
            behavior: focusBehavior
        )

        return DockConfig(activeProfileId: main.id, profiles: [main, focus])
    }
}
