// Draws the (original) Squelchbox app icon: a dark rounded square with a resonant filter-sweep waveform.
import AppKit
let size = 1024.0
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
let rect = CGRect(x: 80, y: 80, width: size - 160, height: size - 160)
let bg = CGPath(roundedRect: rect, cornerWidth: 190, cornerHeight: 190, transform: nil)
ctx.addPath(bg); ctx.clip()
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1), CGColor(red: 0.03, green: 0.03, blue: 0.04, alpha: 1)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size), end: CGPoint(x: 0, y: 0), options: [])
// step grid
for i in 0..<16 {
    let x = 150 + Double(i) * 45.5
    let on = [0, 3, 6, 8, 10, 13].contains(i)
    ctx.setFillColor(on ? CGColor(red: 0.71, green: 1, blue: 0.23, alpha: 0.9) : CGColor(gray: 1, alpha: 0.08))
    ctx.fill(CGRect(x: x, y: 190, width: 34, height: 34))
}
// resonant decaying saw
let p = CGMutablePath()
for k in 0...700 {
    let t = Double(k) / 700
    let x = 150 + t * 724
    let env = exp(-t * 2.4)
    let saw = (t * 6).truncatingRemainder(dividingBy: 1) * 2 - 1
    let res = sin(t * 2 * .pi * 26) * env * 0.9
    let y = 560 + (saw * 0.35 + res) * 190 * (0.35 + env * 0.65)
    k == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
}
ctx.setLineWidth(18); ctx.setLineCap(.round); ctx.setLineJoin(.round)
ctx.setShadow(offset: .zero, blur: 40, color: CGColor(red: 0.23, green: 0.89, blue: 1, alpha: 0.9))
ctx.setStrokeColor(CGColor(red: 0.23, green: 0.89, blue: 1, alpha: 1))
ctx.addPath(p); ctx.strokePath()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
