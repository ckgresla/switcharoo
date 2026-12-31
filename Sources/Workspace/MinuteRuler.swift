import SwiftUI

/// The readout accepts exact seconds. Moving the strip selects whole minutes.
struct MinuteRuler: View {
    @Binding var duration: String
    @State private var origin: Double?
    @State private var offset = 0.0
    private var seconds: Double { TimerDuration.seconds(duration) ?? 0 }

    var body: some View {
        GeometryReader { geo in
            let center = geo.size.width / 2
            let spacing = MinuteScale.spacing
            let position = min(1440, max(0, (origin ?? seconds) / 60 - offset / spacing))
            let radius = Int(ceil(center / spacing)) + 1
            Canvas { ctx, size in
                let anchor = Int(position)
                let ink = Color.primary
                for minute in max(1, anchor - radius)...min(1440, anchor + radius) {
                    let x = center + (Double(minute) - position) * spacing
                    let major = minute.isMultiple(of: 5)
                    let height = major ? 23.0 : 12.0
                    let mark = Path(roundedRect: .init(x: x - 1, y: 17 - height / 2, width: 2, height: height), cornerRadius: 1)
                    ctx.fill(mark, with: .color(ink.opacity(major ? 0.48 : 0.19)))
                    if major || minute == 1 {
                        let label = Text(String(minute)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                            .foregroundColor(ink.opacity(abs(x - center) < spacing / 2 ? 1 : 0.55))
                        ctx.draw(label, at: .init(x: x, y: 48))
                    }
                }
                let marker = Path(roundedRect: .init(x: center - 1.75, y: 0, width: 3.5, height: 34), cornerRadius: 2)
                ctx.fill(marker, with: .color(ink))
            }
            .mask(LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                .init(color: .black, location: 0.82), .init(color: .clear, location: 1),
            ], startPoint: .leading, endPoint: .trailing))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                if origin == nil { origin = seconds }
                offset = event.translation.width
                if abs(offset) > 3 { set(offset: -offset) }
            }.onEnded { event in
                let delta = abs(event.translation.width) <= 3 ? event.location.x - center : -event.translation.width
                set(offset: delta)
                origin = nil
                offset = 0
            })
            .accessibilityElement()
            .accessibilityLabel("Duration in minutes")
            .accessibilityValue(TimerDuration.display(seconds))
            .accessibilityAdjustableAction { direction in set(offset: direction == .increment ? spacing : -spacing) }
            .focusable()
            .onMoveCommand { direction in
                switch direction {
                case .right, .up: set(offset: spacing)
                case .left, .down: set(offset: -spacing)
                default: break
                }
            }
            .help("Drag the scale or click a minute. Type a precise duration above.")
        }.frame(height: 62)
    }
    private func set(offset: Double) {
        let next = TimerDuration.display(MinuteScale.select(from: origin ?? seconds, offset: offset))
        if duration != next { duration = next }
    }
}
