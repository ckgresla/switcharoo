import AppKit
import AVFoundation

// Compose offscreen native captures at their original scale. The cursor and
// transitions are scripted so a repeatable demo needs no screen access.
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
let fps: Int32 = 30
let width = 1800, height = 1500
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
    AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 5_000_000, AVVideoMaxKeyFrameIntervalKey: 12,
        AVVideoAllowFrameReorderingKey: false
    ]
])
let buffers = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
    kCVPixelBufferCGImageCompatibilityKey as String: true,
    kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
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
    let context = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height,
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
        guard buffers.append(pixel, withPresentationTime: time) else { fatalError(String(describing: writer.error)) }
        frameNumber += 1
    }
}

var cache: [String: NSImage] = [:]
func asset(_ name: String) -> NSImage {
    if let image = cache[name] { return image }
    let path = "/tmp/switcharoo-readme-" + name + ".png"
    guard let image = NSImage(contentsOfFile: path) else { fatalError("Missing " + path) }
    let w: CGFloat = ["clock", "date"].contains(name) ? 204 : name == "picker" ? 316 : ["reader","org"].contains(name) ? 700 : name == "recording" ? 334 : name.hasPrefix("live-") ? 492 : 600
    image.size = CGSize(width: w, height: round(w * image.size.height / image.size.width))
    cache[name] = image
    return image
}

typealias Point = CGPoint
let center = Point(x: 450, y: 408)
func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
func mix(_ a: Point, _ b: Point, _ t: Double) -> Point {
    Point(x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t))
}
func box(_ name: String, _ p: Point) -> CGRect {
    let size = asset(name).size
    return CGRect(x: p.x - size.width/2, y: p.y - size.height/2, width: size.width, height: size.height)
}
func shade(_ white: Double, _ alpha: Double = 1) -> NSColor { NSColor(white: white, alpha: alpha) }
func panel(_ name: String, _ p: Point, _ alpha: CGFloat = 1) {
    guard alpha > 0 else { return }
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 18
    shadow.shadowOffset = NSSize(width: 0, height: -6)
    shadow.shadowColor = shade(0, 0.115)
    shadow.set()
    asset(name).draw(in: box(name, p), from: .zero, operation: .sourceOver, fraction: alpha)
    NSGraphicsContext.restoreGraphicsState()
}
func pointer(_ p: Point, _ pressed: Bool) {
    NSGraphicsContext.saveGraphicsState()
    if pressed {
        shade(0.46, 0.19).setFill()
        NSBezierPath(ovalIn: NSRect(x: p.x-16, y: p.y-16, width: 32, height: 32)).fill()
    }
    let path = NSBezierPath()
    path.move(to: p)
    for (x, y) in [(0,20), (5,15), (9,23), (13,21), (9,14), (16,14)] {
        path.line(to: Point(x: p.x + Double(x), y: p.y - Double(y)))
    }
    path.close()
    path.lineJoinStyle = .round
    path.lineWidth = 2.7
    NSColor.white.setStroke()
    path.stroke()
    shade(0.09).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
}
var name = "compact", label = "Switcharoo"
var pos = center, dark = 0.0
var cursor: Point?, clock: Point?
var picker = 0.0, caret = false, down = false
let popover = Point(x: 465, y: 345)
func scene(old: String? = nil, origin: Point = center, progress: Double = 1) {
    shade(lerp(0.934, 0.085, dark)).setFill()
    CGRect(x: 0, y: 0, width: 900, height: 750).fill()
    if name.hasPrefix("layout") || name.hasPrefix("grip-") {
        let grid = NSBezierPath()
        grid.lineWidth = 1
        grid.setLineDash([5, 6], count: 2, phase: 0)
        for f in [1.0 / 3.0, 0.5, 2.0 / 3.0] {
            grid.move(to: Point(x: 900*f, y: 74))
            grid.line(to: Point(x: 900*f, y: 750))
            grid.move(to: Point(x: 0, y: 74+676*f))
            grid.line(to: Point(x: 900, y: 74+676*f))
        }
        shade(0, 0.13).setStroke()
        grid.stroke()
    }
    if let clock { panel("clock", clock) }
    if let old, progress < 1 {
        let a = box(old, origin), b = box(name, pos)
        let region = CGRect(x: lerp(a.minX,b.minX,progress), y: lerp(a.minY,b.minY,progress),
            width: lerp(a.width,b.width,progress), height: lerp(a.height,b.height,progress))
        let clip = NSBezierPath(roundedRect: region, xRadius: 25, yRadius: 25)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        shadow.shadowColor = shade(0, 0.115)
        shadow.set()
        shade(lerp(1, 0.137, dark)).setFill()
        clip.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        for (key, rect, alpha) in [(old,a,1-progress), (name,b,progress)] {
            let target = CGRect(x: region.midX - rect.width/2, y: region.maxY - rect.height,
                                width: rect.width, height: rect.height)
            asset(key).draw(in: target, from: .zero, operation: .sourceOver, fraction: alpha)
        }
        NSGraphicsContext.restoreGraphicsState()
    } else {
        panel(name, pos)
    }
    if caret {
        shade(0.1).setFill()
        CGRect(x: pos.x-238, y: pos.y-12, width: 1.5, height: 24).fill()
    }
    if picker > 0 { panel("picker", popover, picker) }
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 16, weight: .medium), .foregroundColor: shade(lerp(0.36,0.73,dark))
    ]
    let size = label.size(withAttributes: attrs)
    label.draw(at: Point(x: round(450-size.width/2), y: 34), withAttributes: attrs)
    if let cursor { pointer(cursor, down) }
}

