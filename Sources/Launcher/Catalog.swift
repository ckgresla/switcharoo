import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

struct LaunchableApplication: Identifiable, Equatable {
    var id: String { url.path }
    let name: String
    let url: URL
    let bundleID: String?
}
final class ApplicationCatalog: ObservableObject {
    static let shared = ApplicationCatalog()
    @Published private(set) var applications: [LaunchableApplication] = []
    @Published private(set) var runningPaths = Set<String>()
    private var workspaceObservers: [NSObjectProtocol] = []
    init() {
        if CommandLine.arguments.contains("--readme-preview") {
            applications = ["Finder", "Notes", "Safari", "Mail", "Music", "Calendar"].map { name in
                let url = name == "Finder" ? "/System/Library/CoreServices/Finder.app" :
                    (name == "Safari" ? "/Applications/" : "/System/Applications/") + name + ".app"
                return LaunchableApplication(name: name, url: URL(fileURLWithPath: url), bundleID: nil)
            }
            runningPaths = Set(applications.map(\.id))
            return
        }
        updateRunningPaths()
        for name in [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
        ] {
            workspaceObservers.append(
                NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
                    [weak self] _ in
                    self?.updateRunningPaths()
                    self?.refresh(force: true)
                })
        }
    }
    private func updateRunningPaths() {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        runningPaths = Set(running.compactMap(\.bundleURL).map(\.path))
        // A launch must be searchable immediately, even while a scan is in flight.
        var merged = applications
        for app in running {
            guard let url = app.bundleURL, app.bundleIdentifier != Bundle.main.bundleIdentifier else { continue }
            let entry = LaunchableApplication(
                name: LauncherSearch.applicationName([app.localizedName], url: url), url: url,
                bundleID: app.bundleIdentifier)
            if let index = merged.firstIndex(where: {
                $0.id == entry.id || (entry.bundleID != nil && $0.bundleID == entry.bundleID)
            }) {
                merged[index] = entry
            } else {
                merged.append(entry)
            }
        }
        let sorted = merged.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if applications != sorted { applications = sorted }
    }
    private var loading = false
    private var refreshPending = false
    private(set) var refreshedAt: Date?
    private var icons: [String: NSImage] = [:]
    func refresh(force: Bool = false) {
        guard !CommandLine.arguments.contains("--readme-preview") else { return }
        guard !loading else {
            refreshPending = refreshPending || force
            return
        }
        guard force || (refreshedAt.map({ Date().timeIntervalSince($0) > 60 }) ?? true) else { return }
        loading = true
        if applications.isEmpty {
            applications = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
                .compactMap { app in
                    guard let url = app.bundleURL else { return nil }
                    return LaunchableApplication(
                        name: LauncherSearch.applicationName([app.localizedName], url: url), url: url,
                        bundleID: app.bundleIdentifier)
                }
        }
        // Finder lives directly in CoreServices, outside its Applications subfolder.
        let runningURLs = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleURL)
        let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        let knownURLs = runningURLs + [finderURL].compactMap { $0 }
        DispatchQueue.global(qos: .utility).async {
            let roots = [
                "/Applications", "/System/Applications", "/System/Library/CoreServices/Applications",
                NSHomeDirectory() + "/Applications",
            ].map { URL(fileURLWithPath: $0) }
            var found: [LaunchableApplication] = []
            var seen = Set<String>()
            for url in LauncherSearch.applicationURLs(in: roots, including: knownURLs) {
                let bundle = Bundle(url: url)
                if bundle?.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool == true { continue }
                let key = bundle?.bundleIdentifier ?? url.path
                guard seen.insert(key).inserted, key != Bundle.main.bundleIdentifier else { continue }
                let name = LauncherSearch.applicationName(
                    [
                        bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
                        bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String,
                    ], url: url)
                found.append(.init(name: name, url: url, bundleID: bundle?.bundleIdentifier))
            }
            let sorted = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            DispatchQueue.main.async {
                self.applications = sorted
                // Do not let a scan overwrite applications launched since it began.
                self.updateRunningPaths()
                self.loading = false
                self.refreshedAt = Date()
                if self.refreshPending {
                    self.refreshPending = false
                    self.refresh(force: true)
                }
            }
        }
    }
    func icon(_ app: LaunchableApplication) -> NSImage {
        if let cached = icons[app.id] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: app.url.path)
        icons[app.id] = icon
        return icon
    }
}
