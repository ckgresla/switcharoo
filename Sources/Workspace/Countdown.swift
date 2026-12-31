import AppKit
import SwiftUI
import UserNotifications

final class CountdownModel: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = CountdownModel()
    @Published private(set) var collection = CountdownCollection()
    @Published var now = Date()
    @Published var message = ""
    @Published var draftName = ""
    @Published var draftDuration = "25:00"
    @Published var creating = false
    private var ticker: Timer?
    private var generations: [UUID: Int] = [:]
    private let preview: Bool
    var timers: [NamedCountdown] { collection.timers }
    init(preview: Bool = false) {
        self.preview = preview
        super.init()
        guard !preview else { return }
        if let data = UserDefaults.standard.data(forKey: "countdown.collection"),
            let saved = try? JSONDecoder().decode(CountdownCollection.self, from: data), saved.timers.count <= 64,
            Set(saved.timers.map(\.id)).count == saved.timers.count
        {
            collection.timers = saved.timers.filter {
                $0.state.duration.isFinite && (1...86400).contains($0.state.duration)
            }
        } else if let data = UserDefaults.standard.data(forKey: "countdown.state"),
            let saved = try? JSONDecoder().decode(CountdownState.self, from: data), saved.duration.isFinite,
            (1...86400).contains(saved.duration), saved.running || saved.pausedRemaining != nil || saved.finished
        {
            collection.timers = [.init(name: "Timer", state: saved)]
        }
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
            "switcharoo.countdown"
        ])
        _ = collection.tick(now: now)
        persist()
        for timer in timers where timer.state.running { schedule(timer.id, requestPermission: false) }
    }
    private func synchronizeTicker() {
        guard !preview, timers.contains(where: { $0.state.running }) else {
            ticker?.invalidate()
            ticker = nil
            return
        }
        guard ticker == nil else { return }
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.now = Date()
            if !self.collection.tick(now: self.now).isEmpty {
                self.persist()
                UNUserNotificationCenter.current().getNotificationSettings { settings in
                    if settings.authorizationStatus != .authorized {
                        DispatchQueue.main.async { NSSound(named: "Glass")?.play() }
                    }
                }
            }
        }
    }
    @discardableResult func add(name: String, minutes: Double) -> Bool {
        let instant = preview ? now : Date()
        guard let id = collection.add(name: name, seconds: minutes * 60, now: instant) else {
            message = timers.count >= 64 ? "64-timer limit reached." : "Duration: 1 second–24 hours."
            return false
        }
        // Bring a new timer into view even when the list already scrolls.
        collection.timers.move(fromOffsets: IndexSet(integer: collection.timers.count - 1), toOffset: 0)
        now = instant
        message = ""
        persist()
        schedule(id, requestPermission: true)
        return true
    }
    func pause(_ id: UUID) {
        let instant = preview ? now : Date()
        collection.update(id) { $0.state.pause(now: instant) }
        now = instant
        persist()
        cancel(id)
    }
    func resume(_ id: UUID) {
        collection.update(id) { $0.state.resume(now: Date()) }
        now = Date()
        persist()
        schedule(id, requestPermission: false)
    }
    func restart(_ id: UUID) {
        collection.update(id) { $0.state.start(seconds: $0.state.duration, now: Date()) }
        now = Date()
        persist()
        schedule(id, requestPermission: false)
    }
    func remove(_ id: UUID) {
        collection.remove(id)
        persist()
        cancel(id)
    }
    func rename(_ id: UUID, _ name: String) {
        collection.update(id) { $0.name = String(name.prefix(80)) }
        persist()
        schedule(id, requestPermission: false)
    }
    private func persist() {
        guard !preview else { return }
        synchronizeTicker()
        if let data = try? JSONEncoder().encode(collection) {
            UserDefaults.standard.set(data, forKey: "countdown.collection")
        }
    }
    private func notificationID(_ id: UUID) -> String { "switcharoo.timer.\(id.uuidString)" }
    private func cancel(_ id: UUID) {
        generations[id, default: 0] += 1
        guard !preview else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notificationID(id)])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [notificationID(id)])
    }
    private func schedule(_ id: UUID, requestPermission: Bool) {
        cancel(id)
        guard !preview, let timer = timers.first(where: { $0.id == id }), let deadline = timer.state.deadline
        else { return }
        let generation = generations[id]
        let center = UNUserNotificationCenter.current()
        let schedule: () -> Void = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.generations[id] == generation,
                    self.timers.contains(where: { $0.id == id && $0.state.deadline == deadline }),
                    deadline > Date()
                else { return }
                let content = UNMutableNotificationContent()
                content.title = timer.displayName
                content.body = "Timer finished"
                content.sound = .default
                let request = UNNotificationRequest(
                    identifier: self.notificationID(id), content: content,
                    trigger: UNTimeIntervalNotificationTrigger(
                        timeInterval: max(1, deadline.timeIntervalSinceNow), repeats: false))
                center.add(request) { error in
                    if let error {
                        DispatchQueue.main.async {
                            self.message = "Notification failed: \(error.localizedDescription)"
                        }
                    }
                }
            }
        }
        if requestPermission {
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                if granted {
                    schedule()
                } else {
                    DispatchQueue.main.async { self.message = "Notifications off · Sound only" }
                }
            }
        } else {
            center.getNotificationSettings { if $0.authorizationStatus == .authorized { schedule() } }
        }
    }
    static func sample() -> CountdownModel {
        let model = CountdownModel(preview: true)
        let now = Date()
        _ = model.collection.add(name: "Focus", seconds: 25 * 60, now: now.addingTimeInterval(-7 * 60))
        _ = model.collection.add(name: "Tea", seconds: 5 * 60, now: now.addingTimeInterval(-2 * 60))
        if let id = model.collection.add(name: "Laundry", seconds: 45 * 60, now: now) {
            model.collection.update(id) { $0.state.pause(now: now) }
        }
        model.now = now
        return model
    }
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) { completionHandler([.banner, .sound]) }
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        DispatchQueue.main.async {
            LauncherController.shared.show(.timers)
            completionHandler()
        }
    }
}