func hold(_ seconds: Double) {
    autoreleasepool { emit(render { scene() }, count: Int((Double(fps)*seconds).rounded())) }
}
func animate(_ frames: Int, _ draw: (Double) -> Void) {
    for i in 1...frames {
        let f = Double(i)/Double(frames)
        autoreleasepool { emit(render { draw(f*f*(3-2*f)) }) }
    }
}
func show(_ key: String, _ caption: String, _ duration: Double, at point: Point = center,
          night: Bool = false, frames: Int = 7) {
    print(key, Double(frameNumber) / Double(fps))
    let old = name, origin = pos, before = dark
    name = key
    pos = point
    label = caption
    caret = false
    cursor = nil
    down = false
    animate(frames) { t in
        dark = lerp(before, night ? 1 : 0, t)
        scene(old: old, origin: origin, progress: t)
    }
    hold(duration)
}
func move(_ target: Point, frames: Int = 13) {
    let from = cursor ?? Point(x: target.x+42, y: target.y-49)
    animate(frames) { t in cursor = mix(from,target,t); scene() }
}
func click(_ x: Double, _ y: Double) {
    let bounds = box(name,pos)
    move(Point(x: bounds.minX+x, y: bounds.maxY-y))
    down = true
    hold(0.13)
    down = false
}

