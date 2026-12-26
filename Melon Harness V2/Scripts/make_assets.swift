import AppKit
import CoreGraphics

// Generates the V2 mark + frosted-glass app icon. Run from the V2 repo root:
//   swift Scripts/make_assets.swift

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let sourceURL = root.appendingPathComponent("Design/melon-source.png")
let markURL = root.appendingPathComponent("MelonHarnessV2/Resources/Assets.xcassets/MelonMark.imageset/melon-mark.png")
let iconMasterURL = root.appendingPathComponent("Design/appicon-1024.png")

guard let source = NSImage(contentsOf: sourceURL),
      let sourceCG = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("Не найден Design/melon-source.png")
}

func trimmedCGImage(from cg: CGImage, padding: Int = 18) -> CGImage {
    let width = cg.width
    let height = cg.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    pixels.withUnsafeMutableBytes { buffer in
        let ctx = CGContext(
            data: buffer.baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    var minX = width, minY = height, maxX = 0, maxY = 0
    for y in 0..<height {
        for x in 0..<width {
            if pixels[(y * width + x) * 4 + 3] > 16 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
    }
    guard maxX >= minX, maxY >= minY else { return cg }

    let cropW = min(width, maxX - minX + 1 + padding * 2)
    let cropH = min(height, maxY - minY + 1 + padding * 2)
    let originX = max(0, min(width - cropW, minX - padding))
    let originY = max(0, min(height - cropH, minY - padding))
    var cropped = [UInt8](repeating: 0, count: cropW * cropH * 4)
    for row in 0..<cropH {
        let sourceStart = ((originY + row) * width + originX) * 4
        let destinationStart = row * cropW * 4
        cropped[destinationStart..<(destinationStart + cropW * 4)] = pixels[sourceStart..<(sourceStart + cropW * 4)]
    }
    let data = Data(cropped) as CFData
    guard let provider = CGDataProvider(data: data) else { return cg }
    return CGImage(
        width: cropW,
        height: cropH,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: cropW * 4,
        space: colorSpace,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: true,
        intent: .defaultIntent
    ) ?? cg
}

func savePNG(_ image: NSImage, to url: URL, pixelWidth: Int? = nil) {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff) else { fatalError("Не удалось получить bitmap") }
    let finalRep: NSBitmapImageRep
    if let pixelWidth, rep.pixelsWide != pixelWidth {
        let ratio = CGFloat(pixelWidth) / CGFloat(rep.pixelsWide)
        let pixelHeight = Int((CGFloat(rep.pixelsHigh) * ratio).rounded())
        let resized = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        resized.size = NSSize(width: pixelWidth, height: pixelHeight)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: resized)
        image.draw(in: NSRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        NSGraphicsContext.restoreGraphicsState()
        finalRep = resized
    } else {
        finalRep = rep
    }
    guard let png = finalRep.representation(using: .png, properties: [:]) else {
        fatalError("Не удалось закодировать PNG")
    }
    try! png.write(to: url)
}

let croppedCG = trimmedCGImage(from: sourceCG)
let mark = NSImage(cgImage: croppedCG, size: NSSize(width: croppedCG.width, height: croppedCG.height))

// Transparent mark for the interface.
let markCanvas = NSImage(size: NSSize(width: 512, height: 512))
markCanvas.lockFocus()
NSColor.clear.setFill()
NSRect(x: 0, y: 0, width: 512, height: 512).fill()
let markRatio = CGFloat(croppedCG.width) / CGFloat(croppedCG.height)
var markDrawSize = NSSize(width: 480, height: 480)
if markRatio > 1 {
    markDrawSize = NSSize(width: 480, height: 480 / markRatio)
} else {
    markDrawSize = NSSize(width: 480 * markRatio, height: 480)
}
mark.draw(
    in: NSRect(
        x: (512 - markDrawSize.width) / 2,
        y: (512 - markDrawSize.height) / 2,
        width: markDrawSize.width,
        height: markDrawSize.height
    ),
    from: .zero,
    operation: .sourceOver,
    fraction: 1,
    respectFlipped: true,
    hints: nil
)
markCanvas.unlockFocus()
savePNG(markCanvas, to: markURL, pixelWidth: 512)

// App icon: deep green glass tile, frosted capsule, melon mark, yellow V2 pill.
let icon = NSImage(size: NSSize(width: 1024, height: 1024))
icon.lockFocus()
NSGraphicsContext.current?.imageInterpolation = .high
NSColor.clear.setFill()
NSRect(x: 0, y: 0, width: 1024, height: 1024).fill()

let tileRect = NSRect(x: 52, y: 52, width: 920, height: 920)
let tilePath = NSBezierPath(roundedRect: tileRect, xRadius: 216, yRadius: 216)

NSGraphicsContext.saveGraphicsState()
tilePath.addClip()

let tileGradient = NSGradient(colors: [
    NSColor(srgbRed: 0.11, green: 0.24, blue: 0.17, alpha: 1),
    NSColor(srgbRed: 0.031, green: 0.070, blue: 0.049, alpha: 1),
    NSColor(srgbRed: 0.020, green: 0.036, blue: 0.027, alpha: 1)
])!
tileGradient.draw(in: tileRect, angle: -68)

func drawGlow(center: NSPoint, radius: CGFloat, color: NSColor) {
    if let glow = NSGradient(starting: color, ending: color.withAlphaComponent(0)) {
        glow.draw(fromCenter: center, radius: 8, toCenter: center, radius: radius, options: [])
    }
}
drawGlow(center: NSPoint(x: 830, y: 820), radius: 360, color: NSColor(srgbRed: 1.0, green: 0.80, blue: 0.28, alpha: 0.42))
drawGlow(center: NSPoint(x: 180, y: 170), radius: 390, color: NSColor(srgbRed: 0.30, green: 0.86, blue: 0.58, alpha: 0.30))

// Soft diagonal frosted light across the tile.
NSGraphicsContext.saveGraphicsState()
let transform = NSAffineTransform()
transform.translateX(by: 512, yBy: 520)
transform.rotate(byDegrees: -18)
transform.concat()
let streak = NSBezierPath(
    roundedRect: NSRect(x: -540, y: 188, width: 1080, height: 230),
    xRadius: 115,
    yRadius: 115
)
if let streakGradient = NSGradient(colors: [
    NSColor(white: 1, alpha: 0.17),
    NSColor(white: 1, alpha: 0.03),
    NSColor(white: 1, alpha: 0.0)
]) {
    streakGradient.draw(in: streak, angle: -90)
}
NSGraphicsContext.restoreGraphicsState()

// Frosted capsule hosting the melon mark.
let capsuleRect = NSRect(x: 132, y: 326, width: 760, height: 372)
let capsulePath = NSBezierPath(roundedRect: capsuleRect, xRadius: 186, yRadius: 186)
let capsuleShadow = NSShadow()
capsuleShadow.shadowColor = NSColor.black.withAlphaComponent(0.36)
capsuleShadow.shadowBlurRadius = 34
capsuleShadow.shadowOffset = NSSize(width: 0, height: -18)
NSGraphicsContext.saveGraphicsState()
capsuleShadow.set()
if let fill = NSGradient(colors: [
    NSColor(white: 1, alpha: 0.15),
    NSColor(white: 1, alpha: 0.065),
    NSColor(white: 1, alpha: 0.035)
]) {
    fill.draw(in: capsulePath, angle: -72)
}
NSGraphicsContext.restoreGraphicsState()
NSColor(white: 1, alpha: 0.24).setStroke()
capsulePath.lineWidth = 4
capsulePath.stroke()
// Inner highlight along the top rim.
let rim = NSBezierPath()
rim.move(to: NSPoint(x: 218, y: 659))
rim.curve(to: NSPoint(x: 806, y: 659), controlPoint1: NSPoint(x: 360, y: 689), controlPoint2: NSPoint(x: 664, y: 689))
NSColor(white: 1, alpha: 0.24).setStroke()
rim.lineWidth = 5
rim.lineCapStyle = .round
rim.stroke()

let iconRatio = CGFloat(croppedCG.width) / CGFloat(croppedCG.height)
var iconMarkSize = NSSize(width: 470, height: 470)
if iconRatio > 1 {
    iconMarkSize = NSSize(width: 470, height: 470 / iconRatio)
} else {
    iconMarkSize = NSSize(width: 470 * iconRatio, height: 470)
}
let iconMarkRect = NSRect(
    x: (1024 - iconMarkSize.width) / 2,
    y: (1024 - iconMarkSize.height) / 2 + 12,
    width: iconMarkSize.width,
    height: iconMarkSize.height
)
let markShadow = NSShadow()
markShadow.shadowColor = NSColor.black.withAlphaComponent(0.42)
markShadow.shadowBlurRadius = 32
markShadow.shadowOffset = NSSize(width: 0, height: -18)
NSGraphicsContext.saveGraphicsState()
markShadow.set()
mark.draw(in: iconMarkRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
NSGraphicsContext.restoreGraphicsState()

// Yellow V2 pill.
let pillRect = NSRect(x: 428, y: 136, width: 168, height: 80)
let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 40, yRadius: 40)
let pillShadow = NSShadow()
pillShadow.shadowColor = NSColor.black.withAlphaComponent(0.38)
pillShadow.shadowBlurRadius = 26
pillShadow.shadowOffset = NSSize(width: 0, height: -12)
NSGraphicsContext.saveGraphicsState()
pillShadow.set()
NSColor(srgbRed: 1.0, green: 0.82, blue: 0.36, alpha: 1).setFill()
pillPath.fill()
NSGraphicsContext.restoreGraphicsState()
NSColor(white: 1, alpha: 0.32).setStroke()
pillPath.lineWidth = 3
pillPath.stroke()

let text = "V2" as NSString
let font = NSFont.systemFont(ofSize: 54, weight: .heavy)
let attributes: [NSAttributedString.Key: Any] = [
    .font: font,
    .foregroundColor: NSColor(srgbRed: 0.07, green: 0.08, blue: 0.035, alpha: 1)
]
let textSize = text.size(withAttributes: attributes)
text.draw(
    at: NSPoint(x: pillRect.midX - textSize.width / 2, y: pillRect.midY - textSize.height / 2 + 1),
    withAttributes: attributes
)

NSGraphicsContext.restoreGraphicsState()

// Glass rim highlight and edge.
let rimGradient = NSGradient(colors: [
    NSColor(white: 1, alpha: 0.34),
    NSColor(white: 1, alpha: 0.06),
    NSColor(white: 1, alpha: 0.14)
])!
NSGraphicsContext.saveGraphicsState()
tilePath.addClip()
rimGradient.draw(in: tilePath, angle: -45)
NSGraphicsContext.restoreGraphicsState()
NSColor(white: 1, alpha: 0.20).setStroke()
tilePath.lineWidth = 3
tilePath.stroke()

icon.unlockFocus()
savePNG(icon, to: iconMasterURL, pixelWidth: 1024)
print("OK: mark -> \(markURL.path)")
print("OK: icon master -> \(iconMasterURL.path)")
