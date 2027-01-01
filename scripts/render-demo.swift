import AVFoundation
import AppKit

// Compose offscreen native captures at their original scale. The cursor and
// transitions are scripted so a repeatable demo needs no screen access.
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
let fps: Int32 = 30
let width = 1920
let height = 1080
let input = AVAssetWriterInput(
    mediaType: .video,
    outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: 1_450_000, AVVideoMaxKeyFrameIntervalKey: 24,
            AVVideoAllowFrameReorderingKey: false,
        ],
    ])
let buffers = AVAssetWriterInputPixelBufferAdaptor(
    assetWriterInput: input,
    sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferCGImageCompatibilityKey as String: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
    ])
writer.add(input)
writer.shouldOptimizeForNetworkUse = true
guard writer.startWriting() else { fatalError(String(describing: writer.error)) }
writer.startSession(atSourceTime: .zero)

var frameNumber: Int64 = 0
func render(_ draw: () -> Void) -> CVPixelBuffer {
    var pixel: CVPixelBuffer?
    let status = CVPixelBufferPoolCreatePixelBuffer(nil, buffers.pixelBufferPool!, &pixel)
    guard status == 0, let pixel else { fatalError("Missing video buffer") }
    CVPixelBufferLockBaseAddress(pixel, [])
    defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
    let context = CGContext(
        data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height,
        bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
    context.scaleBy(x: 2, y: 2)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return pixel
}
func emit(_ pixel: CVPixelBuffer, count: Int = 1) {
    for _ in 0..<count {
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { fatalError(String(describing: writer.error)) }
            Thread.sleep(forTimeInterval: 0.003)
        }
        let time = CMTime(value: frameNumber, timescale: fps)
        guard buffers.append(pixel, withPresentationTime: time) else {
            fatalError(String(describing: writer.error))
        }
        frameNumber += 1
    }
}

var cache: [String: NSImage] = [:]
func asset(_ name: String) -> NSImage {
    if let ready = cache[name] { return ready }
    let prefix = ["actions-", "style-", "explorer-"].contains(where: name.hasPrefix) ? "" : "readme-"
    let file = "/tmp/switcharoo-" + prefix + name + ".png"
    guard let rep = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: file))) else {
        fatalError("Missing " + file)
    }
    // Captures can come from either a Retina or a standard display.
    let density: CGFloat
    if name == "compact" {
        density = CGFloat(rep.pixelsWide) / 600
    } else {
        density = CGFloat(asset("compact").representations[0].pixelsWide) / 600
    }
    let image = NSImage(
        size: CGSize(width: CGFloat(rep.pixelsWide) / density, height: CGFloat(rep.pixelsHigh) / density))
    image.addRepresentation(rep)
    cache[name] = image
    return image
}

let logo = NSImage(contentsOfFile: "Resources/MenuKangaroo.png")!
let ink = NSColor(white: 0.10, alpha: 1)
let paper = NSGradient(starting: NSColor(white: 0.988, alpha: 1), ending: NSColor(white: 0.916, alpha: 1))!
func ease(_ t: CGFloat) -> CGFloat {
    let x = min(1, max(0, t))
    return x * x * (3 - 2 * x)
}
func label(
    _ string: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight,
    right: Bool = false, color: NSColor = ink
) {
    let text = NSAttributedString(
        string: string,
        attributes: [
            .foregroundColor: color, .font: NSFont.systemFont(ofSize: size, weight: weight),
        ])
    text.draw(at: CGPoint(x: right ? x - text.size().width : x, y: y - text.size().height / 2))
}
func capsule(_ rect: CGRect, _ radius: CGFloat, _ color: NSColor) {
    color.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
}