for _ in 0..<2 {
    caret = true
    hold(0.43)
    caret = false
    hold(0.33)
}
show("full", "Full   ·   Browse apps and tools", 1.4)
show("launcher", "Search for an app", 1.1)
show("now", "Time at a glance", 1.7, frames: 4)
show("web", "Open a link   ·   ↩", 1.35, frames: 4)
show("calculator", "Convert a transfer rate", 1.6)
show("compact", "Settings   ·   ⌘ ,", 0.55)
show("settings", "Settings   ·   ⌘ ,", 0.84)
let header = box(name, pos)
move(.init(x: header.maxX - 41, y: header.maxY - 34))
show("settings-filter-open", "Filter settings   ·   ⌘ F", 0.8, frames: 6)
show("settings", "Settings", 0.3, frames: 5)
click(111, 128)
show("animations", "Preview an animation on hover", 1.45)
show("windows", "Settings   ·   Window Management", 1.65)
click(111, 87)
show("editor", "Edit a placement and shortcut", 1.35)
show("settings", "Settings   ·   General", 0.6)
label = "Drag to shape the panel"
move(Point(x: 590, y: 552))
down = true
animate(39) { t in
    let r = Int(lerp(25,9,t).rounded())
    name = "radius-" + String(r)
    cursor = Point(x: 507 + Double(r) * 119/36, y: 553)
    scene()
}
down = false
hold(0.6)
click(100, 306)
show("layout-flat", "Layout   ·   Drag the bar to place it", 0.64)
let placed = Point(x: 365, y: 540)
move(Point(x: 184, y: 408))
down = true
animate(30) { t in
    pos = mix(center, placed, t)
    cursor = Point(x: pos.x-266, y: pos.y)
    scene()
}
down = false
hold(0.28)
label = "Pull the corner inward"
let grip = Point(x: placed.x+281, y: placed.y-18)
move(grip, frames: 20)
down = true
animate(40) { t in
    let r = Int(lerp(9,32,t).rounded())
    name = "grip-" + String(r)
    cursor = Point(x: grip.x-23*t, y: grip.y+23*t)
    scene()
}
down = false
name = "layout-round"
hold(0.55)
label = "Add a world clock   ·   ⌘ N"
click(412, 36)
animate(5) { t in picker = t; scene() }
hold(1.38)
move(Point(x: popover.x+85, y: popover.y-104))
down = true
hold(0.16)
down = false
let initialClock = Point(x: placed.x, y: placed.y-98)
animate(5) { t in picker = 1-t; scene() }
clock = initialClock
label = "Drag a widget independently"
move(Point(x: initialClock.x+44, y: initialClock.y))
down = true
animate(31) { t in
    let p = mix(initialClock, Point(x: 741, y: 293), t)
    clock = p
    cursor = Point(x: p.x+44, y: p.y)
    scene()
}
down = false
hold(0.42)
click(520, 36)
show("bar-round", "Done   ·   ↩", 1.6, at: placed, frames: 5)
clock = nil
show("paste", "Paste Markdown   ·   ⌘ V", 1.35)
show("reader", "Open text   ·   ↩", 2.2)
show("org", "Read Org notes   ·   Copy raw text", 2.35)
show("snippets", "Snippets", 1.2)
click(115, 96)
show("writing", "Open a saved prompt", 1.4)
show("edited", "Edit the prompt", 1.1, frames: 3)
click(535, 34)
show("saved", "Save changes   ·   ⌘ S", 1, frames: 3)
show("recording", "Dictate from any app   ·   Hold ⌥ Space", 1.65)
click(147, 36)
show("live-0", "Click the waveform for live text", 1.05)
show("live-1", "Click the text to return to the waveform", 1.32, frames: 3)
show("voice", "Voice Transcription", 1.45)
show("transcript", "Review before inserting", 1.25)
click(558, 34)
show("history", "History   ·   ⇧ ⌘ H", 1.85)
click(123, 212)
show("edit-voice", "Edit a saved dictation   ·   ⌘ S", 1.8)
show("active-timer", "Active timers   ·   Settings  ›  Advanced", 1.65)
show("now-dark", "Time at a glance   ·   Dark appearance", 1.45, night: true)
show("timers", "Timers", 0.9, night: true)
name = "tick"
click(56, 115)
show("paused", "Pause one timer", 1.12, night: true, frames: 3)
click(559, 34)
show("new-timer", "Name a timer and type a duration", 1.85, night: true)
show("duration", "Or choose a local time   ·   At 7:30 pm", 1.7, night: true, frames: 3)
click(552, 114)
show("started", "Start timer   ·   ↩", 1.85, night: true)
show("settings-dark", "Settings   ·   ⌘ ,", 1.35, night: true)
show("rounded-dark", "Back to the launcher   ·   esc", 1.38, night: true)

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
var lastKey: Int64 = -12
while let sample = samples.copyNextSampleBuffer() {
    guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
    let pts = CMSampleBufferGetPresentationTimeStamp(sample)
    precondition(CMTimeCompare(pts, CMTime(value: count, timescale: fps)) == 0)
    let metadata = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[String: Any]]
    if metadata?.first?[kCMSampleAttachmentKey_NotSync as String] as? Bool != true { lastKey = count }
    precondition(count - lastKey < 12)
    count += 1
}
precondition(verification.status == .completed && count == frameNumber)
print("Verified frame timing and keyframe spacing")
