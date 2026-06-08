import AppKit
import CoreGraphics

// Canvas: 1200x800 (2x retina for a 600x400 logical window)
let W: CGFloat = 1200
let H: CGFloat = 800

// Icon positions in LOGICAL (600x400) space → scale by 2 for pixel space
// Icons at logical (150, 200) and (450, 200), icon size 100pt
// In 2x pixel space: centers at (300, 400) and (900, 400)
let leftCenterX:  CGFloat = 300
let rightCenterX: CGFloat = 900
let iconCenterY:  CGFloat = 380   // slightly above mid to leave room for label

let colorspace = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(
    data: nil, width: Int(W), height: Int(H),
    bitsPerComponent: 8, bytesPerRow: 0,
    space: colorspace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!

// Flip coordinate system so (0,0) is top-left
ctx.translateBy(x: 0, y: H)
ctx.scaleBy(x: 1, y: -1)

// --- Background fill ---
let bgColor = CGColor(red: 0.118, green: 0.133, blue: 0.157, alpha: 1.0) // #1e2228
ctx.setFillColor(bgColor)
ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))

// --- Subtle radial glow spots under each icon ---
let glowColors = [
    CGColor(red: 0.0, green: 0.75, blue: 0.9, alpha: 0.07),
    CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
]
let glowLocations: [CGFloat] = [0, 1]

for cx in [leftCenterX, rightCenterX] {
    if let gradient = CGGradient(colorsSpace: colorspace,
                                 colors: glowColors as CFArray,
                                 locations: glowLocations) {
        ctx.drawRadialGradient(
            gradient,
            startCenter: CGPoint(x: cx, y: iconCenterY),
            startRadius: 0,
            endCenter: CGPoint(x: cx, y: iconCenterY),
            endRadius: 220,
            options: []
        )
    }
}

// --- Subtle topo lines ---
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.04))
ctx.setLineWidth(1.2)
for i in stride(from: 0, through: Int(H) + 200, by: 55) {
    let y = CGFloat(i)
    ctx.beginPath()
    ctx.move(to: CGPoint(x: 0, y: y))
    var x: CGFloat = 0
    while x < W {
        let cp1 = CGPoint(x: x + 80, y: y - 30 + CGFloat((i * 7 + Int(x)) % 50))
        let cp2 = CGPoint(x: x + 120, y: y + 20 + CGFloat((i * 3 + Int(x)) % 40))
        let end = CGPoint(x: x + 200, y: y + CGFloat((i + Int(x)) % 20 - 10))
        ctx.addCurve(to: end, control1: cp1, control2: cp2)
        x += 200
    }
    ctx.strokePath()
}

// --- Arrow ---
// Arrow spans from x=490 to x=710, centered vertically at iconCenterY
let arrowY = iconCenterY
let arrowLeft:  CGFloat = 490
let arrowRight: CGFloat = 710
let stemH:  CGFloat = 22   // half-height of stem
let headW:  CGFloat = 90   // horizontal length of arrowhead
let headH:  CGFloat = 72   // half-height of arrowhead tip

let arrowPath = CGMutablePath()
arrowPath.move(to: CGPoint(x: arrowLeft, y: arrowY - stemH))
arrowPath.addLine(to: CGPoint(x: arrowRight - headW, y: arrowY - stemH))
arrowPath.addLine(to: CGPoint(x: arrowRight - headW, y: arrowY - headH))
arrowPath.addLine(to: CGPoint(x: arrowRight, y: arrowY))
arrowPath.addLine(to: CGPoint(x: arrowRight - headW, y: arrowY + headH))
arrowPath.addLine(to: CGPoint(x: arrowRight - headW, y: arrowY + stemH))
arrowPath.addLine(to: CGPoint(x: arrowLeft, y: arrowY + stemH))
arrowPath.closeSubpath()

// Glow pass (wider, softer)
ctx.setShadow(offset: CGSize(width: 0, height: 0), blur: 28,
              color: CGColor(red: 0.0, green: 0.9, blue: 1.0, alpha: 0.9))
ctx.setFillColor(CGColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 1.0))
ctx.addPath(arrowPath)
ctx.fillPath()

// Solid fill pass (crisp)
ctx.setShadow(offset: .zero, blur: 0, color: nil)
ctx.setFillColor(CGColor(red: 0.12, green: 0.88, blue: 1.0, alpha: 1.0))
ctx.addPath(arrowPath)
ctx.fillPath()

// --- Render and save ---
let cgImage = ctx.makeImage()!
let bitmapRep = NSBitmapImageRep(cgImage: cgImage)
bitmapRep.size = NSSize(width: W / 2, height: H / 2)   // signal @2x logical size
let pngData = bitmapRep.representation(using: .png, properties: [:])!
try! pngData.write(to: URL(fileURLWithPath: "dmg_bg_programmatic.png"))
print("Written: dmg_bg_programmatic.png (\(Int(W))x\(Int(H)))")
