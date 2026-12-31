import SwiftUI

struct TimerEndLabel: View {
    @ObservedObject var model: CountdownModel
    @ObservedObject private var system = SystemTime.shared
    var body: some View {
        if let duration = TimerDuration.seconds(model.draftDuration) {
            TimelineView(.periodic(from: .now, by: duration < 60 ? 1 : 15)) { timeline in
                let end = (model.preview ? model.now : timeline.date).addingTimeInterval(duration)
                let style = Date.FormatStyle(date: .omitted, time: duration < 60 ? .standard : .shortened,
                                             timeZone: system.zone)
                Text("Ends at \(end.formatted(style))").monospacedDigit()
            }.font(.system(size: 14)).foregroundStyle(.secondary).fixedSize()
        } else {
            Text("1 sec to 24 hours").font(.system(size: 14)).foregroundStyle(.secondary).fixedSize()
        }
    }
}

struct TimerComposer: View {
    @ObservedObject var model: CountdownModel
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool
    private var seconds: Double? { TimerDuration.seconds(model.draftDuration) }
    private var fieldWidth: CGFloat {
        let text = model.draftDuration.isEmpty ? "25 min" : model.draftDuration
        let width = (text as NSString).size(withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 30, weight: .medium)
        ]).width
        return min(196, max(42, ceil(width) + 5))
    }
    var body: some View {
        HStack(spacing: 24) {
            HStack(spacing: 4) {
                TextField("25 min", text: $model.draftDuration).textFieldStyle(.plain)
                    .font(.system(size: 30, weight: .medium)).monospacedDigit()
                    .frame(width: fieldWidth).focused($focused).accessibilityLabel("Duration")
                    .help("Enter minutes, 1h 30m, or mm:ss").onSubmit(start)
                Menu {
                    ForEach([1, 3, 5, 10, 15, 25, 30, 45, 60], id: \.self) { minutes in
                        Button("\(minutes) min") { model.draftDuration = "\(minutes) min" }
                    }
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
                        .frame(width: 24, height: 34).foregroundStyle(.secondary)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Choose duration")
            }.layoutPriority(1)
            TextField("Timer name", text: $model.draftName).textFieldStyle(.plain)
                .font(.system(size: 18)).onSubmit(start)
            Button(action: start) {
                Image(systemName: "play.fill").font(.system(size: 17)).padding(.leading, 2)
                    .frame(width: 44, height: 44).foregroundStyle(ToolStyle.background(scheme))
                    .background(ToolStyle.accent(scheme), in: Circle()).contentShape(Circle())
            }.buttonStyle(LauncherHoverStyle(radius: 22)).accessibilityLabel("Start timer")
                .help("Start · Return").keyboardShortcut(.defaultAction).disabled(seconds == nil)
                .opacity(seconds == nil ? 0.35 : 1)
        }.frame(height: 54).padding(.leading, 30).padding(.trailing, 24).padding(.bottom, 26)
            .onAppear { if !model.preview { focused = true } }
    }
    private func start() {
        guard model.composing, let seconds, model.add(name: model.draftName, minutes: seconds / 60) else { return }
        model.draftName = ""
        model.creating = false
    }
}
