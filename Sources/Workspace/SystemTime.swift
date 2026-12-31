import AppKit
import Combine

/// Publish a concrete snapshot. Comparing two autoupdating zones after travel
/// would lose the old calendar day needed by Schedule.
final class SystemTime: ObservableObject {
    static let shared = SystemTime()
    @Published private(set) var zone: TimeZone
    let now: () -> Date
    private let readZone: () -> TimeZone
    private var subscriptions = Set<AnyCancellable>()
    init(center: NotificationCenter = .default, now: @escaping () -> Date = Date.init,
         readZone: @escaping () -> TimeZone = {
             TimeZone(identifier: TimeZone.autoupdatingCurrent.identifier) ?? .current
         }) {
        self.now = now
        self.readZone = readZone
        zone = readZone()
        for name in [Notification.Name.NSSystemTimeZoneDidChange, .NSSystemClockDidChange,
                     .NSCalendarDayChanged, NSLocale.currentLocaleDidChangeNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.reload() }.store(in: &subscriptions)
        }
        if center === NotificationCenter.default {
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
                .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reload() }.store(in: &subscriptions)
        }
    }
    private func reload() {
        NSTimeZone.resetSystemTimeZone()
        zone = readZone()
    }
    static func rebase(day: Date, previous: Date, now: Date, from old: TimeZone, to new: TimeZone) -> Date {
        var before = Calendar.autoupdatingCurrent
        before.timeZone = old
        var after = before
        after.timeZone = new
        if before.isDate(day, inSameDayAs: previous) { return after.startOfDay(for: now) }
        return after.date(from: before.dateComponents([.year, .month, .day], from: day)) ?? day
    }
}
