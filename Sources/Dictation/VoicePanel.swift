import SwiftUI

/// Each bar is a recent peak from the live mic. Only the meter redraws at 24 Hz.
private struct InputLevel: View {
    @ObservedObject var voice: Dictation
    var preview = false
    var small = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    // The live text card has room for 86 peaks. The pill uses the newest 31.
    @State private var levels = Array(repeating: 0.0, count: 86)
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 24)) { tick in
            let ready = preview || voice.captureReady
            let ink: Color = scheme == .dark ? .white : .black
            let elapsed = preview ? 0.36 : max(0, tick.date.timeIntervalSince(voice.started))
            let pulse = min(1, elapsed.truncatingRemainder(dividingBy: 1.9) / 1.33)
            HStack(spacing: 13) {
                Circle().fill(ink.opacity(ready ? 1 : 0.22))
                    .frame(width: 7, height: 7)
                    .background {
                        if ready && !reduced && PanelMotion.current != .instant {
                            Circle().fill(ink.opacity(0.24 * (1 - pulse))).scaleEffect(1 + 2 * pulse)
                        }
                    }
                Canvas { context, size in
                    let width: CGFloat = small ? 2 : 2.7
                    let count = min(levels.count, max(2, Int((size.width + 2) / (small ? 4 : 5.2))))
                    let step = (size.width - width) / CGFloat(count - 1)
                    for i in 0..<count {
                        let level = preview ? abs(sin(Double(i) * 0.32) * cos(Double(i) * 1.73))
                            : levels[levels.count - count + i]
                        let height = 3 + (small ? 16 : 26) * sqrt(level)
                        let rect = CGRect(x: CGFloat(i) * step, y: (size.height - height) / 2,
                                          width: width, height: height)
                        context.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .foreground)
                    }
                }
            }.padding(.horizontal, 15).frame(height: 34)
            .onChange(of: tick.date) { _, _ in
                levels.removeFirst()
                levels.append(voice.level)
            }
        }.accessibilityLabel(voice.captureReady || preview ? "Recording" : "Starting microphone")
    }
}
struct CompactVoice: View {
    @ObservedObject var voice: Dictation
    var preview = false
    var sample: String?
    private var live: Bool { preview ? sample != nil : voice.showsLiveText }
    private var line: String { sample ?? voice.liveText }
    var working = false
    var body: some View {
        Group {
            if working || (voice.phase == .decoding && !preview) {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text("Transcribing…").font(.system(size: 13, weight: .medium))
                }
            } else {
                Button(action: voice.togglePreview) {
                    VStack(spacing: 0) {
                        if live {
                            Text(line.isEmpty ? "Listening…" : line)
                                .font(.system(size: 15)).lineSpacing(2).lineLimit(3).truncationMode(.head)
                                .foregroundStyle(line.isEmpty ? Color.secondary : .primary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                                .padding(.horizontal, 18).padding(.top, 12)
                        }
                        InputLevel(voice: voice, preview: preview, small: true).frame(height: 40)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(live ? "Show waveform" : "Show live text")
                    .accessibilityValue(line)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    InputLevel(voice: voice).frame(width: 218)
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
                    Button("Cancel") { voice.cancel() }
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
