# GlassDock

A native macOS 26 Dock replacement built with Liquid Glass. It has profiles, folder stacks, live
indicators, and a config that an AI agent can write for you.

- **Replaces the Dock properly.** The system Dock is hidden safely and restored on quit. Windows
  are pushed out of the dock's way when you zoom, tile or open them. Over full-screen apps it hides
  completely and slides in when you push the pointer against the edge.
- **Profiles.** Each profile is its own dock with its own items, look and behaviour. Switch with
  the in-dock switcher, a two-finger swipe on the dock, ⌃⌥⌘←/→, ⌃⌥⌘1…9 or the menu bar.
- **Stacks.** Downloads (or any folder) as a fan, grid or list, with QuickLook thumbnails. Drag
  files out, drop files in. Open apps that aren't pinned are gathered into one **Open Apps** stack,
  so the dock doesn't grow and shift. Switch back to side-by-side tiles in Settings › Behavior or
  by right-clicking the dock.
- **Indicators.** Now Playing (artwork and controls), battery, CPU (ring, plus a sparkline when expanded), RAM (ring) and a
  clock. Each one is an ordinary dock item: place it, style it compact or expanded, or remove it.
- **Agent configurable.** Download the Agent Kit, give it to any AI with a description of what you
  want, then import its reply. You get a preview, and your current config is backed up first.
- **Hidden gestures.** Scroll up on an app icon to see all its windows (App Exposé). Scroll
  down to hide the app.
- **Focus tint.** The glass subtly takes on the Focus colour while Do Not Disturb, Work, Sleep
  and so on are on.
- **Feels like the Dock.** Magnification, bounce on launch, running indicators, notification
  badges (mirrored from the hidden system Dock), window lists, Keep in Dock, Quit, Show in Finder,
  drag to reorder, and drop files onto apps to open them.

## Requirements

- macOS 26 (Tahoe) or later
- Xcode 26 (Swift 6.2 toolchain)
- Optional: `cmake` (`brew install cmake`) for Now Playing from every app

## Build and run

```bash
git clone <this repo> && cd macos_dock
scripts/bundle.sh                    # builds dist/GlassDock.app
open dist/GlassDock.app
```

For Now Playing from every app (browsers, Podcasts, etc.), not just Music and Spotify:

```bash
scripts/bundle.sh --with-nowplaying
```

To develop in Xcode, open `Package.swift` (File › Open…), pick the **GlassDock** scheme, and
press Run. To run the core unit tests:

```bash
swift test
```

### Keeping the Accessibility permission across rebuilds

macOS normally ties the Accessibility permission of an ad-hoc-signed app to that exact build.
`scripts/bundle.sh` signs with a designated requirement that names only the bundle id
(`dev.glassdock.GlassDock`), so rebuilds keep the permission. If you granted Accessibility to a
build from before this change, remove GlassDock from System Settings › Privacy & Security ›
Accessibility and add it again **once**. GlassDock warns you (alert, ⚠︎ menu bar icon) whenever the
permission is missing.

To sign with a real certificate instead, use `SIGN_IDENTITY="Your Cert Name" scripts/bundle.sh`.

### Install

```bash
cp -R dist/GlassDock.app /Applications/
```

Then turn on **Launch at login** in Settings › General, or in onboarding.

## First launch

Onboarding walks you through four steps:

1. Imports your current Dock apps as the **Main** profile and adds a **Focus** example profile.
2. Asks for Accessibility, which is needed to push windows aside, detect full screen and read badges.
3. Hides the system Dock. Your original settings are saved.
4. Turns on launch at login.

If GlassDock ever crashes while the system Dock is hidden, relaunch GlassDock or run:

```bash
scripts/restore-system-dock.sh
```

## Using it

| Do this | To |
|---|---|
| Click the profile switcher, swipe with two fingers on the dock, or press ⌃⌥⌘←/→ | Switch profile |
| Right-click an app | See its windows, Keep in/Remove from Dock, Add to another profile, Hide, Quit |
| Right-click a stack | Sort, display as fan/grid/list, stack/folder preview |
| Right-click a widget | Switch compact/expanded, media controls |
| Right-click the bar | Profiles, magnification, position, hiding, Settings |
| Drag a tile | Reorder |
| Drop an `.app` or folder on the bar | Pin it |
| Drop files on an app, stack or trash | Open with / move into (⌥ copies) / trash |

## Configuring with an AI agent

1. Go to **Settings › Agent & Import › Download Agent Kit** (or Copy to Clipboard).
2. Give the kit to Claude, ChatGPT or another agent and describe what you want. For example:
   *"Add a Coding profile with Xcode, Terminal, GitHub and CPU/RAM widgets on the left side,
   and make my Main profile's icons bigger."*
3. Use **Import Config File…** or **Paste Agent Reply**. Check the preview, choose *Replace
   everything*, *Add as new profile(s)* or *Replace current profile*, then click Apply.

The kit contains the rules, the [JSON Schema](schema/dock-config.schema.json),
[examples](examples/), your installed apps with their real bundle ids, and your current config.
If the import shows an error, paste it back to the agent and ask it to fix the config.

The config lives at `~/Library/Application Support/GlassDock/config.json`. It's watched, so
editing it by hand (or letting an agent with file access edit it) updates the dock on save.
Backups go in the `Backups/` folder next to it.

## Project layout

```
Package.swift
Sources/DockCore/      Pure Swift: config schema, validation, migration, merge, Agent Kit (also builds on Linux)
Sources/GlassDock/
  App/                 Entry point, AppDelegate (menu bar, hotkeys), AppModel (shared state)
  Dock/                Dock window, bar, tiles, magnification, drag & drop, context menus
  System/              System Dock hiding, window avoidance (AX), full-screen detection, badges, running apps
  Stacks/              Folder stack model and popup (fan/grid/list)
  Indicators/          CPU/RAM, battery, Now Playing services and widget views
  Config/              Config store (save, backups, hot reload)
  Settings/            Settings window, including Agent & Import
  Onboarding/          First-run setup
schema/                JSON Schema (source of truth for agents)
examples/              Example configs
tools/schema-check/    Node: validates examples against the schema, generates Embedded.swift
scripts/               bundle.sh, restore-system-dock.sh
```

See [ARCHITECTURE.md](ARCHITECTURE.md) for a guided tour of how it all works.

## Editing the schema or examples

`schema/` and `examples/` are embedded into the app via a generated Swift file. After editing them:

```bash
cd tools/schema-check && pnpm i && pnpm run all   # validate examples + regenerate Sources/DockCore/Generated/Embedded.swift
```

## Known limitations

- **No public API reserves screen space.** Window pushing relies on Accessibility and corrects
  windows after they move. A zoomed window may flash under the dock for a frame before snapping above it.
- **Now Playing for every app** needs the bundled adapter (`--with-nowplaying`). Without it, only
  Music and Spotify are shown, through AppleScript.
- **The system Dock over full-screen apps.** macOS ignores the autohide delay in full screen, so
  GlassDock keeps the pointer off the screen's last pixel row there (screen corners excluded, and
  not while a mouse button is held). You can turn this off in Settings › General. It needs
  Accessibility.
- **Badges** come from the hidden system Dock's Accessibility tree, so they need Accessibility permission.
- Dragging a tile off the dock doesn't remove it. Use right-click › Remove from Dock.
- Minimized windows go to the hidden system Dock. They're listed (◇) in the app's right-click menu.
