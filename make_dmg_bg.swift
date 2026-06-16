import AppKit
import CoreGraphics
import CoreText

let W: CGFloat = 1200
let H: CGFloat = 800

// Icon positions in pixel space (2x of logical)
let leftIconX:  CGFloat = 300   // Thermos.app center
let rightIconX: CGFloat = 900   // Applications folder center
let iconY:      CGFloat = 370   // vertical center of icons
let iconR:      CGFloat = 80    // glow radius around icon (logical); glow drawn at 160px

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
ctx.setFillColor(CGColor(red: 0.118, green: 0.133, blue: 0.157, alpha: 1.0)) // #1e2228
ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))

// --- Subtle topo / wave lines ---
// Smooth sinusoidal waves, not pseudo-random. Stroke is white at very low alpha.
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.035))
ctx.setLineWidth(1.0)

let waveSpacing: CGFloat = 60
var lineY: CGFloat = 0
while lineY <= H + waveSpacing {
    ctx.beginPath()
    let startX: CGFloat = 0
    ctx.move(to: CGPoint(x: startX, y: lineY))

    // Walk across the canvas plotting points at small steps
    let step: CGFloat = 6
    var x: CGFloat = step
    while x <= W {
        // Two overlapping sine waves at different frequencies for a gentle topo feel
        let wave = 8.0 * sin(x * 0.012 + lineY * 0.04)
                 + 4.0 * sin(x * 0.025 - lineY * 0.02)
        ctx.addLine(to: CGPoint(x: x, y: lineY + wave))
        x += step
    }
    ctx.strokePath()
    lineY += waveSpacing
}

// --- Radial glow spots under each icon ---
// Center: cyan at alpha 0.12; edge: transparent. Radius: 160px.
let glowCenterColor = CGColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 0.12)
let glowEdgeColor   = CGColor(red: 0.0, green: 0.85, blue: 1.0, alpha: 0.0)
let glowLocations: [CGFloat] = [0.0, 1.0]

if let glowGradient = CGGradient(colorsSpace: colorspace,
                                 colors: [glowCenterColor, glowEdgeColor] as CFArray,
                                 locations: glowLocations) {
    for cx in [leftIconX, rightIconX] {
        let center = CGPoint(x: cx, y: iconY)
        ctx.drawRadialGradient(
            glowGradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: 160,
            options: []
        )
    }
}

// --- Arrow ---
// Spans pixel x = 470 to x = 730, centered at y = iconY.
// Stem: ±18px. Arrowhead: last 70px wide, ±55px tall.
let arrowLeft:  CGFloat = 470
let arrowRight: CGFloat = 730
let stemH:      CGFloat = 18    // half-height of stem
let headW:      CGFloat = 70    // horizontal length of arrowhead section
let headH:      CGFloat = 55    // half-height of arrowhead tip

let arrowPath = CGMutablePath()
arrowPath.move(to:    CGPoint(x: arrowLeft,           y: iconY - stemH))
arrowPath.addLine(to: CGPoint(x: arrowRight - headW,  y: iconY - stemH))
arrowPath.addLine(to: CGPoint(x: arrowRight - headW,  y: iconY - headH))
arrowPath.addLine(to: CGPoint(x: arrowRight,          y: iconY))
arrowPath.addLine(to: CGPoint(x: arrowRight - headW,  y: iconY + headH))
arrowPath.addLine(to: CGPoint(x: arrowRight - headW,  y: iconY + stemH))
arrowPath.addLine(to: CGPoint(x: arrowLeft,           y: iconY + stemH))
arrowPath.closeSubpath()

// Glow pass: shadow / blur gives the cyan glow halo
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 0), blur: 22,
              color: CGColor(red: 0.0, green: 0.88, blue: 1.0, alpha: 0.85))
ctx.setFillColor(CGColor(red: 0.12, green: 0.88, blue: 1.0, alpha: 1.0))
ctx.addPath(arrowPath)
ctx.fillPath()
ctx.restoreGState()

// Solid pass: crisp arrow on top, no shadow
ctx.saveGState()
ctx.setFillColor(CGColor(red: 0.12, green: 0.88, blue: 1.0, alpha: 1.0))
ctx.addPath(arrowPath)
ctx.fillPath()
ctx.restoreGState()

// --- Instruction text ---
// "Drag Thermos to your Applications folder"
// Pixel position: horizontally centered, 620px from top of the canvas.
//
// The context has a flip transform (origin top-left, y grows down), which also
// flips text glyphs upside-down. Fix this by setting a flipped text matrix so
// glyphs render right-side up, then draw at y=620 directly in our flipped space.

let text = "Drag Thermos to your Applications folder" as CFString

// Font at 26pt (2x of 13pt logical)
let font = CTFontCreateWithName("HelveticaNeue" as CFString, 26, nil)

// White at 0.45 alpha
let textColor = CGColor(red: 1, green: 1, blue: 1, alpha: 0.45)

let attributes: [CFString: Any] = [
    kCTFontAttributeName:            font,
    kCTForegroundColorAttributeName: textColor
]

let attrString = CFAttributedStringCreate(nil, text, attributes as CFDictionary)!
let line = CTLineCreateWithAttributedString(attrString)

// Measure the line so we can center it
let lineBounds = CTLineGetBoundsWithOptions(line, [])
let textWidth = lineBounds.width

// Horizontal center; 620px from top (in our flipped coordinate space)
let textX = (W - textWidth) / 2
let textY: CGFloat = 620   // pixels from top

// Un-flip the text matrix so glyphs are upright in the flipped context.
// CGAffineTransform.identity would mirror glyphs; scale y by -1 to correct.
ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)

// CTLineDraw places the baseline at textPosition.
// Center the text block visually around textY:
//   total cap height ≈ ascent + descent; center at textY.
let ascent  = CTFontGetAscent(font)
let descent = CTFontGetDescent(font)
let lineHeight = ascent + descent
ctx.textPosition = CGPoint(x: textX, y: textY + (lineHeight / 2) - descent)
CTLineDraw(line, ctx)

// --- Render and save ---
let cgImage = ctx.makeImage()!
let bitmapRep = NSBitmapImageRep(cgImage: cgImage)
bitmapRep.size = NSSize(width: W / 2, height: H / 2)  // signal @2x logical size
let pngData = bitmapRep.representation(using: .png, properties: [:])!
try! pngData.write(to: URL(fileURLWithPath: "dmg_bg_programmatic.png"))
print("Written: dmg_bg_programmatic.png (\(Int(W))x\(Int(H)))")
