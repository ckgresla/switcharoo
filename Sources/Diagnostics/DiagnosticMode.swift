import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement

extension App {
    func runDiagnostic() -> Bool {
        if CommandLine.arguments.contains("--index-benchmark") {
            WindowDiagnostics.shared.measureIndex()
            return true
        }
        if CommandLine.arguments.contains("--lookup-check") {
            lookupCheck()
            return true
        }
        if CommandLine.arguments.contains("--now-playing-check") {
            // Read a single event from the bundled listener. Do not print media metadata.
            let listener = MediaEvents()
            listener.observe(change: { item in
                print("Now Playing event received, active:", item != nil, "seek:", item?.seek(0) != nil)
                listener.stop()
                NSApp.terminate(nil)
            }, unavailable: { exit(1) })
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { listener.stop(); exit(2) }
            return true
        }
        if CommandLine.arguments.contains("--workspace-checks") {
            workspaceChecks()
            return true
        }
        if CommandLine.arguments.contains("--fullscreen-test"), let pid = pid_t(CommandLine.arguments.last ?? "") {
            WindowDiagnostics.shared.checkFullscreen(pid)
            return true
        }
        if CommandLine.arguments.contains("--window-search-preview") {
            LauncherDiagnostics.renderSwitcherModes()
            NSApp.terminate(nil)
            return true
        }
        if CommandLine.arguments.contains("--readme-preview") || CommandLine.arguments.contains("--adaptive-preview") {
            LauncherDiagnostics.renderReadme()
            return true
        }
        if CommandLine.arguments.contains("--focus-handoff-regression") {
            installMenu()
            buildPanel()
            LauncherController.shared.runHandoffRegression(app: self)
            return true
        }
        if CommandLine.arguments.contains("--launcher-responsiveness") {
            installMenu()
            buildPanel()
            LauncherController.shared.runResponsiveness()
            return true
        }
        if CommandLine.arguments.contains("--focus-regression") {
            installMenu()
            buildPanel()
            LauncherController.shared.runFocusRegression(app: self)
            return true
        }
        if CommandLine.arguments.contains("--launcher-benchmark") {
            installMenu()
            buildPanel()
            LauncherDiagnostics.renderSwitcherModes()
            LauncherController.shared.show(preview: true)
            for index in 1...6 {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.15) {
                    LauncherController.shared.dismiss()
                    LauncherController.shared.show(preview: true)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                LauncherController.shared.snapshot(
                    to: URL(fileURLWithPath: "/tmp/switcharoo-launcher-benchmark.png"), dark: false)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { NSApp.terminate(nil) }
            return true
        }
        if CommandLine.arguments.contains("--launcher-demo")
            || CommandLine.arguments.contains("--launcher-preview")
        {
            installMenu()
            buildPanel()
            LauncherController.shared.show(
                CommandLine.arguments.contains("--calculator-preview") ? .calculator : .search, preview: true)
            if CommandLine.arguments.contains("--interaction-preview") {
                LauncherController.shared.previewInteractions()
                return true
            }
            if CommandLine.arguments.contains("--anchor-preview") {
                LauncherController.shared.previewAnchoring()
                return true
            }
            if CommandLine.arguments.contains("--launcher-preview") {
                LauncherController.shared.snapshot(
                    to: URL(fileURLWithPath: "/tmp/switcharoo-launcher-light.png"), dark: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    LauncherController.shared.snapshot(
                        to: URL(fileURLWithPath: "/tmp/switcharoo-launcher-dark.png"), dark: true)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    LauncherController.shared.model.navigate(.timers)
                    LauncherController.shared.snapshot(
                        to: URL(fileURLWithPath: "/tmp/switcharoo-modal-timers.png"), dark: true)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    LauncherController.shared.model.navigate(.schedule)
                    LauncherController.shared.snapshot(
                        to: URL(fileURLWithPath: "/tmp/switcharoo-modal-schedule.png"), dark: true)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { NSApp.terminate(nil) }
            }
            return true
        }
        if CommandLine.arguments.contains("--wm-smoke-test") {
            WindowDiagnostics.shared.run()
            return true
        }
        if CommandLine.arguments.contains("--tools-preview") {
            ToolWindowHost.shared.snapshot(
                .schedule, to: URL(fileURLWithPath: "/tmp/switcharoo-schedule-light.png"), dark: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                ToolWindowHost.shared.snapshot(
                    .schedule, to: URL(fileURLWithPath: "/tmp/switcharoo-schedule-dark.png"), dark: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                ToolWindowHost.shared.snapshot(
                    .timer, to: URL(fileURLWithPath: "/tmp/switcharoo-timers-light.png"), dark: false)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                ToolWindowHost.shared.snapshot(
                    .timer, to: URL(fileURLWithPath: "/tmp/switcharoo-timers-dark.png"), dark: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { NSApp.terminate(nil) }
            return true
        }
        if CommandLine.arguments.contains("--timers-ui-test") {
            installMenu()
            ToolWindowHost.shared.show(.timer, preview: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 90) { NSApp.terminate(nil) }
            return true
        }
        if CommandLine.arguments.contains("--tools-only") {
            installMenu()
            ToolWindowHost.shared.show(.schedule)
            return true
        }
        if CommandLine.arguments.contains("--wm-preview") {
            WMPreferencesController.shared.snapshot(
                to: URL(fileURLWithPath: "/tmp/switcharoo-preferences-light.png"), dark: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                WMPreferencesController.shared.snapshot(
                    to: URL(fileURLWithPath: "/tmp/switcharoo-preferences-dark.png"), dark: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { NSApp.terminate(nil) }
            return true
        }
        return false
    }
}
