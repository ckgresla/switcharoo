import SwiftUI

extension SystemTime {
    fileprivate var localCalendar: Calendar {
        var calendar = Calendar.autoupdatingCurrent
        calendar.timeZone = zone
        return calendar
    }
}

struct TimerEndLabel: View {
    @ObservedObject var model: CountdownModel
    @ObservedObject private var system = SystemTime.shared
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let now = model.preview ? model.now : timeline.date
            let calendar = system.localCalendar
            if let duration = TimerDuration.seconds(model.draftDuration, now: now, calendar: calendar) {
                let end = now.addingTimeInterval(duration)
                let style = Date.FormatStyle(
                    date: .omitted, time: duration < 60 ? .standard : .shortened,
                    timeZone: system.zone)
                Text(
                    "\(calendar.isDate(now, inSameDayAs: end) ? "Ends at" : "Tomorrow at") \(end.formatted(style))"
                )
                .monospacedDigit()
            } else {
                Text("Try 25 min or at 6 pm")
            }
        }.font(.system(size: 14)).foregroundStyle(.secondary).fixedSize()
    }
}

struct TimerComposer: View {
    @ObservedObject var model: CountdownModel
    @Environment(\.colorScheme) private var scheme
    private enum Field { case name, time }
    @FocusState private var focused: Field?
    @ObservedObject private var system = SystemTime.shared
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            let valid =
                TimerDuration.seconds(
                    model.draftDuration, now: model.preview ? model.now : tick.date, calendar: system.localCalendar
                ) != nil
            fields(valid: valid)
        }.onAppear { if !model.preview { focused = .name } }
    }
    private func fields(valid: Bool) -> some View {
        HStack(spacing: 18) {
            VStack(spacing: 10) {
                HStack(spacing: 16) {
                    Text("Name").frame(width: 52, alignment: .leading).foregroundStyle(.secondary)
                    TextField("Timer name", text: $model.draftName).textFieldStyle(.plain)
                        .font(.system(size: 21, weight: .medium)).lineLimit(1)
                        .fixedSize(horizontal: false, vertical: true).frame(height: 36)
                        .focused($focused, equals: .name)
                        .accessibilityLabel("Timer name").onSubmit { focused = .time }
                }.frame(height: 40)
                HStack(spacing: 16) {
                    Text("When").frame(width: 52, alignment: .leading).foregroundStyle(.secondary)
                    TextField("In 25 minutes or at 6 pm", text: $model.draftDuration).textFieldStyle(.plain)
                        .font(.system(size: 19)).lineLimit(1)
                        .fixedSize(horizontal: false, vertical: true).frame(height: 36)
                        .focused($focused, equals: .time)
                        .accessibilityLabel("Duration or local time").onSubmit(start)
                    Menu {
                        ForEach([1, 3, 5, 10, 15, 25, 30, 45, 60], id: \.self) { minutes in
                            Button("\(minutes) min") { model.draftDuration = "\(minutes) min" }
                        }
                    } label: {
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
                            .frame(width: 24, height: 34).foregroundStyle(.secondary)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(
                        "Choose duration")
                }.frame(height: 40)
            }.font(.system(size: 15))
            Button(action: start) {
                Image(systemName: "play.fill").font(.system(size: 17)).padding(.leading, 2)
                    .frame(width: 44, height: 44).foregroundStyle(ToolStyle.background(scheme))
                    .background(ToolStyle.accent(scheme), in: Circle()).contentShape(Circle())
            }.buttonStyle(LauncherHoverStyle(radius: 22)).accessibilityLabel("Start timer")
                .help("Start · Return").disabled(!valid)
                .opacity(valid ? 1 : 0.35)
        }.padding(.leading, 30).padding(.trailing, 26).padding(.bottom, 27)
    }
    private func start() {
        let now = model.preview ? model.now : Date()
        guard model.composing,
            let seconds = TimerDuration.seconds(model.draftDuration, now: now, calendar: system.localCalendar),
            model.add(name: model.draftName, minutes: seconds / 60, at: now)
        else { return }
        model.draftDuration = "25 min"
        model.draftName = ""
        model.creating = false
    }
}
