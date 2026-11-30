#!/usr/bin/env bash
# Emergency restore: brings the macOS Dock back if GlassDock crashed while it was hidden.
defaults delete com.apple.dock autohide-delay 2>/dev/null || true
defaults write com.apple.dock autohide -bool false
killall Dock
echo "System Dock restored."
