// px <png>...: "island" or "clear" by the pixel in the middle of where the Dynamic Island goes
import CoreGraphics
import Foundation
import ImageIO
for p in CommandLine.arguments.dropFirst() {
    let i = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil)!, 0, nil)!
    var b = [UInt8](repeating: 0, count: 4)
    let c = CGContext(data: &b, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.draw(i, in: CGRect(x: -i.width / 2, y: -(i.height - 96), width: i.width, height: i.height))
    print(b[2] < 8 ? "island" : "clear")
}
