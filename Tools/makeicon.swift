import AppKit
import CoreGraphics

// Turns AppLogo.png (a dark mark on a white sheet) into AppIcon.icns and, when a
// third argument names a folder, into template images for the menu bar.

let args = CommandLine.arguments
guard args.count >= 3 else {
    fputs("usage: makeicon <in.png> <out.icns> [menu-dir]\n", stderr)
    exit(1)
}
let inURL = URL(fileURLWithPath: args[1])
let outURL = URL(fileURLWithPath: args[2])
let menuDir = args.count >= 4 ? URL(fileURLWithPath: args[3]) : nil

guard let src = NSImage(contentsOf: inURL)?
        .cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("could not read \(inURL.path)\n", stderr); exit(1)
}

let w = src.width, h = src.height
let cs = CGColorSpaceCreateDeviceRGB()
var px = [UInt8](repeating: 0, count: w * h * 4)
guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8,
                          bytesPerRow: w * 4, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))

func luminance(x: Int, y: Int) -> Double {
    let i = (y * w + x) * 4
    return (Double(px[i]) + Double(px[i + 1]) + Double(px[i + 2])) / 3
}

let corners = [(2, 2), (w - 3, 2), (2, h - 3), (w - 3, h - 3)]
let bgLum = corners.map { luminance(x: $0.0, y: $0.1) }.reduce(0, +) / 4

// The sheet under the mark is the same colour as the field around it — there is
// nothing to separate and no reason to: it is the icon's background. What is looked
// for is the mark itself, everything noticeably darker than the background.
let inkCut = bgLum - 55

var minX = w, minY = h, maxX = 0, maxY = 0
for y in 0..<h {
    for x in 0..<w where luminance(x: x, y: y) < inkCut {
        minX = min(minX, x); maxX = max(maxX, x)
        minY = min(minY, y); maxY = max(maxY, y)
    }
}
guard minX < maxX else { fputs("no mark found\n", stderr); exit(1) }
let inkW = maxX - minX + 1, inkH = maxY - minY + 1
print(String(format: "background: %.0f, mark: \(inkW)×\(inkH) in \(w)×\(h)", bgLum))

// MARK: - App icon

// The share of the tile the mark takes. macOS 26 puts the icon on a plate of its own
// and clips it itself, so the drawing fills the whole canvas and the margins follow
// Apple's grid.
let inkShare = 0.64
let side = min(Double(max(inkW, inkH)) / inkShare, Double(min(w, h)))
let centerX = Double(minX + maxX) / 2, centerY = Double(minY + maxY) / 2
var crop = CGRect(x: centerX - side / 2, y: centerY - side / 2, width: side, height: side)
// The mark does not sit at the centre of the sheet — the window is moved inside the
// image rather than clipped, or the margins collapse on one side.
crop.origin.x = min(max(crop.origin.x, 0), Double(w) - side)
crop.origin.y = min(max(crop.origin.y, 0), Double(h) - side)

guard let flat = ctx.makeImage(), let cropped = flat.cropping(to: crop) else { exit(1) }

func renderIcon(size: Int) -> CGImage? {
    guard let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.interpolationQuality = .high
    // An opaque backing: with a transparent background macOS 26 shrinks the icon on
    // its glass plate and the result is a square inside a square.
    c.setFillColor(CGColor(gray: bgLum / 255, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: size, height: size))
    c.draw(cropped, in: CGRect(x: 0, y: 0, width: size, height: size))
    return c.makeImage()
}

func writePNG(_ image: CGImage, to url: URL, points: Int) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = NSSize(width: points, height: points)
    guard let data = rep.representation(using: .png, properties: [:]) else { return }
    try data.write(to: url)
}

let iconset = outURL.deletingLastPathComponent().appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

let variants: [(Int, String)] = [
    (16, "icon_16x16.png"),     (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),     (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),  (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),  (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),  (1024, "icon_512x512@2x.png"),
]
for (size, name) in variants {
    guard let img = renderIcon(size: size) else { continue }
    try writePNG(img, to: iconset.appendingPathComponent(name), points: size)
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", outURL.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    fputs("iconutil failed\n", stderr)
    exit(1)
}
try? FileManager.default.removeItem(at: iconset)
print("done: \(outURL.path)")

// MARK: - Menu bar icon

guard let menuDir else { exit(0) }

// Of a template image macOS keeps only the alpha and colours it itself, for the dark
// and the light menu bar. So the transparency comes from how much darker than the
// background a pixel is: the grey parts of the mark stay halftone.
guard let inkCtx = CGContext(data: nil, width: inkW, height: inkH, bitsPerComponent: 8,
                             bytesPerRow: 0, space: cs,
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
guard let inkData = inkCtx.data else { exit(1) }
let inkPixels = inkData.bindMemory(to: UInt8.self, capacity: inkCtx.bytesPerRow * inkH)
for y in 0..<inkH {
    for x in 0..<inkW {
        let darkness = max(0, min(1, (bgLum - luminance(x: minX + x, y: minY + y)) / bgLum))
        // Gamma: scaled down to 18 pt the lines of the mark sit in the halftones,
        // and without a lift the icon looks washed out next to the system ones.
        let alpha = pow(darkness, 0.75)
        let i = y * inkCtx.bytesPerRow + x * 4
        // Premultiplied: the colour is black, so every channel is zero and only alpha matters.
        inkPixels[i] = 0; inkPixels[i + 1] = 0; inkPixels[i + 2] = 0
        inkPixels[i + 3] = UInt8(alpha * 255)
    }
}
guard let ink = inkCtx.makeImage() else { exit(1) }

// 18 pt is the usual height of a menu bar icon; the margin above and below leaves the
// system some room, or the mark runs into the edges of the bar.
let menuPoints = 18.0
let inset = 0.5
for scale in [1, 2] {
    let size = Int(menuPoints) * scale
    guard let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
    c.interpolationQuality = .high
    let box = (menuPoints - inset * 2) * Double(scale)
    let k = box / Double(max(inkW, inkH))
    let dw = Double(inkW) * k, dh = Double(inkH) * k
    c.draw(ink, in: CGRect(x: (Double(size) - dw) / 2, y: (Double(size) - dh) / 2, width: dw, height: dh))
    guard let img = c.makeImage() else { continue }
    let name = scale == 1 ? "MenuIcon.png" : "MenuIcon@2x.png"
    try writePNG(img, to: menuDir.appendingPathComponent(name), points: Int(menuPoints))
}
print("done: \(menuDir.appendingPathComponent("MenuIcon.png").path)")