struct CountdownView: View {
    @ObservedObject var model: CountdownModel
    var embedded = false
    @State private var query = ""
    @State private var finding = false
    @FocusState private var searchFocus: Bool
    @FocusState private var durationFocus: Bool
    @Environment(\.colorScheme) private var scheme
    private var composing: Bool { model.creating || model.timers.isEmpty }
    private var filtered: [NamedCountdown] {
        model.timers.filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) }
    }
    private func back() {
        if finding {
            finding = false
            query = ""
        } else if model.creating && !model.timers.isEmpty {
            model.creating = false
        } else if embedded {
            LauncherController.shared.model.back()
        }
    }
    var body: some View {
        let motion = PanelMotion.current
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if embedded || (model.creating && !model.timers.isEmpty) {
                    Button(action: back) { Image(systemName: "chevron.left").frame(width: 30, height: 32) }
                        .buttonStyle(LauncherHoverStyle()).help("Back · Esc").accessibilityLabel("Back")
                }
                Text(composing ? "New timer" : "Timers").font(.system(size: 18, weight: .semibold))
                if embedded {
                    LauncherDragArea().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Spacer()
                }
                if !composing {
                    if finding {
                        TextField("Find timer", text: $query).textFieldStyle(.plain).frame(width: 150).focused(
                            $searchFocus)
                    }
                    QuietIcon(
                        name: finding ? "xmark" : "magnifyingglass", title: finding ? "Close search" : "Find timer"
                    ) {
                        if finding {
                            back()
                        } else {
                            finding = true
                            searchFocus = true
                        }
                    }.keyboardShortcut("f")
                    QuietIcon(name: "plus", title: "New timer", prominent: true) {
                        finding = false
                        query = ""
                        model.creating = true
                    }.keyboardShortcut("n")
                }
            }.padding(.leading, embedded ? 16 : 86).padding(.trailing, 24).frame(height: 68)
            if composing {
                composer.transition(motion.transition)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filtered) { timer in CountdownRow(model: model, timer: timer) }
                        if filtered.isEmpty { Text("No matching timers").foregroundStyle(.secondary).padding(30) }
                    }.padding(.horizontal, 22).padding(.vertical, 6)
                }.transition(motion.transition)
            }
            if !model.message.isEmpty { Text(model.message).font(.caption).foregroundStyle(.secondary).padding(8) }
        }.frame(maxWidth: 760, maxHeight: .infinity).frame(maxWidth: .infinity)
            .font(.system(size: 15)).background(ToolStyle.background(scheme))
            .tint(ToolStyle.accent(scheme)).animation(motion.animation, value: composing)
            .onExitCommand(perform: back)
    }
    private var composer: some View {
        let valid = TimerDuration.seconds(model.draftDuration) != nil
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            TextField("Timer name", text: $model.draftName).textFieldStyle(.plain)
                .font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).onSubmit(add)
            TextField("00:00", text: $model.draftDuration).textFieldStyle(.plain)
                .font(.system(size: 68, weight: .light)).monospacedDigit()
                .multilineTextAlignment(.center).focused($durationFocus)
                .accessibilityLabel("Duration in minutes, minutes and seconds, or hours, minutes and seconds")
                .onSubmit(add).padding(.top, 2)
            if !valid {
                Text("Use minutes, mm:ss or h:mm:ss up to 24 hours.").font(.caption).foregroundStyle(.secondary)
            }
            MinuteRuler(duration: $model.draftDuration).frame(maxWidth: 470).padding(.top, 24)
            Spacer(minLength: 12)
            Button(action: add) {
                HStack(spacing: 9) {
                    Image(systemName: "play.fill").font(.system(size: 12))
                    Text("Start").font(.system(size: 16, weight: .medium))
                }.frame(width: 124, height: 44)
                    .foregroundStyle(ToolStyle.background(scheme)).background(ToolStyle.accent(scheme), in: Capsule())
            }.buttonStyle(LauncherHoverStyle(radius: 22)).keyboardShortcut(.defaultAction)
                .disabled(!valid).opacity(valid ? 1 : 0.4)
        }.padding(.horizontal, 24).padding(.bottom, 30)
    }
    private func add() {
        guard let seconds = TimerDuration.seconds(model.draftDuration) else { return }
        if model.add(name: model.draftName, minutes: seconds / 60) {
            model.draftName = ""
            model.creating = false
        }
    }
}

