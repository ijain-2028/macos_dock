import AppKit
import DockCore
import SwiftUI

/// A folder stack tile: either the folder's icon, or its newest files piled on top of each other.
struct FolderTileView: View {
    @Environment(AppModel.self) private var model
    let folder: FolderItem
    let size: CGFloat

    var body: some View {
        let stack = model.stacks.model(for: folder)
        ZStack {
            if folder.preview == .stack && !stack.entries.isEmpty {
                // Up to three newest items, slightly rotated, newest on top.
                ForEach(Array(stack.entries.prefix(3).enumerated().reversed()), id: \.element.id) { index, entry in
                    Image(nsImage: entry.thumbnail ?? entry.icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: size * 0.82, height: size * 0.82)
                        .rotationEffect(.degrees(Double(index) * -6))
                        .offset(y: CGFloat(index) * -size * 0.04)
                        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                }
            } else {
                Image(nsImage: IconCache.icon(path: folder.expandedPath))
                    .resizable()
                    .interpolation(.high)
            }
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: stack.entries.first?.id)
    }
}

/// The "Open Apps" stack: the newest running-but-unpinned apps piled up, like a folder stack.
struct RunningStackTile: View {
    @Environment(AppModel.self) private var model
    let apps: [RunningAppsModel.RunningApp]
    let size: CGFloat

    var body: some View {
        // Newest (most recently launched) on top.
        let shown = Array(apps.suffix(3))
        let hasBadge = apps.contains { app in app.bundleId.map { model.badges.badges[$0] != nil } ?? false }
        ZStack {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, app in
                let depth = shown.count - 1 - index      // 0 = top of the pile
                Image(nsImage: app.url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage())
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size * 0.78, height: size * 0.78)
                    .rotationEffect(.degrees(Double(depth) * -7))
                    .offset(x: CGFloat(depth) * -size * 0.07, y: CGFloat(depth) * -size * 0.05)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .topTrailing) {
            if apps.count > 3 {
                Text("\(apps.count)")
                    .font(.system(size: max(9, size * 0.2), weight: .bold, design: .rounded))
                    .padding(.horizontal, size * 0.07)
                    .frame(minWidth: size * 0.32, minHeight: size * 0.32)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.5))
                    .offset(x: size * 0.06, y: -size * 0.04)
            } else if hasBadge {
                Circle().fill(.red).frame(width: size * 0.2, height: size * 0.2).offset(x: size * 0.02, y: -size * 0.02)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: apps.map(\.id))
    }
}

/// A URL tile: an SF Symbol (or a globe) on a tinted glass tile.
struct LinkTileView: View {
    let link: LinkItem
    let size: CGFloat
    let tint: Color?

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill((tint ?? .accentColor).gradient)
            .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
            .frame(width: size * 0.86, height: size * 0.86)
            .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            .overlay {
                Image(systemName: link.symbol ?? "globe")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(radius: 1)
            }
            .frame(width: size, height: size)
    }
}

/// The profile switcher: the current profile's symbol, with dots showing how many profiles exist.
struct ProfileSwitcherTile: View {
    @Environment(AppModel.self) private var model
    let size: CGFloat

    var body: some View {
        let profile = model.activeProfile
        let profiles = model.config.profiles
        let tint = profile.effectiveTint ?? .accentColor
        VStack(spacing: size * 0.06) {
            Image(systemName: profile.symbol)
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .id(profile.symbol)
            HStack(spacing: size * 0.05) {
                ForEach(profiles) { p in
                    Circle()
                        .fill(.white.opacity(p.id == profile.id ? 1 : 0.4))
                        .frame(width: size * 0.07, height: size * 0.07)
                }
            }
        }
        .frame(width: size * 0.86, height: size * 0.86)
        .background(tint.gradient, in: RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
        .frame(width: size, height: size)
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: profile.id)
    }
}

/// The "page dots + name" pill that flashes after switching profiles.
struct ProfileHUD: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let profile = model.activeProfile
        HStack(spacing: 10) {
            Image(systemName: profile.symbol)
                .foregroundStyle(profile.effectiveTint ?? .accentColor)
            Text(profile.name).font(.system(size: 13, weight: .semibold))
            HStack(spacing: 5) {
                ForEach(model.config.profiles) { p in
                    Capsule()
                        .fill(.primary.opacity(p.id == profile.id ? 0.9 : 0.25))
                        .frame(width: p.id == profile.id ? 14 : 6, height: 6)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: profile.id)
    }
}
