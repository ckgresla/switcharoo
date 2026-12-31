import SwiftUI

/// Each bar is a recent peak from the live mic. Only the meter redraws at 24 Hz.
private struct InputLevel: View {
    @ObservedObject var voice: Dictation
    var preview = false
    @State private var levels = Array(repeating: 0.0, count: 28)
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 24)) { tick in
            HStack(spacing: 2.5) {
                ForEach(levels.indices, id: \.self) { i in
                    let level = preview ? abs(sin(Double(i) * 0.32) * cos(Double(i) * 1.73)) : levels[i]
                    Capsule().frame(width: 2.7, height: 3 + 26 * sqrt(level))
                }
            }.frame(height: 34).onChange(of: tick.date) { _, _ in
                levels.removeFirst()
                levels.append(voice.level)
            }
        }.accessibilityLabel("Microphone level")
    }
}
struct CompactVoice: View {
    @ObservedObject var voice: Dictation
    var preview = false
    var sample: String?
    private var live: Bool { preview ? sample != nil : voice.showsLiveText }
    private var line: String { sample ?? voice.liveText }
    private var finalizing: Bool { voice.phase == .decoding && !preview }
    var body: some View {
        HStack(spacing: 14) {
            QuietIcon(name: "xmark", title: "Cancel recording") {
                LauncherController.shared.dismiss(restoreFocus: true)
            }
            if voice.phase == .recording || preview || (live && finalizing) {
                Button(action: voice.togglePreview) {
                    Group {
                        if live {
                            Text(line.isEmpty ? (finalizing ? "Transcribing…" : "Listening…") : line)
                                .font(.system(size: 16)).lineSpacing(2).lineLimit(2).truncationMode(.head)
                                .foregroundStyle(line.isEmpty ? Color.secondary : .primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityLabel("Live text").accessibilityValue(line)
                        } else {
                            InputLevel(voice: voice, preview: preview)
                        }
                    }.frame(height: 42).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(finalizing)
                    .help(live ? "Show waveform" : "Show live text")
                    .accessibilityLabel(live ? "Show waveform" : "Show live text")
                if preview {
                    Text("0:12").monospacedDigit()
                } else {
                    Text(voice.started, style: .timer).monospacedDigit().fixedSize()
                }
                if finalizing {
                    ProgressView().controlSize(.small).frame(width: 34, height: 34)
                } else {
                    QuietIcon(name: "checkmark", title: "Stop and insert", prominent: true) {
                        voice.finish(insert: true)
                    }.keyboardShortcut(.return, modifiers: [])
                }
            } else {
                ProgressView().controlSize(.small)
                Text(voice.phase == .decoding ? "Transcribing…" : "Preparing…").frame(
                    width: 172, alignment: .leading)
            }
        }.padding(.horizontal, live ? 16 : 0).font(.system(size: 14, weight: .medium)).frame(
            maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DictationPage: View {
    @ObservedObject private var voice = Dictation.shared
    @ObservedObject private var history = VoiceHistory.shared
    @ObservedObject private var shortcuts = AppShortcuts.shared
    @ObservedObject private var workspace = Workspace.shared
    @ObservedObject var launcher: LauncherModel
    @State private var copied = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if voice.compact {
            CompactVoice(voice: voice)
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Button(action: launcher.back) {
                        Image(systemName: "chevron.left").frame(width: 30, height: 32)
                    }
                    .buttonStyle(LauncherHoverStyle()).help("Back · Esc").accessibilityLabel("Back")
                    Text("Voice Transcription").font(.system(size: 18, weight: .semibold))
                    if history.visible { Text("·  History").foregroundStyle(.secondary) }
                    LauncherDragArea().frame(maxWidth: .infinity, maxHeight: .infinity)
                    if history.visible {
                        QuietIcon(name: "mic", title: "Return to microphone") {
                            if history.changed { history.back() } else { history.visible = false }
                        }
                    } else {
                        QuietIcon(name: "clock.arrow.circlepath", title: "History") {
                            history.show()
                        }.disabled(voice.phase != .idle).keyboardShortcut("h", modifiers: [.command, .shift])
                    }
                }.padding(.leading, 16).padding(.trailing, 24).frame(height: 68)
                if history.visible {
                    VoiceHistoryBody(history: history).transition(PanelMotion.current.transition)
                } else {
                    recording.padding(.horizontal, 28).padding(.bottom, 24).transition(
                        PanelMotion.current.transition)
                }
            }.font(.system(size: 15)).animation(PanelMotion.current.animation, value: history.visible)
                .onExitCommand(perform: launcher.back)
        }
    }
    private var recording: some View {
        VStack(spacing: 16) {
            if !voice.transcript.isEmpty && voice.phase == .idle {
                TextEditor(text: $voice.transcript).font(.system(size: 18)).lineSpacing(6)
                    .scrollContentBackground(.hidden).padding(.horizontal, -5).accessibilityLabel(
                        "Current dictation")
            } else {
                Spacer(minLength: 0)
                if voice.phase == .recording {
                    InputLevel(voice: voice)
                    Text(voice.started, style: .timer).monospacedDigit().font(.system(size: 24))
                } else if voice.phase != .idle || voice.download != nil {
                    ProgressView().controlSize(.small)
                    Text(voice.download ?? (voice.phase == .decoding ? "Transcribing…" : "Preparing…"))
                } else if let model = voice.model, !model.installed {
                    Button("Download \(model.name) · \(model.size_mb) MB", action: { voice.fetch() })
                        .buttonStyle(ToolButton(prominent: true))
                } else if voice.model != nil {
                    Button(action: voice.begin) {
                        Image(systemName: "mic.fill").font(.system(size: 25)).frame(width: 62, height: 62)
                            .foregroundStyle(ToolStyle.background(scheme)).background(
                                ToolStyle.accent(scheme), in: Circle())
                    }.buttonStyle(LauncherHoverStyle(radius: 31)).accessibilityLabel("Record")
                        .keyboardShortcut("d", modifiers: [.command, .shift])
                    Text("Click to record").font(.system(size: 17, weight: .medium))
                } else if voice.issue.isEmpty {
                    ProgressView().controlSize(.small)
                }
                Spacer(minLength: 0)
            }
            if !voice.issue.isEmpty { Text(voice.issue).font(.system(size: 13)).textSelection(.enabled) }
            HStack(spacing: 10) {
                if voice.phase == .recording {
                    Button("Cancel", action: voice.cancel)
                    Spacer()
                    Button("Stop and review") { voice.finish() }.keyboardShortcut(.return, modifiers: [])
                        .buttonStyle(ToolButton(prominent: true))
                } else if voice.phase == .idle && !voice.transcript.isEmpty {
                    QuietIcon(name: "mic", title: "Continue dictation") { voice.begin() }
                        .disabled(voice.model?.installed != true)
                    Button("Clear") { voice.transcript = "" }
                    Spacer()
                    Button("Save snippet") { launcher.editSnippet(voice.transcript) }
                    Button(copied ? "Copied" : "Copy") {
                        TextDelivery.copy(voice.transcript)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                    }
                    Button("Insert") { TextDelivery.insert(voice.transcript) }
                        .buttonStyle(ToolButton(prominent: true)).keyboardShortcut(.return, modifiers: .command)
                } else {
                    Button {
                        launcher.navigate(.settings)
                        launcher.openSection("Voice")
                        voice.scan()
                    } label: {
                        Label(voice.model?.name ?? "Voice settings", systemImage: "waveform")
                    }.buttonStyle(.plain).disabled(voice.phase != .idle)
                    Spacer()
                    Text(workspace.config.saveDictations == false ? "History off" : "Saved locally")
                    Text(workspace.config.pushToTalk == false ? "Toggle" : "Hold")
                    LauncherKeycap(text: WMRecorderButton.label(shortcuts.configuration[.dictation]))
                }
            }.buttonStyle(ToolButton()).font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }
}
