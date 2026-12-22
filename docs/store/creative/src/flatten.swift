// flatten.swift <in.png> <out.png> <w> <h>: checks the size and writes 8-bit sRGB with no alpha channel
import CoreGraphics
import Foundation
import ImageIO
let a = CommandLine.arguments, w = Int(a[3])!, h = Int(a[4])!
guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width == w, img.height == h
else { fputs("\(a[1]): missing or not \(w)x\(h)\n", stderr); exit(1) }
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(out, ctx.makeImage()!, nil)
exit(CGImageDestinationFinalize(out) ? 0 : 1)
