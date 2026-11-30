import AppKit
import DockCore
import SwiftUI

/// Renders a widget dock item. Every widget sits on a soft "card" so it reads as a unit on the glass.
struct WidgetView: View {
    let widget: WidgetItem
    let iconSize: CGFloat
    /// Width along the dock (already magnified).
    let width: CGFloat
    let scale: CGFloat

    var body: some View {
        let height = iconSize * scale
        Group {
            switch widget.kind {
            case .battery: BatteryWidget(style: widget.style, size: height)
            case .cpu: CPUWidget(style: widget.style, size: height)
            case .ram: RAMWidget(style: widget.style, size: height)
            case .clock: ClockWidget(style: widget.style, size: height)
            case .nowPlaying: NowPlayingWidget(style: widget.style, size: height)
            }
        }
        .frame(width: width, height: height)
        .background(WidgetCard(cornerRadius: height * 0.24))
    }
}

struct WidgetCard: View {
    let cornerRadius: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(.primary.opacity(0.07))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
    }
}

/// Circular progress ring used by battery and RAM.
struct RingGauge: View {
    let value: Double
    let color: Color
    let lineWidth: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.12), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, value)))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: value)
    }
}

/// A small line chart of recent values (0...1).
struct Sparkline: Shape {
    var values: [Double]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1 else { return path }
        let step = rect.width / CGFloat(values.count - 1)
        for (i, v) in values.enumerated() {
            let p = CGPoint(x: CGFloat(i) * step, y: rect.maxY - CGFloat(min(1, max(0, v))) * rect.height)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        return path
    }
}

private func loadColor(_ v: Double) -> Color {
    v > 0.85 ? .red : v > 0.6 ? .orange : .green
}

// MARK: - Battery

struct BatteryWidget: View {
    @Environment(AppModel.self) private var model
    let style: WidgetStyle
    let size: CGFloat

