// Renders the MonoHabit app icon (1024×1024 PNG). Run: swift Tools/make_icon.swift <out.png>
import AppKit
import ImageIO

let size = 1024.0
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

// Paper background
ctx.setFillColor(rgb(0xF5F5F0)); ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

// Four habit bars (blue, yellow, red, green), stacked, brutalist shadow
let colors: [UInt32] = [0x0033FF, 0xFFCC00, 0xFF2A00, 0x00592D]
let left = 190.0, width = 620.0, barH = 120.0, gap = 44.0, shadow = 22.0, stroke = 22.0
let totalH = 4 * barH + 3 * gap
var top = (size + totalH) / 2 // CG origin bottom-left
for (i, c) in colors.enumerated() {
    let w = width - Double(i % 2) * 90 // ragged edge like a list
    let r = CGRect(x: left, y: top - barH, width: w, height: barH)
    ctx.setFillColor(rgb(0x000000)); ctx.fill(r.offsetBy(dx: shadow, dy: -shadow))
    ctx.setFillColor(rgb(c)); ctx.fill(r)
    ctx.setStrokeColor(rgb(0x000000)); ctx.setLineWidth(stroke); ctx.stroke(r.insetBy(dx: stroke / 2, dy: stroke / 2))
    // checkbox at the right of each bar
    let box = CGRect(x: r.maxX - barH + 14, y: r.minY + 30, width: barH - 60, height: barH - 60)
    ctx.setFillColor(rgb(i == 2 ? 0xFFFFFF : 0x000000)); ctx.fill(box)
    ctx.setStrokeColor(rgb(0x000000)); ctx.setLineWidth(10); ctx.stroke(box.insetBy(dx: 5, dy: 5))
    if i != 2 { // one habit still open
        ctx.setStrokeColor(rgb(i == 1 ? 0xFFCC00 : 0xFFFFFF)); ctx.setLineWidth(12); ctx.setLineCap(.square)
        ctx.move(to: CGPoint(x: box.minX + 14, y: box.midY))
        ctx.addLine(to: CGPoint(x: box.minX + 26, y: box.minY + 14))
        ctx.addLine(to: CGPoint(x: box.maxX - 12, y: box.maxY - 12))
        ctx.strokePath()
    }
    top -= barH + gap
}
NSGraphicsContext.restoreGraphicsState()
// App Store icons must be opaque: flatten into an RGB context without alpha.
let flat = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
flat.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: size, height: size))
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, flat.makeImage()!, nil)
CGImageDestinationFinalize(dest)
print("wrote \(out)")
