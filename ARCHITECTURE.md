# How GlassDock works

This is a guided tour for learning the codebase. Read it top to bottom once, then use it as a map.

## The big picture

```
                ┌──────────────────────────── AppModel (@Observable) ────────────────────────────┐
config.json ⇄ ConfigStore      RunningAppsModel  SystemStats  Battery  NowPlaying  Badges  Fullscreen
                │                                                                               │
                └───────────────┬──────────────────────────────┬───────────────────────────────┘
                                │ SwiftUI reads properties      │ controllers observe changes
                                ▼                               ▼
                       DockRootView → DockBarView → tiles   DockWindowController (NSPanel, size, show/hide)
                       SettingsView, StackView              WindowAvoidanceManager (AX), SystemDockController
```

- **DockCore** (`Sources/DockCore`) is plain Swift with no AppKit. It defines the config format
  and the logic around it. Because it's pure, it's easy to unit-test, and it compiles on Linux too.
- **GlassDock** (`Sources/GlassDock`) is the Mac app. AppKit handles windows, system integration
  and the Accessibility API. SwiftUI draws everything you see.

## 1. The config is the single source of truth

`DockCore/Config.swift` defines `DockConfig → [Profile] → [DockItem]`, plus `Appearance`,
`Behavior` and `GlobalSettings`. Everything flows from it:

- The **dock UI** renders `model.activeProfile`.
- The **Settings UI** edits it through `Binding`s (see `profileBinding` in `SettingsWindow.swift`).
- **Agents** write it as JSON, following `schema/dock-config.schema.json`.
- **ConfigStore** saves it 0.4 s after any change (debounced) and reloads it when the file changes on disk.

Two Swift techniques worth studying in `Config.swift`:

1. **Defaults everywhere.** Each `init(from:)` uses `c.value(.key, default)`, a tiny helper
   around `decodeIfPresent`. A config can then omit any field, which makes hand-written and
   agent-written configs forgiving.
2. **Tagged unions.** A dock item is `{"type": "folder", "path": "~/Downloads"}` in JSON and
   `DockItem.Content.folder(FolderItem)` in Swift. The custom `init(from:)` reads `type` first,
   then decodes the matching payload *from the same decoder*.

