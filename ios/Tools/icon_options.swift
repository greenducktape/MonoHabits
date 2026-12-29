// Renders 5 app-icon alternatives (1024×1024, opaque) + a preview sheet.
// Run: swift Tools/icon_options.swift <out-dir>
import AppKit
import ImageIO

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-options"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
let S: CGFloat = 1024

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
let paper: UInt32 = 0xF4F3EF, ink: UInt32 = 0x0E0E0E, red: UInt32 = 0xE1251B, tartan: UInt32 = 0xA63A24
let green = [0xD5DBB0, 0x9DB57A, 0x4F7D45, 0x1F4626] as [UInt32]

func render(_ name: String, _ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    draw(ctx)
    let img = ctx.makeImage()!
    let url = URL(fileURLWithPath: "\(outDir)/\(name).png")
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
    return img
}

func fill(_ c: CGContext, _ hex: UInt32) { c.setFillColor(rgb(hex)); c.fill(CGRect(x: 0, y: 0, width: S, height: S)) }

/// Stadium (rounded-rect track) path centred in the icon.
func stadium(w: CGFloat, h: CGFloat) -> CGPath {
    let r = CGRect(x: (S - w) / 2, y: (S - h) / 2, width: w, height: h)
    return CGPath(roundedRect: r, cornerWidth: w / 2, cornerHeight: w / 2, transform: nil)
}

var images: [(String, String, CGImage)] = []

// 1 — Vuelta: one white lap on deep turf, red start mark.
images.append(("1-vuelta", "Vuelta", render("1-vuelta") { c in
    fill(c, green[3])
    c.addPath(stadium(w: 470, h: 700)); c.setStrokeColor(rgb(paper)); c.setLineWidth(70); c.strokePath()
    c.addPath(stadium(w: 470, h: 700)); c.setStrokeColor(rgb(green[3])); c.setLineWidth(6); c.strokePath() // lane line
    c.setFillColor(rgb(red)); c.fill(CGRect(x: S / 2 - 9, y: (S - 700) / 2 - 52, width: 18, height: 104))
}))

// 2 — Calles: three lanes, the middle one run to the end.
images.append(("2-calles", "Calles", render("2-calles") { c in
    fill(c, paper)
    let x0: CGFloat = 200, x1: CGFloat = 824
    for (i, y) in [362.0, 512.0, 662.0].enumerated() {
        c.setFillColor(rgb(ink)); c.fill(CGRect(x: x0, y: y - 3, width: x1 - x0, height: 6))
        if i == 1 { c.setFillColor(rgb(green[2])); c.fill(CGRect(x: x0, y: y - 34, width: x1 - x0, height: 68)) }
        if i == 0 { c.setFillColor(rgb(green[2], 0.35)); c.fill(CGRect(x: x0, y: y - 34, width: (x1 - x0) * 0.55, height: 68)) }
    }
    c.setFillColor(rgb(red)); c.fill(CGRect(x: x1 - 6, y: 280, width: 12, height: 464)) // finish line
}))

// 3 — Año: twelve month arcs from pale to deep green; red dot = today.
images.append(("3-ano", "Año", render("3-ano") { c in
    fill(c, ink)
    let center = CGPoint(x: S / 2, y: S / 2), r: CGFloat = 300
    for m in 0..<12 {
        let t = CGFloat(m) / 11
        let colors = green
        let idx = min(Int(t * 3), 2), f = t * 3 - CGFloat(idx)
        func ch(_ h: UInt32, _ s: UInt32) -> CGFloat { CGFloat((h >> s) & 0xFF) / 255 }
        let a = colors[idx], b = colors[idx + 1]
        let col = CGColor(red: ch(a, 16) + (ch(b, 16) - ch(a, 16)) * f, green: ch(a, 8) + (ch(b, 8) - ch(a, 8)) * f,
                          blue: ch(a, 0) + (ch(b, 0) - ch(a, 0)) * f, alpha: 1)
        // clockwise from 12 o'clock (CG y-up → negate)
        let start = .pi / 2 - CGFloat(m) * (2 * .pi / 12) - 0.06
        let end = start - (2 * .pi / 12) + 0.12
        c.addArc(center: center, radius: r, startAngle: start, endAngle: end, clockwise: true)
        c.setStrokeColor(col); c.setLineWidth(96); c.setLineCap(.butt); c.strokePath()
    }
    c.setFillColor(rgb(red)); c.fillEllipse(in: CGRect(x: center.x + r * cos(-0.35) - 46, y: center.y + r * sin(-0.35) - 46 + 0, width: 92, height: 92))
}))

// 4 — o. : heavy lowercase o and a full stop, paper on tartan.
images.append(("4-o", "o.", render("4-o") { c in
    fill(c, tartan)
    c.setStrokeColor(rgb(paper)); c.setLineWidth(128)
    c.strokeEllipse(in: CGRect(x: 236, y: 300, width: 400, height: 424))
    c.setFillColor(rgb(paper)); c.fill(CGRect(x: 700, y: 300, width: 104, height: 104))
}))

// 5 — Progreso: bold ink track, the distance run so far in red.
images.append(("5-progreso", "Progreso", render("5-progreso") { c in
    fill(c, paper)
    let w: CGFloat = 520, h: CGFloat = 760
    c.addPath(stadium(w: w, h: h)); c.setStrokeColor(rgb(ink)); c.setLineWidth(84); c.strokePath()
    // red arc: bottom straight-start → up the right side (~ one third of the lap)
    let r = w / 2, cx = S / 2, bottomY = (S - h) / 2 + r
    let p = CGMutablePath()
    p.addArc(center: CGPoint(x: cx, y: bottomY), radius: r, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
    p.addLine(to: CGPoint(x: cx + r, y: S / 2 + 60))
    c.addPath(p); c.setStrokeColor(rgb(red)); c.setLineWidth(84); c.setLineCap(.butt); c.strokePath()
    c.setFillColor(rgb(ink)); c.fill(CGRect(x: cx - 5, y: (S - h) / 2 - 66, width: 10, height: 132)) // start line
}))

// Preview sheet: each icon masked like iOS, large + home-screen size, with name.
let cols = images.count, cell: CGFloat = 300, pad: CGFloat = 40
let sheetW = CGFloat(cols) * (cell + pad) + pad, sheetH: CGFloat = 520
let sheet = CGContext(data: nil, width: Int(sheetW), height: Int(sheetH), bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
sheet.setFillColor(rgb(0xD9D7D0)); sheet.fill(CGRect(x: 0, y: 0, width: sheetW, height: sheetH))
for (i, (_, label, img)) in images.enumerated() {
    let x = pad + CGFloat(i) * (cell + pad)
    for (size, y) in [(cell, 160.0), (72.0, 50.0)] {
        let r = CGRect(x: x + (cell - size) / 2, y: y, width: size, height: size)
        sheet.saveGState()
        sheet.addPath(CGPath(roundedRect: r, cornerWidth: size * 0.2237, cornerHeight: size * 0.2237, transform: nil))
        sheet.clip(); sheet.draw(img, in: r); sheet.restoreGState()
    }
    let attr: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 26, weight: .semibold), .foregroundColor: NSColor.black]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(i + 1) · \(label)", attributes: attr))
    sheet.textPosition = CGPoint(x: x + 8, y: 480); CTLineDraw(line, sheet)
}
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: "\(outDir)/preview.png") as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, sheet.makeImage()!, nil); CGImageDestinationFinalize(dest)
print("wrote \(images.count) icons + preview.png to \(outDir)")
