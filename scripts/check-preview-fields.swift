import AppKit

// Measure the actual glyphs in native renders. A text field can have a correct
// layout frame while its cell still clips the descenders of the sample text.
func inkHeight(_ name: String, _ bounds: CGRect, dark: Bool = false) -> CGFloat {
    let file = "/tmp/switcharoo-readme-\(name).png"
    guard let image = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: file))) else { fatalError("Missing \(file)") }
    let scale = CGFloat(image.pixelsWide) / 600
    var rows = [Int]()
    for y in Int(bounds.minY * scale)..<Int(bounds.maxY * scale) {
        for x in Int(bounds.minX * scale)..<Int(bounds.maxX * scale) {
            guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            if dark ? color.redComponent > 0.58 : color.redComponent < 0.55 {
                rows.append(y)
                break
            }
        }
    }
    guard let first = rows.first, let last = rows.last else { fatalError("Empty text in \(file)") }
    return CGFloat(last - first + 1) / scale
}

let title = CGRect(x: 90, y: 74, width: 153, height: 40)
let time = CGRect(x: 90, y: 124, width: 350, height: 40)
let snippet = CGRect(x: 26, y: 76, width: 224, height: 44)
let light = inkHeight("new-timer-light", title)
let dark = inkHeight("new-timer", title, dark: true)
let lightTime = inkHeight("new-timer-light", time)
let darkTime = inkHeight("new-timer", time, dark: true)
let heading = inkHeight("writing", snippet)
print("Native text heights (pt):", light, dark, lightTime, darkTime, heading)
if min(light, dark) < 18 || abs(light - dark) > 2 || min(lightTime, darkTime) < 16
    || abs(lightTime - darkTime) > 2 || heading < 21 {
    print("Check for clipped timer fields or snippet title")
    exit(1)
}
