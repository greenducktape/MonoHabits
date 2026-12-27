// Renders the Otro app icon (1024×1024, opaque PNG). Run: swift Tools/make_icon.swift <out.png>
// Stadion / Césped: a stadium track on paper, 12 month segments in lawn greens
// (alternating like mowing stripes), a white lane line and the red start line at the bottom.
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

// Paper
ctx.setFillColor(rgb(0xF4F3EF)); ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

// Track geometry (CG origin bottom-left). Inner radius r, half-straight l, band width w.
let cx = size / 2, cy = size / 2, r = 170.0, l = 96.0, w = 104.0
// Point on the stadium at parameter t∈[0,1), starting at the bottom centre, counter-clockwise on screen.
func point(_ t: Double, _ off: Double) -> CGPoint {
    let rr = r + off, P = 2 * .pi * rr + 4 * l, q = .pi * rr / 2
    var s = t * P
    // In CG coords y is up: screen-bottom = low y. Counter-clockwise on screen = bottom → right → top → left.
    func arc(_ ccy: Double, _ a: Double) -> CGPoint { CGPoint(x: cx + rr * cos(a), y: ccy + rr * sin(a)) }
    let bottom = cy - l, top = cy + l
    if s < q { return arc(bottom, -.pi / 2 + s / rr) }; s -= q
    if s < 2 * l { return CGPoint(x: cx + rr, y: bottom + s) }; s -= 2 * l
    if s < .pi * rr { return arc(top, s / rr) }; s -= .pi * rr
    if s < 2 * l { return CGPoint(x: cx - rr, y: top - s) }; s -= 2 * l
    return arc(bottom, .pi + s / rr)
}
let greens: [UInt32] = [0x2F5D34, 0x4F7D45]
let months = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365]
for m in 0..<12 {
    let path = CGMutablePath()
    let t0 = Double(months[m]) / 365, t1 = Double(months[m + 1]) / 365
    let n = 40
    for k in 0...n { let p = point(t0 + (t1 - t0) * Double(k) / Double(n), 0); k == 0 ? path.move(to: p) : path.addLine(to: p) }
    for k in stride(from: n, through: 0, by: -1) { path.addLine(to: point(t0 + (t1 - t0) * Double(k) / Double(n), w)) }
    path.closeSubpath()
    ctx.addPath(path); ctx.setFillColor(rgb(greens[m % 2])); ctx.fillPath()
}
// Month cuts (paper) and a white lane line in the middle of the band.
ctx.setStrokeColor(rgb(0xF4F3EF)); ctx.setLineWidth(9)
for m in 1..<12 {
    let t = Double(months[m]) / 365
    ctx.move(to: point(t, -2)); ctx.addLine(to: point(t, w + 2)); ctx.strokePath()
}
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.75)); ctx.setLineWidth(5)
let lane = CGMutablePath()
for k in 0...720 { let p = point(Double(k) / 720, w / 2); k == 0 ? lane.move(to: p) : lane.addLine(to: p) }
ctx.addPath(lane); ctx.strokePath()
// Start line (1 January) in signal red, crossing the band at the bottom.
ctx.setStrokeColor(rgb(0xE1251B)); ctx.setLineWidth(22); ctx.setLineCap(.butt)
ctx.move(to: point(0, -26)); ctx.addLine(to: point(0, w + 26)); ctx.strokePath()

NSGraphicsContext.restoreGraphicsState()
// App Store icons must be opaque: flatten into an RGB context without alpha.
let flat = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
flat.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: size, height: size))
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, flat.makeImage()!, nil)
CGImageDestinationFinalize(dest)
print("wrote \(out)")
