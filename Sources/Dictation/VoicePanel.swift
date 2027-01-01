import SwiftUI

/// Capture and drawing have separate clocks. On release, freeze the last
/// sample and let a small wave travel across the same row of marks.
private struct InputLevel: View {
    @ObservedObject var voice: Dictation
    var preview = false
    var small = false
    var working = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let animated = !reduced && PanelMotion.current != .instant
        let busy = preview ? working : voice.processingStarted != nil
        TimelineView(.animation(minimumInterval: 1 / 30, paused: preview || (busy && !animated))) { tick in
            let ready = preview || voice.captureReady
            let now = tick.date
            let elapsed = preview ? 0.36 : max(0, now.timeIntervalSince(voice.started))
            let writing = preview ? 0.67 : max(0, now.timeIntervalSince(voice.processingStarted ?? now))
            let ink: Color = scheme == .dark ? .white : .black
            let pulse = min(1, elapsed.truncatingRemainder(dividingBy: 1.9) / 1.33)
            let meter = voice.meter
            HStack(spacing: 13) {
                ZStack {
                    if busy {
                        Circle().trim(from: 0, to: animated ? 0.72 : 1)
                            .stroke(ink, style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                            .rotationEffect(.degrees(animated ? writing * 320 : 0))
                    } else {
                        Circle().fill(ink.opacity(ready ? 1 : 0.22))
                            .background {
                                if ready && animated {
                                    Circle().fill(ink.opacity(0.22 * (1 - pulse))).scaleEffect(1 + 2 * pulse)
                                }
                            }
                    }
                }.frame(width: 7, height: 7)
                Canvas { context, size in
                    let width: CGFloat = small ? 2.2 : 2.7
                    let count = min(86, max(2, Int((size.width + 2) / (small ? 4 : 5.2))))
                    let step = (size.width - width) / CGFloat(count - 1)
                    let levels = meter.bars(count: count, at: voice.processingStarted ?? now)
                    let blend = busy ? (animated ? min(1, writing / 0.26) : 1) : 0
                    let head = writing.truncatingRemainder(dividingBy: 1.28) - 0.14
                    for i in 0..<count {
                        let x = Double(i) / Double(count - 1)
                        let level = preview ? Self.example(x) : levels[i]
                        let distance = (x - head) * 13
                        let stroke = !busy ? 0 : animated ? exp(-distance * distance) * 0.65
                            + exp(-pow(distance + 1.9, 2)) * 0.29 : (abs(x - 0.5) < 0.05 ? 0.36 : 0)
                        let amount = level * (1 - blend) + stroke * blend
                        let height = width + (small ? 18 : 26) * amount
                        let rect = CGRect(x: CGFloat(i) * step, y: (size.height - height) / 2,
                                          width: width, height: height)
                        let opacity = 0.58 + min(1, 3 * amount) * 0.42
                        context.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .color(ink.opacity(opacity)))
                    }
                }
            }.padding(.horizontal, 15).frame(height: 34)
        }.accessibilityLabel(busy ? "Transcribing" : (preview || voice.captureReady ? "Recording" : "Starting microphone"))
    }
    private static func example(_ x: Double) -> Double {
        let syllable = 0.9 * exp(-pow((x - 0.29) * 11, 2)) + 0.8 * exp(-pow((x - 0.68) * 8, 2))
        return (0.08 + syllable) * (0.63 + 0.37 * sin(x * 72))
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
        let busy = preview ? working : voice.processingStarted != nil
        Button(action: voice.togglePreview) {
            VStack(spacing: 0) {
                if live {
                    Text(line.isEmpty && !busy ? "Listening…" : line)
                        .font(.system(size: 15)).lineSpacing(2).lineLimit(3).truncationMode(.head)
                        .foregroundStyle(line.isEmpty ? Color.secondary : .primary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(.horizontal, 18).padding(.top, 12)
                }
                InputLevel(voice: voice, preview: preview, small: true, working: working).frame(height: 40)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).allowsHitTesting(!busy)
            .accessibilityLabel(busy ? "Transcribing" : (live ? "Show waveform" : "Show live text"))
            .accessibilityValue(line)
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
                if voice.phase == .recording || voice.phase == .decoding {
                    InputLevel(voice: voice).frame(width: 218)
                    Text(timerInterval: voice.started...max(voice.started, voice.processingStarted ?? .distantFuture),
                         countsDown: false).monospacedDigit().font(.system(size: 24))
                } else if voice.phase != .idle || voice.download != nil {
                    ProgressView().controlSize(.small)
                    Text(voice.download ?? "Preparing…")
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
                    Button("Insert") { TextDelivery.insert(voice.transcript, destination: .reviewed) }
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