private struct CountdownRow: View {
    @ObservedObject var model: CountdownModel
    let timer: NamedCountdown
    @State private var renaming = false
    @State private var title = ""
    @Environment(\.colorScheme) private var scheme
    @FocusState private var nameFocus: Bool
    private var state: CountdownState { timer.state }
    private var action: String { state.finished ? "Restart" : state.running ? "Pause" : "Resume" }
    private var detail: String {
        if state.finished { return "Finished" }
        if !state.running { return "Paused" }
        return state.duration.truncatingRemainder(dividingBy: 60) == 0
            ? "\(Int(state.duration)/60) min" : TimerDuration.display(state.duration)
    }
    var body: some View {
        let remaining = state.remaining(at: model.now)
        HStack(spacing: 16) {
            Button {
                if state.finished {
                    model.restart(timer.id)
                } else if state.running {
                    model.pause(timer.id)
                } else {
                    model.resume(timer.id)
                }
            } label: {
                Image(systemName: state.finished ? "arrow.counterclockwise" : state.running ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .medium)).frame(width: 38, height: 38)
                    .foregroundStyle(state.running ? ToolStyle.background(scheme) : Color.primary)
                    .background(state.running ? ToolStyle.accent(scheme) : Color.primary.opacity(0.065), in: Circle())
                    .contentShape(Circle())
            }.buttonStyle(LauncherHoverStyle(radius: 19)).help(action).accessibilityLabel(action + " " + timer.displayName)
            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if renaming {
                        TextField("Timer", text: $title).textFieldStyle(.plain).focused($nameFocus)
                            .onSubmit(rename).onChange(of: nameFocus) { _, active in if !active { rename() } }
                    } else {
                        Text(timer.displayName).font(.system(size: 17, weight: .medium)).lineLimit(1)
                            .onTapGesture(count: 2, perform: edit)
                    }
                    if !state.running {
                        Text(detail).foregroundStyle(.secondary).font(.system(size: 13)).fixedSize()
                    }
                    Spacer(minLength: 4)
                    Text(TimerDuration.display(remaining)).font(.system(size: 22, weight: .regular)).monospacedDigit()
                        .foregroundStyle(state.running ? Color.primary : Color.secondary).fixedSize()
                }
                GeometryReader { proxy in
                    let fraction = min(1, remaining / max(1, state.duration))
                    Capsule().fill(.primary.opacity(0.08))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.primary.opacity(state.running ? 0.84 : 0.28))
                                .frame(width: max(0, proxy.size.width * fraction))
                                .animation(PanelMotion.current.feedback, value: fraction)
                        }
                }.frame(height: 3)
            }.help(detail)
            Menu {
                Button("Rename", action: edit)
                Button("Restart") { model.restart(timer.id) }
                Button("Delete", role: .destructive) { model.remove(timer.id) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 17)).frame(width: 28, height: 32)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Timer actions")
        }.frame(height: model.timers.count >= 4 ? 73 : 83).padding(.horizontal, 10)
    }
    private func edit() {
        title = timer.name
        renaming = true
        nameFocus = true
    }
    private func rename() {
        guard renaming else { return }
        renaming = false
        model.rename(timer.id, title)
    }
}

struct ActiveTimerButton: View {
    @ObservedObject var model: CountdownModel
    let action: () -> Void
    var body: some View {
        let running = model.timers.compactMap(\.state.deadline)
        if let first = running.min() {
            Button(action: action) {
                HStack(spacing: 5) {
                    Image(systemName: "timer")
                    Text(TimerDuration.display(first.timeIntervalSince(model.now))).monospacedDigit()
                    if running.count > 1 { Text("+\(running.count - 1)").foregroundStyle(.secondary) }
                }.font(.system(size: 13, weight: .medium)).fixedSize()
            }.buttonStyle(LauncherHoverStyle(horizontal: 6, vertical: 5)).help("Open timers")
        }
    }
}
