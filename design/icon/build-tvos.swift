// Draws the Apple TV app icon (three parallax layers) and Top Shelf images from the shapes of AppIcon-iOS-Dark-1024.svg.
// Run on a Mac from the repo root: swift design/icon/build-tvos.swift
import AppKit

let root = "tvos/TipsarrTV/Assets.xcassets/App Icon & Top Shelf Image.brandassets"
let fm = FileManager.default
try? fm.removeItem(atPath: root)

let gradient = "<defs><linearGradient id='g' x1='0' y1='0' x2='0' y2='1'><stop stop-color='#34343B'/><stop offset='1' stop-color='#08080A'/></linearGradient></defs>"
let rear = "<g transform='rotate(-16 512 540)'><rect x='340' y='250' width='330' height='500' rx='40' fill='#3A3A42'/></g><g transform='rotate(-6 512 540)'><rect x='350' y='240' width='330' height='500' rx='40' fill='#5A5A66'/></g>"
let front = "<g transform='rotate(7 512 540)'><rect x='350' y='236' width='340' height='520' rx='42' fill='#FAFAFA'/><path transform='translate(-24.8 3)' d='M468 404 V588 L630 496 Z' fill='#0A0A0A' stroke='#0A0A0A' stroke-width='30' stroke-linejoin='round'/></g>"

/// `cards` drawn in a 1024 square, centred on a w x h canvas and scaled to its height.
func svg(_ w: Int, _ h: Int, background: Bool, cards: String) -> String {
    let k = Double(h) / 1024 * 1.2
    return "<svg xmlns='http://www.w3.org/2000/svg' width='\(w)' height='\(h)' viewBox='0 0 \(w) \(h)'>\(gradient)"
        + (background ? "<rect width='\(w)' height='\(h)' fill='url(#g)'/>" : "")
        + "<g transform='translate(\(Double(w) / 2) \(Double(h) / 2)) scale(\(k)) translate(-512 -500)'>\(cards)</g></svg>"
}

func write(_ json: Any, _ dir: String) {
    try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try! JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: URL(filePath: dir + "/Contents.json"))
}
let info = ["author": "xcode", "version": 1] as [String: Any]

func imageset(_ dir: String, _ w: Int, _ h: Int, scales: [Int], background: Bool, cards: String) {
    var images: [[String: Any]] = []
    try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    for s in scales {
        let image = NSImage(data: Data(svg(w * s, h * s, background: background, cards: cards).utf8))!
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w * s, pixelsHigh: h * s, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: w * s, height: h * s))
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: "\(dir)/image@\(s)x.png"))
        images.append(["idiom": "tv", "filename": "image@\(s)x.png", "scale": "\(s)x"])
    }
    write(["images": images, "info": info], dir)
}

func stack(_ name: String, _ w: Int, _ h: Int, scales: [Int]) {
    let dir = "\(root)/\(name).imagestack"
    for (layer, background, cards) in [("Front", false, front), ("Middle", false, rear), ("Back", true, "")] {
        write(["info": info], "\(dir)/\(layer).imagestacklayer")
        imageset("\(dir)/\(layer).imagestacklayer/Content.imageset", w, h, scales: scales, background: background, cards: cards)
    }
    write(["info": info, "layers": ["Front", "Middle", "Back"].map { ["filename": "\($0).imagestacklayer"] }], dir)
}

stack("App Icon", 400, 240, scales: [1, 2])
stack("App Icon - App Store", 1280, 768, scales: [1])
imageset("\(root)/Top Shelf Image.imageset", 1920, 720, scales: [1, 2], background: true, cards: rear + front)
imageset("\(root)/Top Shelf Image Wide.imageset", 2320, 720, scales: [1, 2], background: true, cards: rear + front)
write(["info": info, "assets": [
    ["filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"],
    ["filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"],
    ["filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"],
    ["filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"],
]], root)
