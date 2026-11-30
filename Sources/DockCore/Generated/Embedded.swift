// GENERATED FILE. Do not edit by hand.
// Source: schema/dock-config.schema.json and examples/*.json
// Regenerate with: node tools/schema-check/generate.mjs

public enum Embedded {
    public static let schemaJSON: String = #"""
{
  "$schema": "http://json-schema.org/draft-07/schema#",
  "$id": "https://glassdock.app/schema/dock-config.schema.json",
  "title": "GlassDock configuration",
  "description": "A GlassDock config: global settings plus one or more profiles. Each profile is a complete, separate dock. Every field except profiles[].items[].type (and the per-type required fields) is optional and falls back to a default.",
  "type": "object",
  "required": ["profiles"],
  "additionalProperties": false,
  "properties": {
    "schemaVersion": { "type": "integer", "enum": [1, 2], "description": "Use 2. (Version 1 configs are still accepted and upgraded automatically.)" },
    "activeProfileId": { "type": "string", "description": "id of the profile shown when the config is applied. Defaults to the first profile." },
    "global": { "$ref": "#/definitions/global" },
    "profiles": { "type": "array", "minItems": 1, "items": { "$ref": "#/definitions/profile" } }
  },
  "definitions": {
    "hexColor": { "type": "string", "pattern": "^#?([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$" },
    "id": { "type": "string", "pattern": "^[a-zA-Z0-9._-]+$", "description": "Stable identifier, unique within its list. Optional: generated if omitted." },
    "global": {
      "type": "object",
      "additionalProperties": false,
      "properties": {
        "hideSystemDock": { "type": "boolean", "default": true, "description": "Hide the macOS Dock while GlassDock runs." },
        "restoreSystemDockOnQuit": { "type": "boolean", "default": true },
        "blockSystemDockInFullscreen": { "type": "boolean", "default": true, "description": "Stop the macOS Dock appearing over full-screen apps by keeping the pointer off the screen's last pixel row (screen corners excluded)." },
        "swipeToSwitch": { "type": "boolean", "default": true, "description": "Two-finger horizontal swipe over the dock switches profiles." },
        "profileHotkeys": { "type": "boolean", "default": true, "description": "Ctrl+Opt+Cmd+Left/Right cycle profiles, Ctrl+Opt+Cmd+1..9 jump to one." },
        "launchAtLogin": { "type": "boolean", "default": false },
        "showMenuBarIcon": { "type": "boolean", "default": true },
        "showBadges": { "type": "boolean", "default": true, "description": "Show app notification badges." },
        "statsInterval": { "type": "number", "minimum": 0.5, "maximum": 60, "default": 2, "description": "Seconds between CPU/RAM samples." },
        "scrollAppActions": { "type": "boolean", "default": true, "description": "Scroll on an app icon: up shows all its windows (App Exposé), down hides the app." },
        "focusTint": { "type": "boolean", "default": true, "description": "Tint the dock's glass while a Focus (Do Not Disturb, Work, Sleep...) is on." },
        "focusTintColor": { "$ref": "#/definitions/hexColor", "description": "Colour for the Focus tint. Omit to match the active Focus." },
        "avoidanceExcludedBundleIds": { "type": "array", "items": { "type": "string" }, "default": [], "description": "Apps whose windows GlassDock never moves." }
      }
    },
    "profile": {
      "type": "object",
      "required": ["name", "items"],
      "additionalProperties": false,
      "properties": {
        "id": { "$ref": "#/definitions/id" },
        "name": { "type": "string", "minLength": 1 },
        "symbol": { "type": "string", "default": "dock.rectangle", "description": "SF Symbol name shown on the profile switcher, e.g. briefcase.fill, gamecontroller.fill, paintbrush.fill." },
        "tint": { "$ref": "#/definitions/hexColor", "description": "Accent colour for this profile's glass and switcher." },
        "items": { "type": "array", "items": { "$ref": "#/definitions/item" } },
        "appearance": { "$ref": "#/definitions/appearance" },
        "behavior": { "$ref": "#/definitions/behavior" }
      }
    },
    "appearance": {
      "type": "object",
      "additionalProperties": false,
      "properties": {
        "iconSize": { "type": "number", "minimum": 24, "maximum": 128, "default": 52 },
        "magnification": { "type": "boolean", "default": true },
        "magnificationScale": { "type": "number", "minimum": 1, "maximum": 3, "default": 1.6 },
        "magnificationRange": { "type": "number", "minimum": 1, "maximum": 6, "default": 3, "description": "How many neighbouring icons grow with the hovered one." },
        "glass": { "enum": ["regular", "clear"], "default": "regular", "description": "regular = frosted Liquid Glass, clear = more transparent glass." },
        "tint": { "$ref": "#/definitions/hexColor", "description": "Glass tint. Overrides the profile tint." },
        "cornerRadius": { "type": "number", "minimum": 0, "maximum": 80, "description": "Omit for automatic." },
        "spacing": { "type": "number", "minimum": 0, "maximum": 40, "default": 6 },
        "padding": { "type": "number", "minimum": 0, "maximum": 40, "default": 8 },
        "labels": { "enum": ["hover", "always", "never"], "default": "hover" },
        "indicator": { "enum": ["dot", "bar", "none"], "default": "dot", "description": "Running-app indicator style." }
      }
    },
    "behavior": {
      "type": "object",
      "additionalProperties": false,
      "properties": {
        "position": { "enum": ["bottom", "left", "right"], "default": "bottom" },
        "autohide": { "enum": ["fullscreenOnly", "never", "always"], "default": "fullscreenOnly", "description": "fullscreenOnly = always visible (windows are pushed aside) except over full-screen apps, where it reveals at the screen edge. never = always visible. always = hidden until the pointer touches the edge." },
        "pushWindows": { "type": "boolean", "default": true, "description": "Move/resize other windows so they don't sit under the dock." },
        "showRunningApps": { "type": "boolean", "default": true, "description": "Show running apps that aren't pinned, at the runningApps item (or after the last app)." },
        "runningAppsDisplay": { "enum": ["stack", "inline"], "default": "stack", "description": "stack = all running-but-unpinned apps are collected into one stack tile that opens as a fan/grid. inline = each gets its own tile." },
        "bounceOnLaunch": { "type": "boolean", "default": true },
        "screen": { "enum": ["primary", "pointer"], "default": "primary", "description": "primary = the menu-bar screen. pointer = follows the pointer to other screens." }
      }
    },
    "item": {
      "type": "object",
      "required": ["type"],
      "properties": {
        "type": { "enum": ["app", "folder", "url", "widget", "profileSwitcher", "separator", "spacer", "trash", "runningApps"] }
      },
      "allOf": [
        {
          "if": { "properties": { "type": { "const": "app" } } },
          "then": {
            "required": ["bundleId"],
            "additionalProperties": false,
            "properties": {
              "type": true,
              "id": { "$ref": "#/definitions/id" },
              "bundleId": { "type": "string", "minLength": 1, "description": "e.g. com.apple.Safari. Use ids from the installed-apps list." },
              "label": { "type": "string", "description": "Custom label. Defaults to the app's name." }
            }
          }
        },
        {
          "if": { "properties": { "type": { "const": "folder" } } },
          "then": {
            "required": ["path"],
            "additionalProperties": false,
            "properties": {
              "type": true,
              "id": { "$ref": "#/definitions/id" },
              "path": { "type": "string", "minLength": 1, "description": "Absolute or ~/ path, e.g. ~/Downloads." },
              "label": { "type": "string" },
              "display": { "enum": ["auto", "fan", "grid", "list"], "default": "auto", "description": "auto = fan on a bottom dock (newest 10 items), grid on side docks." },
              "sort": { "enum": ["dateAdded", "dateModified", "name", "kind"], "default": "dateAdded" },
              "preview": { "enum": ["stack", "icon"], "default": "icon", "description": "icon = the folder's own icon (e.g. the Downloads arrow), stack = newest files piled up." },
              "maxItems": { "type": "integer", "minimum": 1, "maximum": 500, "default": 40 }
            }
          }
        },
        {
          "if": { "properties": { "type": { "const": "url" } } },
          "then": {
            "required": ["url", "label"],
            "additionalProperties": false,
            "properties": {
              "type": true,
              "id": { "$ref": "#/definitions/id" },
              "url": { "type": "string", "pattern": "^[a-zA-Z][a-zA-Z0-9+.-]*:", "description": "Any URL with a scheme: https://, mailto:, x-apple.systempreferences:, raycast://..." },
              "label": { "type": "string", "minLength": 1 },
              "symbol": { "type": "string", "description": "Optional SF Symbol name. Defaults to a globe." }
            }
          }
        },
        {
          "if": { "properties": { "type": { "const": "widget" } } },
          "then": {
            "required": ["kind"],
            "additionalProperties": false,
            "properties": {
              "type": true,
              "id": { "$ref": "#/definitions/id" },
              "kind": { "enum": ["nowPlaying", "battery", "cpu", "ram", "clock"] },
              "style": { "enum": ["compact", "expanded"], "default": "compact", "description": "expanded widgets are wider and show more detail." }
            }
          }
        },
        {
          "if": { "properties": { "type": { "const": "spacer" } } },
          "then": {
            "additionalProperties": false,
            "properties": {
              "type": true,
              "id": { "$ref": "#/definitions/id" },
              "size": { "type": "number", "minimum": 0, "maximum": 400, "description": "Width in points. Defaults to half an icon." }
            }
          }
        },
        {
          "if": { "properties": { "type": { "enum": ["profileSwitcher", "separator", "trash", "runningApps"] } } },
          "then": {
            "additionalProperties": false,
            "properties": { "type": true, "id": { "$ref": "#/definitions/id" } }
          }
        }
      ]
    }
  }
}
"""#

    public static let examples: [(name: String, json: String)] = [
        (name: "creator-studio.json", json: #"""
{
  "schemaVersion": 2,
  "activeProfileId": "studio",
  "profiles": [
    {
      "id": "studio",
      "name": "Studio",
      "symbol": "paintbrush.pointed.fill",
      "tint": "#FFB547",
      "items": [
        { "type": "app", "bundleId": "com.apple.finder" },
        { "type": "app", "bundleId": "com.apple.Photos" },
        { "type": "app", "bundleId": "com.apple.FinalCut", "label": "Final Cut" },
        { "type": "app", "bundleId": "com.apple.logic10", "label": "Logic" },
        { "type": "runningApps" },
        { "type": "separator" },
        { "type": "folder", "path": "~/Desktop", "display": "grid", "label": "Desktop" },
        { "type": "folder", "path": "~/Downloads", "display": "fan" },
        { "type": "widget", "kind": "nowPlaying" },
        { "type": "widget", "kind": "cpu", "style": "expanded" },
        { "type": "widget", "kind": "ram", "style": "expanded" },
        { "type": "profileSwitcher" },
        { "type": "trash" }
      ],
      "appearance": { "iconSize": 54, "magnificationScale": 1.7, "magnificationRange": 4, "cornerRadius": 26 },
      "behavior": { "screen": "pointer" }
    },
    {
      "id": "review",
      "name": "Review",
      "symbol": "eye.fill",
      "items": [
        { "type": "app", "bundleId": "com.apple.finder" },
        { "type": "app", "bundleId": "com.apple.QuickTimePlayerX" },
        { "type": "app", "bundleId": "com.apple.Preview" },
        { "type": "separator" },
        { "type": "widget", "kind": "battery", "style": "expanded" },
        { "type": "widget", "kind": "clock" },
        { "type": "profileSwitcher" }
      ],
      "behavior": { "autohide": "always" }
    }
  ]
}
"""#),
        (name: "minimal-left.json", json: #"""
{
  "schemaVersion": 2,
  "profiles": [
    {
      "name": "Minimal",
      "symbol": "circle.grid.2x2.fill",
      "items": [
        { "type": "app", "bundleId": "com.apple.finder" },
        { "type": "app", "bundleId": "com.apple.Safari" },
        { "type": "app", "bundleId": "com.apple.Terminal" },
        { "type": "runningApps" },
        { "type": "spacer", "size": 12 },
        { "type": "folder", "path": "~/Downloads" },
        { "type": "trash" }
      ],
      "appearance": { "iconSize": 44, "magnification": false, "labels": "never", "indicator": "bar" },
      "behavior": { "position": "left", "autohide": "always" }
    }
  ]
}
"""#),
        (name: "work-and-play.json", json: #"""
{
  "schemaVersion": 2,
  "activeProfileId": "work",
  "global": {
    "hideSystemDock": true,
    "swipeToSwitch": true,
    "profileHotkeys": true
  },
  "profiles": [
    {
      "id": "work",
      "name": "Work",
      "symbol": "briefcase.fill",
      "tint": "#4F8CFF",
      "items": [
        { "type": "app", "bundleId": "com.apple.finder" },
        { "type": "app", "bundleId": "com.apple.Safari" },
        { "type": "app", "bundleId": "com.apple.mail" },
        { "type": "app", "bundleId": "com.apple.iCal" },
        { "type": "app", "bundleId": "com.apple.Notes" },
        { "type": "url", "label": "GitHub", "url": "https://github.com", "symbol": "chevron.left.forwardslash.chevron.right" },
        { "type": "runningApps" },
        { "type": "separator" },
        { "type": "folder", "path": "~/Downloads", "display": "auto", "sort": "dateAdded" },
        { "type": "folder", "path": "~/Documents", "display": "grid", "sort": "dateModified", "preview": "icon" },
        { "type": "widget", "kind": "cpu" },
        { "type": "widget", "kind": "ram" },
        { "type": "widget", "kind": "battery" },
        { "type": "profileSwitcher" },
        { "type": "trash" }
      ],
      "appearance": { "iconSize": 50, "magnificationScale": 1.5 },
      "behavior": { "autohide": "fullscreenOnly", "pushWindows": true }
    },
    {
      "id": "play",
      "name": "Play",
      "symbol": "gamecontroller.fill",
      "tint": "#FF5FA2",
      "items": [
        { "type": "app", "bundleId": "com.apple.finder" },
        { "type": "app", "bundleId": "com.apple.Music" },
        { "type": "app", "bundleId": "com.apple.TV" },
        { "type": "app", "bundleId": "com.apple.Photos" },
        { "type": "separator" },
        { "type": "widget", "kind": "nowPlaying", "style": "expanded" },
        { "type": "widget", "kind": "clock" },
        { "type": "profileSwitcher" },
        { "type": "trash" }
      ],
      "appearance": { "iconSize": 58, "magnificationScale": 1.8, "glass": "clear" },
      "behavior": { "showRunningApps": false }
    }
  ]
}
"""#),
    ]
}
