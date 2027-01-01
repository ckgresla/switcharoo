import SwiftUI

/// One crest per measured interval. Interpolate only between real samples,
/// so a steady signal stays steady and the clock cannot create motion.
struct WaveAmplitudes: VectorArithmetic {
    var values: SIMD16<Double>
    static let zero = Self(values: .zero)
    static func + (lhs: Self, rhs: Self) -> Self { Self(values: lhs.values + rhs.values) }
    static func - (lhs: Self, rhs: Self) -> Self { Self(values: lhs.values - rhs.values) }
    mutating func scale(by rhs: Double) { values *= rhs }
    var magnitudeSquared: Double { (values * values).sum() }

    init(values: SIMD16<Double>) { self.values = values }
    init(_ levels: WaveformHistory) {
        values = .zero
        guard levels.gain > 0 else { return }
        for i in 0..<16 {
            let bin = i * (levels.bins.count - 1) / 15
            let live = min(levels.gain, levels.recent[i])
            values[i] = 0.80 * live + levels.gain * (0.14 + 0.06 * levels.bins[bin])
        }
    }
}

/// One continuous path for playback and pause. Flatten near the handle so
/// the circle stays on the track even when a crest is passing underneath.
struct PlaybackWave: View, Animatable {
    static let margin = 7.0
    var samples: WaveAmplitudes
    var progress: Double?
    var miniature = false
    @Environment(\.colorScheme) private var scheme
    var animatableData: WaveAmplitudes {
        get { samples }
        set { samples = newValue }
    }

    static func fraction(at x: Double, width: Double) -> Double {
        min(1, max(0, (x - margin) / max(1, width - 2 * margin)))
    }

    func offset(_ t: Double) -> Double {
        let count = miniature ? 4 : 16
        let x = t * Double(count)
        let index = min(15, max(0, x - 0.5 + Double(16 - count)))
        let left = Int(index)
        let a = samples.values[left]
        let b = samples.values[min(15, left + 1)]
        func taper(_ x: Double) -> Double {
            let a = min(1, x)
            return a * a * (3 - 2 * a)
        }
        let peak = a + (b - a) * taper(index - Double(left))
        let edge = taper(min(t, 1 - t) * (miniature ? 4 : 12))
        let handle = progress.map { taper(abs(t - $0) * 22) } ?? 1
        return edge * handle * sin(.pi * x) * peak
    }

    var body: some View {
        Canvas { context, size in
            let inset = miniature ? 1 : Self.margin
            let width = size.width - 2 * inset
            let mid = size.height / 2
            let count = samples != .zero ? max(1, Int(width * (miniature ? 2 : 1))) : 1
            var path = Path()
            path.move(to: CGPoint(x: inset, y: mid))
            for i in 1...count {
                let t = Double(i) / Double(count)
                path.addLine(to: CGPoint(x: inset + t * width, y: mid + (mid - 1) * offset(t)))
            }
            let stroke = StrokeStyle(lineWidth: miniature ? 2 : 2.5, lineCap: .round, lineJoin: .round)
            if let progress {
                let x = inset + width * progress
                context.stroke(path, with: .color(.primary.opacity(0.23)), style: stroke)
                context.drawLayer { played in
                    played.clip(to: Path(CGRect(x: 0, y: 0, width: x, height: size.height)))
                    played.stroke(path, with: .foreground, style: stroke)
                }
                let dot = CGRect(x: x - 6.5, y: mid - 6.5, width: 13, height: 13)
                context.fill(Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)), with: .color(ToolStyle.background(scheme)))
                context.fill(Path(ellipseIn: dot), with: .foreground)
            } else {
                context.stroke(path, with: .foreground, style: stroke)
            }
        }
    }
}

