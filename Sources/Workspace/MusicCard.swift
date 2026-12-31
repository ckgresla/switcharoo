import SwiftUI

struct MusicCard: View {
    static let openSize = CGSize(width: 322, height: 198)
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
    private var active: Bool { player.visible && track?.playing == true }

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
                .font(.system(size: expanded ? 16 : compact ? 12 : 13, weight: .medium))
            if expanded || !compact {
                Text(subtitle).font(.system(size: expanded ? 13 : 11)).opacity(0.62)
            }
        }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var subtitle: String {
        guard let track else { return "Nothing playing" }
        if !track.connected { return track.artist.isEmpty ? "Last played" : "Last played · " + track.artist }
        if !track.artist.isEmpty { return track.artist }
        return track.playing ? "Playing" : "Paused"
    }
    private var miniMeter: some View {
        let animate = active && !player.visualizing && !reduced && PanelMotion.current != .instant
        return TimelineView(.animation(minimumInterval: 1 / 18, paused: !animate)) { tick in
            HStack(spacing: 2) {
                ForEach(0..<5, id: \.self) { i in
                    let phase = tick.date.timeIntervalSinceReferenceDate * 6 + Double(i) * 1.37
                    let level = player.visualizing || player === NowPlaying.example
                        ? player.levels.recent[i + 2] : animate ? abs(sin(phase)) : 0.42
                    Capsule().frame(width: 2.5, height: 3 + (track?.playing == true ? 14 * level : 0))
                }
            }.frame(width: 22, height: 22)
        }.accessibilityHidden(true)
    }
    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                cover(48)
                metadata
                Button(action: toggle) {
                    Image(systemName: "chevron.down").frame(width: 28, height: 28)
                }.buttonStyle(LauncherHoverStyle()).accessibilityLabel("Collapse player")
            }
            timeline.padding(.top, 8)
            HStack(spacing: 19) {
                Button(action: player.toggleMeter) {
                    Image(systemName: "waveform").opacity(player.visualizing ? 1 : 0.5).frame(width: 22, height: 26)
                }.help(player.visualizing ? "Turn off audio levels" : "Enable audio levels for this player")
                    .accessibilityLabel(player.visualizing ? "Disable waveform" : "Enable waveform")
                    .disabled(track?.connected != true)
                transport("backward.fill", "Previous", 5)
                transport(track?.playing == true ? "pause.fill" : "play.fill",
                          track?.playing == true ? "Pause" : "Play", track?.toggle ?? 2, large: true)
                transport("forward.fill", "Next", 4)
                miniMeter
            }.buttonStyle(LauncherHoverStyle(horizontal: 3, vertical: 3)).frame(height: 46)
        }.padding(.horizontal, 20)
    }
    private func transport(_ symbol: String, _ label: String, _ id: Int, large: Bool = false) -> some View {
        Button { player.command(id) } label: {
            Image(systemName: symbol).font(.system(size: large ? 25 : 16)).frame(width: 28, height: 30)
        }.disabled(track?.supports(id) != true).accessibilityLabel(label).help(label)
    }
    private func time(_ value: Double) -> String {
        String(format: "%d:%02d", Int(value) / 60, Int(value) % 60)
    }
    private var timeline: some View {
        TimelineView(.animation(minimumInterval: 1 / 12, paused: !active || drag != nil)) { tick in
            let duration = track?.duration ?? 0
            let fraction = drag ?? (duration > 0 ? (track?.current(tick.date) ?? 0) / duration : 0)
            let canSeek = track?.seek(0) != nil
            VStack(spacing: 2) {
                GeometryReader { box in
                    Canvas { context, size in
                        let bins = player.levels.bins
                        let step = size.width / CGFloat(bins.count)
                        for (i, peak) in bins.enumerated() {
                            let x = (CGFloat(i) + 0.5) * step
                            let height = 3 + 27 * peak
                            let rect = CGRect(x: x - 1, y: (size.height - height) / 2, width: 2, height: height)
                            context.fill(Path(roundedRect: rect, cornerRadius: 1),
                                with: .color(.primary.opacity(x <= fraction * size.width ? 0.94 : 0.2)))
                        }
                        if duration > 0 {
                            let x = (size.width - 3) * fraction
                            context.fill(Path(roundedRect: CGRect(x: x, y: 3, width: 3, height: size.height - 6),
                                              cornerRadius: 1.5), with: .foreground)
                        }
                    }.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if canSeek { drag = min(1, max(0, value.location.x / max(1, box.size.width))) }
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
                }.frame(height: 39)
                HStack {
                    Text(duration > 0 ? time(fraction * duration) : "–:––")
                    Spacer()
                    if !player.issue.isEmpty { Text(player.issue) }
                    Spacer()
                    Text(duration > 0 ? time(duration) : "–:––")
                }.font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