The import pipeline is `ConfigCodec.decode(text:)`, which runs extract JSON (even from Markdown)
→ `ConfigMigrator` (upgrade old versions, wrap bare profiles) → decode → `ConfigValidator`
(errors block the import, warnings don't) → `ConfigMerge` (replace all / add / replace active)
→ `ConfigDiff` (preview text).

## 2. Observation: how the UI stays in sync

`AppModel`, `ConfigStore` and every service are marked `@Observable`. When a SwiftUI view's
`body` reads `model.stats.cpu`, SwiftUI remembers that dependency and re-renders the view when
`cpu` changes. There's no `@Published` and no Combine.

AppKit code can't use SwiftUI's automatic tracking, so `Extensions.swift` has a small
`observe(read:onChange:)` helper built on `withObservationTracking`. `DockWindowController` uses
it to re-layout whenever the active profile, running apps or full-screen state change.

## 3. The dock window (`Dock/DockWindowController.swift`)

The dock is an `NSPanel` with these properties:

| Property | Why |
|---|---|
| `.nonactivatingPanel` | Clicking the dock doesn't take focus from your current app |
| level = `CGWindowLevelForKey(.dockWindow)` | Same layer as the real Dock |
| `.canJoinAllSpaces`, `.stationary` | On every desktop, unaffected by Mission Control |
| `.fullScreenAuxiliary` | Can appear over full-screen apps |
| `FirstMouseHostingView` | The first click works even though the panel never becomes key |

**Sizing.** When idle, the window is exactly the size of the glass bar, so its transparent parts
never block clicks on the windows behind it. On hover it grows (keeping the bar fixed) to make
room for magnified icons and labels. `DockLayout.maxMagnifiedExtra` works out how much room that
needs by sampling the magnification curve. Shrinking is delayed until the bar's own animation
finishes.

**Visibility.** `shouldAutohide` combines the profile's `autohide` mode with
`FullscreenDetector.isFullscreen`. `EdgeRevealMonitor` (a global mouse monitor) reveals the dock
when the pointer rests against the edge, and in "follow the pointer" mode moves the dock to
another display.

## 4. Replacing the system Dock

- **`SystemDockController`** runs `defaults write com.apple.dock autohide-delay 1000` and then
  `killall Dock`. It saves your original values first, which doubles as a crash marker, and
  restores them on quit.
- **`WindowAvoidanceManager`** does the "push windows out of the way" part. macOS only reserves
  space for the real Dock, so we do it ourselves:
  1. `AXObserverCreate` for every regular app, listening for window created/moved/resized.
  2. On each event, if a standard window overlaps the reserved strip, shrink and/or move it.
  3. Skip while a mouse button is down, so the user can still drag windows over the dock (the real
     Dock allows that too). Zoom, tiling and new windows happen with the button up, so they get corrected.

  The C callback can't capture `self`, so `self` travels through the `refcon` pointer using
  `Unmanaged`. The same pattern shows up in `BatteryService` (IOKit) and `HotKeys` (Carbon).
- **`DockBadgeReader`** reads the hidden system Dock's Accessibility tree (`AXStatusLabel`) to
  mirror notification badges, since no public API exposes them.

## 5. The bar, tiles and magnification (`Dock/DockBarView.swift`, `Dock/DockLayout.swift`)

`DockLayout.tiles` expands the profile's items into visible tiles. Running-but-unpinned apps go
at the `runningApps` placeholder, either as one `.runningStack` tile (`behavior.runningAppsDisplay
= stack`, the default) or as one tile each (`inline`). The stack opens through the same
`StackPanelController` as folder stacks, with `RunningAppsStackView` as its content.

Magnification is a cosine bump around the pointer (`Magnification.scale`). Each tile's width is
`baseExtent × scale`. Its height stays one icon, so the scaled icon overflows *upwards* out of
the bar (the double `.frame(..., alignment: .bottom)` trick). Changes to the pointer drive a
spring animation, which is what makes it feel fluid.

Profile switching changes `activeProfileId` inside `withAnimation`. The tile row has
`.id(profile.id)`, so SwiftUI treats it as a new view and runs the slide and fade transition. The
glass background isn't re-created, so it smoothly resizes between the two docks.

Glass comes from macOS 26's `.glassEffect(_:in:)`. The bar, labels, the HUD and the switcher all
sit inside one `GlassEffectContainer`, which lets nearby glass shapes blend together.

## 6. Stacks (`Stacks/`)

`FolderStackModel` lists a folder on a background queue and watches it with a
`DispatchSource` file-system source. Bursts of events are coalesced. QuickLook thumbnails come
in asynchronously. `StackPanelController` shows the popup in its own transparent panel next to
the tile, and closes it on any outside click (global and local event monitors) or on Esc.

## 7. Indicators (`Indicators/`)

| Service | Source |
|---|---|
| `SystemStatsService` | Mach `host_statistics` (CPU ticks) and `host_statistics64` (VM pages), the same source as Activity Monitor |
| `BatteryService` | IOKit power sources with a run-loop notification, so it never polls |
| `NowPlayingService` | mediaremote-adapter through `/usr/bin/perl` (all apps), or AppleScript (Music/Spotify) |

Since macOS 15.4, the private MediaRemote framework only answers entitled Apple processes, which
is why the adapter trick exists. Read the comment at the top of `NowPlayingService.swift`.

## 8. Things to try (good learning exercises)

1. **Add a widget kind** (e.g. `network`). Add the case to `WidgetKind`, a width in
   `WidgetMetrics`, a view in `WidgetViews.swift`, and the enum value in the JSON Schema. Then run
   `pnpm run all` in `tools/schema-check`.
2. **Add an appearance option** (e.g. a shadow toggle). Add a field to `Appearance` with a default
   and decode it with `c.value`. Use it in `DockBarView.glassBackground`, add a control in
   `AppearanceSettings`, and add it to the schema.
3. **Drag a tile off the dock to remove it.** Start in `DockTileView.dragProvider` and
   `TileDropDelegate`.
4. **Auto-switch profiles** based on the frontmost app or time of day. Add rules to
   `GlobalSettings` and a small service that calls `model.switchProfile(to:)`.