struct MusicCard: View {
    static let openSize = CGSize(width: 376, height: 226)
    @ObservedObject var player: NowPlaying
    let clock: ClockWidget
    var expanded = false
    var toggle: () -> Void = {}
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var drag: Double?
    private var track: PlayingTrack? { player.track }
    private var compact: Bool { clock.layout == .compact }
    private var surface: Bool { expanded || clock.hasBackground }
    private var size: CGSize { expanded ? Self.openSize : clock.size }
    private var playing: Bool { track?.playing == true }
    private var active: Bool { player.visible && playing }
    private var animate: Bool { !reduced && PanelMotion.current != .instant }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: expanded ? 24 : size.height / 2, style: .continuous)
        Group {
            if expanded {
                controls
            } else {
                HStack(spacing: 9) {
                    cover(size.height - 14)
                    metadata
                    miniMeter
                }.padding(.leading, 7).padding(.trailing, 15)
                    .accessibilityElement(children: .combine)
                    .accessibilityAction(named: "Show player", toggle)
            }
        }.frame(width: size.width, height: size.height)
            .foregroundStyle(surface ? Color.primary : .white)
            .background(surface ? ToolStyle.background(scheme) : .clear, in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(surface ? 0.09 : 0)))
            .onChange(of: track?.identity) { _, _ in drag = nil }
    }
    private func cover(_ side: CGFloat) -> some View {
        ZStack {
            if let art = track?.artwork {
                Image(nsImage: art).resizable().scaledToFill()
            } else {
                Color.primary.opacity(0.07)
                Image(systemName: "music.note").font(.system(size: side * 0.45))
            }
        }.frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: expanded ? 11 : side / 2.6, style: .continuous))
    }
    private var metadata: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(track?.title ?? (player.issue.isEmpty ? "Now Playing" : player.issue))
                .font(.system(size: expanded ? 17 : compact ? 12 : 13, weight: .medium))
            if expanded || !compact {
                Text(subtitle).font(.system(size: expanded ? 14 : 11)).opacity(0.62)
            }
        }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var subtitle: String {
        guard let track else { return "Nothing playing" }
        if !track.connected { return track.artist.isEmpty ? "Last played" : "Last played · " + track.artist }
        if !track.artist.isEmpty { return track.artist }
        return track.playing ? "Playing" : "Paused"
    }
    private func wave(progress: Double? = nil, miniature: Bool = false) -> some View {
        let samples = playing && player.visualizing ? WaveAmplitudes(player.levels) : .zero
        return PlaybackWave(samples: samples, progress: progress, miniature: miniature)
            .animation(animate ? (playing ? .linear(duration: 0.055) : .easeOut(duration: 0.32)) : nil,
                       value: samples)
    }
    private var miniMeter: some View {
        wave(miniature: true).frame(width: 26, height: 22).accessibilityHidden(true)
    }
    private var meterAction: String {
        if player.meterUnavailable { return "Audio levels unavailable. Turn off audio levels" }
        return player.visualizing ? "Turn off audio levels" : "Turn on audio levels"
    }
    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                cover(56)
                metadata
                HStack(spacing: 6) {
                    Button(action: player.toggleMeter) {
                        Image(systemName: player.meterUnavailable ? "waveform.slash" : "waveform")
                            .opacity(player.visualizing ? 1 : 0.5).frame(width: 28, height: 28)
                    }.help(meterAction).accessibilityLabel(meterAction)
                        .disabled(track?.connected != true)
                    Button(action: toggle) {
                        Image(systemName: "chevron.down").frame(width: 28, height: 28)
                    }.accessibilityLabel("Collapse player")
                }.buttonStyle(LauncherHoverStyle())
            }
            timeline.padding(.top, 10)
            HStack(spacing: 24) {
                transport("backward.fill", "Previous", 5)
                transport(playing ? "pause.fill" : "play.fill", playing ? "Pause" : "Play",
                          track?.toggle ?? 2, large: true)
                transport("forward.fill", "Next", 4)
            }.buttonStyle(LauncherHoverStyle(horizontal: 2, vertical: 2, radius: 26)).padding(.top, 4)
        }.padding(.horizontal, 22)
    }
    private func transport(_ symbol: String, _ label: String, _ id: Int, large: Bool = false) -> some View {
        Button { player.command(id) } label: {
            Image(systemName: symbol).font(.system(size: large ? 19 : 17, weight: .medium))
                .offset(x: symbol == "play.fill" ? 1 : 0)
                .foregroundStyle(large ? ToolStyle.background(scheme) : Color.primary)
                .frame(width: large ? 46 : 36, height: large ? 46 : 36)
                .background(large ? Color.primary : Color.clear, in: Circle())
        }.disabled(track?.supports(id) != true).accessibilityLabel(label).help(label)
    }
    private func time(_ value: Double) -> String {
        String(format: "%d:%02d", Int(value) / 60, Int(value) % 60)
    }
    private var timeline: some View {
        TimelineView(.animation(minimumInterval: animate ? 1 / 60 : 0.25, paused: !active)) { tick in
            let duration = track?.duration ?? 0
            let fraction = drag ?? (duration > 0 ? (track?.current(tick.date) ?? 0) / duration : 0)
            let canSeek = track?.seek(0) != nil
            VStack(spacing: 2) {
                GeometryReader { box in
                    wave(progress: duration > 0 ? fraction : nil)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if canSeek { drag = PlaybackWave.fraction(at: value.location.x, width: box.size.width) }
                            }
                            .onEnded { _ in
                                if let drag { player.seek(drag) }
                                drag = nil
                            })
                        .accessibilityRepresentation {
                            Slider(value: Binding(get: { fraction }, set: { player.seek($0) }), in: 0...1) {
                                Text("Playback position")
                            }.disabled(!canSeek)
                        }
                }.frame(height: 46)
                HStack {
                    Text(duration > 0 ? time(fraction * duration) : "–:––")
                    Spacer()
                    if !player.issue.isEmpty { Text(player.issue) }
                    Spacer()
                    Text(duration > 0 ? time(duration) : "–:––")
                }.font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