    var body: some View {
        let b = model.battery
        let color: Color = b.isCharging ? .green : b.level < 0.2 ? .red : b.level < 0.4 ? .orange : .green
        Button { DockActions.openBatterySettings() } label: {
            if !b.hasBattery {
                VStack(spacing: 2) {
                    Image(systemName: "powerplug.fill").font(.system(size: size * 0.3))
                    Text("AC").font(.system(size: size * 0.16, weight: .semibold))
                }
            } else if style == .compact {
                ZStack {
                    RingGauge(value: b.level, color: color, lineWidth: size * 0.075)
                        .padding(size * 0.14)
                    VStack(spacing: 0) {
                        if b.isCharging {
                            Image(systemName: "bolt.fill").font(.system(size: size * 0.14)).foregroundStyle(.yellow)
                        }
                        Text("\(Int((b.level * 100).rounded()))")
                            .font(.system(size: size * 0.22, weight: .bold, design: .rounded))
                            .contentTransition(.numericText())
                    }
                }
            } else {
                HStack(spacing: size * 0.12) {
                    ZStack {
                        RingGauge(value: b.level, color: color, lineWidth: size * 0.07)
                        Image(systemName: b.isCharging ? "bolt.fill" : "battery.100percent")
                            .font(.system(size: size * 0.2))
                            .foregroundStyle(b.isCharging ? .yellow : .primary)
                    }
                    .frame(width: size * 0.62, height: size * 0.62)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(Int((b.level * 100).rounded()))%")
                            .font(.system(size: size * 0.26, weight: .bold, design: .rounded))
                            .contentTransition(.numericText())
                        Text(subtitle(b))
                            .font(.system(size: size * 0.15, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .buttonStyle(DockPressStyle())
        .help("Battery")
    }

    private func subtitle(_ b: BatteryService) -> String {
        if let m = b.minutesRemaining { return String(format: "%d:%02d %@", m / 60, m % 60, b.isCharging ? "to full" : "left") }
        if b.isCharging { return "Charging" }
        return b.isOnAC ? "On power" : "Calculating"
    }
}

// MARK: - CPU

struct CPUWidget: View {
    @Environment(AppModel.self) private var model
    let style: WidgetStyle
    let size: CGFloat

    /// A ring gauge like the RAM widget. Expanded adds the number, a label and a recent-history sparkline.
    var body: some View {
        let s = model.stats
        Button { DockActions.openActivityMonitor() } label: {
            HStack(spacing: size * 0.1) {
                ZStack {
                    RingGauge(value: s.cpu, color: loadColor(s.cpu), lineWidth: size * 0.075)
                    Text(style == .compact ? "\(Int((s.cpu * 100).rounded()))" : "CPU")
                        .font(.system(size: size * 0.17, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())
                }
                .frame(width: size * (style == .compact ? 0.62 : 0.6), height: size * (style == .compact ? 0.62 : 0.6))
                .overlay(alignment: .bottom) {
                    if style == .compact {
                        Text("CPU").font(.system(size: size * 0.11, weight: .semibold)).foregroundStyle(.secondary).offset(y: size * 0.16)
                    }
                }
                if style == .expanded {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Int((s.cpu * 100).rounded()))%")
                            .font(.system(size: size * 0.22, weight: .bold, design: .rounded))
                            .contentTransition(.numericText())
                        Sparkline(values: s.cpuHistory)
                            .stroke(loadColor(s.cpu).gradient, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                            .frame(width: size * 0.62, height: size * 0.18)
                    }
                }
            }
            .offset(y: style == .compact ? -size * 0.05 : 0)
            .animation(.easeInOut(duration: 0.4), value: s.cpu)
        }
        .buttonStyle(DockPressStyle())
        .help("CPU usage")
    }
}

// MARK: - RAM

struct RAMWidget: View {
    @Environment(AppModel.self) private var model
    let style: WidgetStyle
    let size: CGFloat

    var body: some View {
        let s = model.stats
        let gb = { (bytes: UInt64) in Double(bytes) / 1_073_741_824 }
        Button { DockActions.openActivityMonitor() } label: {
            HStack(spacing: size * 0.1) {
                ZStack {
                    RingGauge(value: s.memoryFraction, color: loadColor(s.memoryFraction), lineWidth: size * 0.075)
                    Text(style == .compact ? "\(Int((s.memoryFraction * 100).rounded()))" : "RAM")
                        .font(.system(size: size * 0.17, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())
                }
                .frame(width: size * (style == .compact ? 0.62 : 0.6), height: size * (style == .compact ? 0.62 : 0.6))
                .overlay(alignment: .bottom) {
                    if style == .compact {
                        Text("RAM").font(.system(size: size * 0.11, weight: .semibold)).foregroundStyle(.secondary).offset(y: size * 0.16)
                    }
                }
                if style == .expanded {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(format: "%.1f GB", gb(s.memoryUsed)))
                            .font(.system(size: size * 0.22, weight: .bold, design: .rounded))
                            .contentTransition(.numericText())
                        Text(String(format: "of %.0f GB", gb(s.memoryTotal)))
                            .font(.system(size: size * 0.14, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .offset(y: style == .compact ? -size * 0.05 : 0)
        }
        .buttonStyle(DockPressStyle())
        .help("Memory used")
    }
}

// MARK: - Clock

struct ClockWidget: View {
    let style: WidgetStyle
    let size: CGFloat

    var body: some View {
        Button { DockActions.openCalendar() } label: {
            // TimelineView re-renders on a schedule. Once per second is cheap for a few Text views.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(spacing: 0) {
                    Text(context.date, format: .dateTime.hour().minute())
                        .font(.system(size: size * (style == .compact ? 0.22 : 0.3), weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(context.date, format: style == .compact
                         ? Date.FormatStyle.dateTime.weekday(.abbreviated).day()
                         : Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day())
                        .font(.system(size: size * 0.14, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, size * 0.06)
            }
        }
        .buttonStyle(DockPressStyle())
    }
}

// MARK: - Now Playing

struct NowPlayingWidget: View {
    @Environment(AppModel.self) private var model
    let style: WidgetStyle
    let size: CGFloat
    @State private var hovering = false

    var body: some View {
        let np = model.nowPlaying
        HStack(spacing: size * 0.14) {
            artwork(np.track)
            VStack(alignment: .leading, spacing: 1) {
                Text(np.track?.title ?? "Not Playing")
                    .font(.system(size: size * 0.19, weight: .semibold))
                Text(np.track?.artist ?? (np.source == .appleScript ? "Music · Spotify" : " "))
                    .font(.system(size: size * 0.16))
                    .foregroundStyle(.secondary)
                if style == .expanded, let track = np.track {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        ProgressView(value: track.progress(at: ctx.date) ?? 0)
                            .progressViewStyle(.linear)
                            .controlSize(.mini)
                            .tint(.primary)
                    }
                    .padding(.top, 2)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            controls(np)
        }
        .padding(.horizontal, size * 0.1)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: np.track)
    }

    private func artwork(_ track: NowPlayingService.Track?) -> some View {
        Button { model.nowPlaying.openSourceApp() } label: {
            Group {
                if let art = track?.artwork {
                    Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.3))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.primary.opacity(0.08))
                }
            }
            .frame(width: size * 0.72, height: size * 0.72)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.14, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            // Gentle pulse while playing.
            .scaleEffect(track?.isPlaying == true ? 1 : 0.92)
        }
        .buttonStyle(DockPressStyle())
    }

    @ViewBuilder
    private func controls(_ np: NowPlayingService) -> some View {
        if np.track != nil {
            HStack(spacing: size * 0.06) {
                if style == .expanded || hovering {
                    controlButton("backward.fill") { np.previous() }
                        .transition(.scale.combined(with: .opacity))
                }
                controlButton(np.track?.isPlaying == true ? "pause.fill" : "play.fill", big: true) { np.togglePlayPause() }
                if style == .expanded || hovering {
                    controlButton("forward.fill") { np.next() }
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: hovering)
        }
    }

    private func controlButton(_ symbol: String, big: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * (big ? 0.24 : 0.17), weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size * (big ? 0.36 : 0.28), height: size * 0.36)
        }
        .buttonStyle(DockPressStyle())
    }
}