// All coordinates in the overlay callback are in the original capture's points.
func card(
    _ name: String, _ t: CGFloat, x: CGFloat = 480, y: CGFloat = 274,
    zoom: CGFloat = 1, overlay: ((CGSize) -> Void)? = nil
) {
    let image = asset(name)
    let size = image.size
    let scale = min(398 / size.height, 768 / size.width, zoom) * (1 - 0.036 * (1 - ease(t / 0.34)))
    let cg = NSGraphicsContext.current!.cgContext
    cg.saveGState()
    cg.translateBy(x: x - size.width * scale / 2, y: y - size.height * scale / 2 - 8 * (1 - ease(t / 0.32)))
    cg.scaleBy(x: scale, y: scale)
    cg.interpolationQuality = .high
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -10), blur: 38, color: NSColor.black.withAlphaComponent(0.13).cgColor)
    let bounds = CGRect(origin: .zero, size: size)
    image.draw(in: bounds)
    cg.restoreGState()
    overlay?(size)
    cg.restoreGState()
}
func click(_ x: CGFloat, _ y: CGFloat, _ t: CGFloat) {
    guard t > 0 && t < 0.56 else { return }
    let r = 5 + 18 * ease(t / 0.56)
    let color = NSColor(srgbRed: 0.247, green: 0.471, blue: 0.71, alpha: 1)
    capsule(
        CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), r,
        color.withAlphaComponent(0.3 * (1 - ease(t / 0.56))))
    capsule(CGRect(x: x - 4, y: y - 4, width: 8, height: 8), 4, color.withAlphaComponent(1 - ease(t / 0.44)))
}
func typing(_ name: String, _ text: String, _ t: CGFloat) {
    let count = Int(min(CGFloat(text.count), max(0, t * 11)))
    if count == text.count {
        card(name, t - CGFloat(count) / 11)
        return
    }
    card("compact", 1) { _ in
        let part = String(text.prefix(count))
        let w = (part as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 20)]).width
        label(part, 63, 36, 20, .regular)
        capsule(CGRect(x: 65 + w, y: 24, width: 1.6, height: 24), 0.8, ink)
    }
}
struct Scene {
    let duration: CGFloat, section: String, caption: String, keys: String
    let draw: (CGFloat) -> Void
    init(
        _ duration: CGFloat, _ section: String, _ caption: String, _ keys: String,
        _ draw: @escaping (CGFloat) -> Void
    ) {
        (self.duration, self.section, self.caption, self.keys, self.draw) = (duration, section, caption, keys, draw)
    }
}
let scenes: [Scene] = [
    Scene(2.8, "Launcher", "Check the time without leaving your keyboard", "⌥ ⌘ Space") { t in
        typing("now", "now", t - 0.65)
    },
    Scene(2.1, "Launcher", "Launch an app", "Return") { t in typing("launcher", "Finder", t) },
    Scene(3.2, "Calculator", "Convert units as you type", "Return to copy") { t in
        typing("calculator", "(1 GB per second) in Mb", t * 1.55)
    },
    Scene(2.3, "Calculator", "Plot a function", "sin(x)") { t in typing("inline-graph", "sin(x)", t) },
    Scene(2.2, "Calculator", "Compare curves in the same plot", "sin(x); cos(x)") { card("compare-dark", $0) },
    Scene(2, "Calculator", "Explore a curve with sliders", "a*x² + b") { card("parameter-dark", $0) },
    Scene(2.9, "Window switcher", "Find a window by its title", "⌥ Tab") { t in
        if t < 1.15 { card("style-window-search", t) } else { card("style-window-filter", t - 1.15) }
    },
    Scene(2, "Actions", "Keep a favorite at the top", "⌘ K") { t in
        card("actions-menu", t) { size in click(118, size.height - 268, t - 1.46) }
    },
    Scene(2.3, "Files", "Search filenames and contents", "Tab") { card("file-mode", $0) },
    Scene(1.8, "File Explorer", "Open the folder in columns", "⌥ Return") { card("explorer-columns", $0) },
    Scene(2.1, "File Explorer", "Move through files with a live preview", "H  J  K  L") {
        card("explorer-file", $0)
    },
    Scene(1.9, "File Explorer", "Switch to an outline", "V") { card("explorer-outline", $0) },
    Scene(3.7, "Text", "Paste Markdown or Org and press Return", "⌘ V   ↵") { t in
        if t < 1.12 { card("paste", t) } else { card("reader", t - 1.12) }
    },
    Scene(3.6, "Snippets", "Reuse a prompt in any app", "Copy or insert") { t in
        if t < 1.65 {
            card("snippets", t) { size in click(83, size.height - 92, t - 1.12) }
        } else {
            card("writing", t - 1.65)
        }
    },
    Scene(4.2, "Dictation", "Hold to speak and release to insert", "⌥ Space") { t in
        if t < 1.4 {
            card("recording", t, zoom: 1.46) { _ in
                capsule(CGRect(x: 32, y: 9, width: 128, height: 22), 3, .white)
                // A moving window over the illustrated sample, no microphone input.
                for i in 0..<31 {
                    let u = CGFloat(i) + t * 18
                    let h = 3 + 12 * pow(abs(sin(u * 0.21)), 4) * (0.28 + 0.72 * abs(cos(u * 1.3)))
                    capsule(CGRect(x: 35 + CGFloat(i) * 4, y: 20 - h / 2, width: 2.4, height: h), 1.2, ink)
                }
                click(46, 20, t - 1)
            }
        } else if t < 2.6 {
            card("live-0", t - 1.4, zoom: 1.24)
        } else {
            card("live-1", 1, zoom: 1.24)
        }
    },
    Scene(2.3, "Dictation", "Recover a recent dictation", "History") { card("history", $0) },
    Scene(3.5, "Timers", "Set a timer in plain language", "Return") { t in
        if t < 1.85 {
            card("new-timer", t)
        } else {
            card("duration", 1) { size in click(552, size.height - 118, t - 3) }
        }
    },
    Scene(1.9, "Timers", "Track several countdowns", "Pause or resume") { card("started", $0) },
    Scene(2, "Settings", "Choose how the launcher moves", "⌘ ,") { card("animation-stage", $0) },
    Scene(2.4, "Layout", "Drag the corner to change its shape", "Layout") { t in
        let q = ease((t - 0.28) / 1.4)
        card("grip-" + String(9 + Int(23 * q)), t) { _ in
            capsule(
                CGRect(x: 584 - 18 * q, y: 7 + 18 * q, width: 8, height: 8), 4,
                ink.withAlphaComponent(0.6 * (1 - ease(t - 1.4))))
        }
    },
    Scene(4.1, "Widgets", "Keep a clock and your music within reach", "Add widget") { t in
        let q = ease((t - 0.4) / 0.8)
        card("compact", t, y: 274 + 113 * q)
        if t > 0.84 {
            card("clock", t - 0.84, x: 282, y: 190)
            if t < 2 {
                card("music-light", t - 0.84, x: 588, y: 190) { _ in click(172, 25, t - 1.48) }
            } else {
                card("player-light", t - 2, x: 598, y: 190)
            }
        }
    },
]
let total = scenes.reduce(0) { $0 + Int(($1.duration * CGFloat(fps)).rounded()) }
// Export selected frames while the uncompressed capture is still in memory.
let teaser = [0, 3, 4, 8, 10, 14, 20]
let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
var previewFrame = 0
for (index, scene) in scenes.enumerated() {
    let frames = Int((scene.duration * CGFloat(fps)).rounded())
    for i in 0..<frames {
        autoreleasepool {
            let t = CGFloat(i) / CGFloat(fps)
            emit(
                render {
                    let rect = CGRect(x: 0, y: 0, width: 960, height: 540)
                    paper.draw(in: rect, angle: -78)
                    logo.draw(in: CGRect(x: 37, y: 482, width: 33, height: 33))
                    label("Switcharoo", 77, 497, 19, .semibold)
                    label(scene.section, 920, 497, 16, .medium, right: true, color: .darkGray)
                    let cg = NSGraphicsContext.current!.cgContext
                    cg.saveGState()
                    let fade = min(index == 0 ? 1 : ease((t + 0.04) / 0.16), ease((scene.duration - t) / 0.16))
                    cg.setAlpha(fade)
                    cg.beginTransparencyLayer(auxiliaryInfo: nil)
                    scene.draw(t)
                    label(scene.caption, 40, 42, 21, .medium)
                    let w = (scene.keys as NSString).size(withAttributes: [
                        .font: NSFont.systemFont(ofSize: 16, weight: .medium)
                    ]).width
                    capsule(
                        CGRect(x: 894 - w, y: 25, width: w + 26, height: 34), 10,
                        NSColor.white.withAlphaComponent(0.83))
                    label(scene.keys, 907, 42, 16, .medium, right: true)
                    cg.endTransparencyLayer()
                    cg.restoreGState()
                    capsule(
                        CGRect(x: 0, y: 0, width: 960 * CGFloat(frameNumber + 1) / CGFloat(total), height: 2), 0,
                        ink)
                    let animated = [0, 3, 14, 20].contains(index)
                    if teaser.contains(index), i % 5 == 0, i >= 5, i < frames - 4, animated || i == 10 || i == 15 {
                        let small = CGContext(
                            data: nil, width: 768, height: 432, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                        small.interpolationQuality = .high
                        small.draw(cg.makeImage()!, in: CGRect(x: 0, y: 0, width: 768, height: 432))
                        let delay = animated ? 110 : i == 10 ? 120 : 1140
                        let file = directory.appendingPathComponent("\(previewFrame)-\(delay).png")
                        let bitmap = NSBitmapImageRep(cgImage: small.makeImage()!)
                        try! bitmap.representation(using: .png, properties: [:])!.write(to: file)
                        previewFrame += 1
                    }
                })
        }
    }
}

writer.endSession(atSourceTime: CMTime(value: frameNumber, timescale: fps))
input.markAsFinished()
await writer.finishWriting()
guard writer.status == .completed else { fatalError(String(describing: writer.error)) }
print("Wrote \(frameNumber) frames at \(fps) fps to \(output.lastPathComponent)")

// AVFoundation can emit empty markers at edit boundaries. Only video samples
// carry a presentation timestamp that advances the frame count.
let assetToCheck = AVURLAsset(url: output)
let verification = try AVAssetReader(asset: assetToCheck)
let track = try await assetToCheck.loadTracks(withMediaType: .video)[0]
let samples = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
verification.add(samples)
precondition(verification.startReading())
var count: Int64 = 0
var lastKey: Int64 = -24
while let sample = samples.copyNextSampleBuffer() {
    guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
    let pts = CMSampleBufferGetPresentationTimeStamp(sample)
    precondition(CMTimeCompare(pts, CMTime(value: count, timescale: fps)) == 0)
    let metadata = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[String: Any]]
    if metadata?.first?[kCMSampleAttachmentKey_NotSync as String] as? Bool != true { lastKey = count }
    precondition(count - lastKey < 24)
    count += 1
}
precondition(verification.status == .completed && count == frameNumber)
print("Verified frame timing and keyframe spacing")
