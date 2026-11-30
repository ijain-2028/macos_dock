import Foundation

public struct InstalledApp: Codable, Equatable, Sendable {
    public var name: String
    public var bundleId: String
    public init(name: String, bundleId: String) { self.name = name; self.bundleId = bundleId }
}

/// Builds the "Agent Kit": a single Markdown file you hand to any AI agent (Claude, ChatGPT, ...)
/// together with a description of the dock you want. It contains everything the agent needs to
/// write a valid config: the rules, the JSON Schema, examples, your real installed apps (so
/// bundle ids are correct) and your current config (so it can make edits instead of starting over).
public enum AgentKit {
    public static func makeDocument(
        current: DockConfig,
        installedApps: [InstalledApp],
        schemaJSON: String = Embedded.schemaJSON,
        examples: [(name: String, json: String)] = Embedded.examples,
        generatedAt: Date = Date()
    ) -> String {
        let currentJSON = (try? ConfigCodec.encodeString(current)) ?? "{}"
        let appsTable = installedApps
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map { "| \($0.name.replacingOccurrences(of: "|", with: "/")) | `\($0.bundleId)` |" }
            .joined(separator: "\n")
        let examplesText = examples.map { "### \($0.name)\n\n```json\n\($0.json)\n```" }.joined(separator: "\n\n")
        let stamp = ISO8601DateFormatter().string(from: generatedAt)

        return """
        # GlassDock Agent Kit

        _Generated \(stamp) · schemaVersion \(DockSchema.currentVersion)_

        ## For you (the human)

        1. Give this whole file to an AI agent, then describe the dock you want. For example: "Make me a Work profile \
        with my coding apps and CPU/RAM widgets, and a Chill profile with Music and an expanded now-playing widget. \
        Keep my current Main profile."
        2. Copy the agent's reply (or save its JSON as a `.json` file).
        3. In GlassDock, open **Settings → Agent & Import → Import Config**. Paste the reply or choose the file, \
        check the preview, then apply. A backup of your current config is saved first.

        ---

        ## Instructions for the AI agent

        You are configuring **GlassDock**, a macOS Dock replacement. Produce a GlassDock config as JSON that \
        follows the schema below and does what the user asks.

        ### Output rules (follow exactly)

        - Reply with **exactly one** fenced ```json code block containing the complete config. Short notes before \
        or after it are fine, but there must be only one JSON block.
        - The top level must be an object with `"schemaVersion": \(DockSchema.currentVersion)` and a `"profiles"` array.
        - **Only use `bundleId` values from the "Installed apps" table below.** Never guess bundle ids. If the user \
        asks for an app that isn't installed, leave it out and say so in your notes.
        - Keep the `id` of profiles and items that already exist in the current config, unless the user asks to remove \
        them. New ids should be short, lowercase and hyphenated (`"work"`, `"folder-projects"`).
        - Unless told otherwise, keep the user's existing profiles and global settings and change only what was asked for.
        - Don't add fields that aren't in the schema (the importer rejects unknown structure).
        - When there's more than one profile, include a `{"type": "profileSwitcher"}` item in **every** profile so the \
        user can switch by clicking.

        ### Concepts

        - **Profile:** a complete, separate dock with its own items, appearance and behaviour. The user switches \
        between profiles with the profileSwitcher item, a two-finger swipe on the dock, or ⌃⌥⌘←/→.
        - **Item types**, in the order they appear on the dock (left to right, or top to bottom):
          - `app` (`bundleId`, optional `label`): a pinned app. It shows a running dot when the app is open.
          - `runningApps`: where running-but-unpinned apps appear. Typically placed after the pinned apps.
          - `folder` (`path`, `display`: auto|fan|grid|list, `sort`: dateAdded|dateModified|name|kind, \
        `preview`: stack|icon, `maxItems`): a stack such as `~/Downloads`.
          - `url` (`url`, `label`, optional SF Symbol `symbol`): opens a website or URL scheme.
          - `widget` (`kind`: nowPlaying|battery|cpu|ram|clock, `style`: compact|expanded): a live indicator. \
        nowPlaying is wide, and expanded widgets are wider still. Use them sparingly, about 2–5 per dock.
          - `separator`, `spacer` (optional `size` in points), `trash`, `profileSwitcher`.
        - **appearance:** `iconSize` (24–128, default 52), `magnification` (bool), `magnificationScale` \
        (1–3, default 1.6), `magnificationRange` (1–6), `glass` (regular = frosted, clear = more see-through), \
        `tint` (hex), `cornerRadius`, `spacing`, `padding`, `labels` (hover|always|never), `indicator` (dot|bar|none).
        - **behavior:** `position` (bottom|left|right), `autohide` (fullscreenOnly = always visible and pushes \
        windows aside, but hides over full-screen apps; never; always), `pushWindows`, `showRunningApps`, \
        `runningAppsDisplay` (stack = unpinned running apps collected in one stack tile, inline = one tile each), \
        `bounceOnLaunch`, `screen` (primary|pointer).
        - **global** (shared by all profiles) includes `scrollAppActions` (scroll up on an app = show its \
        windows, down = hide it) and `focusTint` / `focusTintColor` (tint the glass while a Focus is on).
        - `symbol` and `tint` on a profile give the switcher its look. Use SF Symbol names, e.g. `briefcase.fill`, \
        `house.fill`, `gamecontroller.fill`, `music.note`, `paintbrush.fill`, `terminal.fill`, `book.fill`, `moon.fill`.

        ### Good taste

        - Conventionally Finder comes first and trash comes last, with a separator between apps and \
        folders/widgets.
        - Group related apps together. Around 6–14 pinned apps per profile keeps a dock usable.
        - Use the same `id` for the same app across profiles. That's fine because ids only need to be unique within a profile.

        ## JSON Schema

        ```json
        \(schemaJSON)
        ```

        ## Examples

        \(examplesText)

        ## Installed apps on this Mac

        | Name | bundleId |
        |------|----------|
        \(appsTable)

        ## Current config

        This is what the user has right now. Edit it rather than starting from scratch, unless they ask for something new.

        ```json
        \(currentJSON)
        ```
        """
    }
}
