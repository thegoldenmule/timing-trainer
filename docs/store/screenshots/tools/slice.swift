// slice <strip.png> <w> <h> <outdir>    five panels -> 01..05.png, sRGB, no alpha
// slice --sheet <out.png> <ten pngs>    contact sheet: 5 per row, plus a search-thumbnail row
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
func load(_ p: String) -> CGImage {
    guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil),
          let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { fatalError("can't read \(p)") }
    return i
}
func canvas(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
}
func save(_ c: CGContext, _ p: String) {
    let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: p) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, nil)
    guard CGImageDestinationFinalize(d) else { fatalError("can't write \(p)") }
}
let a = Array(CommandLine.arguments.dropFirst())
if a[0] == "--sheet" {
    let images = a.dropFirst(2).map(load), w = 440, gap = 24, h = 956, tw = 130, th = 283
    let c = canvas(gap + 5 * (w + gap), gap + 2 * (h + gap) + th + gap)
    c.setFillColor(CGColor(srgbRed: 0.2, green: 0.22, blue: 0.26, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
    c.interpolationQuality = .high
    for (i, im) in images.enumerated() {
        c.draw(im, in: CGRect(x: gap + (i % 5) * (w + gap), y: c.height - (i / 5 + 1) * (h + gap), width: w, height: h))
        if i < 5 { c.draw(im, in: CGRect(x: gap + i * (tw + 12), y: gap, width: tw, height: th)) }
    }
    save(c, a[1])
} else {
    let im = load(a[0]), w = Int(a[1])!, h = Int(a[2])!
    guard im.width == w * 5, im.height == h else { fatalError("strip is \(im.width)x\(im.height), wanted \(w * 5)x\(h)") }
    for i in 0..<5 {
        let c = canvas(w, h)
        c.draw(im.cropping(to: CGRect(x: i * w, y: 0, width: w, height: h))!, in: CGRect(x: 0, y: 0, width: w, height: h))
        save(c, "\(a[3])/0\(i + 1).png")
    }
}
