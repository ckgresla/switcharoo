import IOKit.ps
import SwiftUI

struct PowerLevel: Equatable {
    let name: String
    let percent: Int

    static func connected(_ data: Data) -> [Self] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let sections = root["SPBluetoothDataType"] as? [[String: Any]]
        else { return [] }
        var levels: [Self] = []
        for section in sections {
            guard let devices = section["device_connected"] as? [[String: [String: Any]]] else { continue }
            for device in devices {
                for (name, fields) in device {
                    for key in fields.keys.sorted() where key.hasPrefix("device_batteryLevel") {
                        let value = String(describing: fields[key] ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "%")))
                        guard let n = Int(value), (0...100).contains(n) else { continue }
                        let suffix = String(key.dropFirst("device_batteryLevel".count))
                        levels.append(Self(name: suffix.isEmpty ? name : "\(name) · \(suffix)", percent: n))
                    }
                }
            }
        }
        return levels
    }
    static func local() -> [Self] {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return [] }
        return list.compactMap { source in
            guard let props = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                let level = props[kIOPSCurrentCapacityKey] as? Int,
                let max = props[kIOPSMaxCapacityKey] as? Int, max > 0
            else { return nil }
            let name =
                props[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
                ? "Mac" : props[kIOPSNameKey] as? String ?? "Battery"
            return Self(name: name, percent: Int((100 * Double(level) / Double(max)).rounded()))
        }
    }
}

/// One cache across displays. No polling or subprocess when the widget is hidden.
final class PowerLevels: ObservableObject {
    static let shared = PowerLevels()
    @Published private(set) var levels = [PowerLevel]()
    private var refreshed = Date.distantPast
    private var timer: Timer?
    private var loading = false
    func setVisible(_ visible: Bool) {
        guard visible else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 15
    }
    private func refresh() {
        guard !loading, Date().timeIntervalSince(refreshed) > 60 else { return }
        loading = true
        DispatchQueue.global(qos: .utility).async {
            let local = PowerLevel.local()
            DispatchQueue.main.async { if self.levels.isEmpty { self.levels = local } }
            let task = Process()
            let out = Pipe()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            task.arguments = ["SPBluetoothDataType", "-json", "-timeout", "10"]
            task.standardOutput = out
            task.standardError = FileHandle.nullDevice
            let devices: [PowerLevel]
            do {
                try task.run()
                devices = PowerLevel.connected(out.fileHandleForReading.readDataToEndOfFile())
            } catch { devices = [] }
            DispatchQueue.main.async {
                self.levels = local + devices
                self.loading = false
                self.refreshed = Date()
            }
        }
    }
}

struct BatteryWidget: View {
    var layout: WidgetStyle = .standard
    @ObservedObject private var power = PowerLevels.shared
    var body: some View {
        let levels = power.levels
        if levels.isEmpty {
            Label("No battery data", systemImage: "battery.0percent").font(.system(size: 14))
        } else {
            TimelineView(.periodic(from: .now, by: 6)) { tick in
                let count = layout == .compact ? 1 : layout == .large ? 4 : 3
                let offset = Int(tick.date.timeIntervalSince1970 / 6) % ((levels.count + count - 1) / count) * count
                VStack(spacing: 3) {
                    ForEach(offset..<min(offset + count, levels.count), id: \.self) { i in
                        let entry = levels[i]
                        HStack {
                            Text(entry.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("\(entry.percent)%").monospacedDigit().fixedSize()
                        }.font(.system(size: 14, weight: .medium))
                    }
                }
            }
        }
    }
}

struct TimerWidget: View {
    @ObservedObject var model: CountdownModel
    var layout: WidgetStyle = .standard
    var body: some View {
        if let next = model.timers.filter({ $0.state.running }).min(by: {
            $0.state.remaining(at: model.now) < $1.state.remaining(at: model.now)
        }) {
            if layout != .compact { Text(next.displayName).font(.system(size: 13)).lineLimit(1).opacity(0.72) }
            Text(TimerDuration.display(next.state.remaining(at: model.now)))
                .font(.system(size: layout == .large ? 36 : 22, weight: .medium)).monospacedDigit()
            if layout == .large {
                Text(model.now.addingTimeInterval(next.state.remaining(at: model.now)), style: .time)
                    .font(.system(size: 13)).opacity(0.72)
            }
        } else {
            Label("No active timers", systemImage: "timer").font(.system(size: 14))
        }
    }
}
