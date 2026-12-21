import AppKit

// Original vector artwork, rendered at every macOS icon resolution without external assets.
let destination = CommandLine.arguments.dropFirst().first ?? "Resources/Showndy.iconset"
try FileManager.default.createDirectory(atPath: destination, withIntermediateDirectories: true)
func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func rounded(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}
func draw() {
    let tile = rounded(NSRect(x: 52, y: 52, width: 920, height: 920), 210)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x020817, alpha: 0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -15)
    shadow.shadowBlurRadius = 30
    shadow.set()
    color(0x101E39).setFill(); tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0x203858), ending: color(0x081329))!.draw(in: tile, angle: -70)
    color(0xFFFFFF, alpha: 0.14).setStroke(); tile.lineWidth = 3; tile.stroke()

    let screen = rounded(NSRect(x: 185, y: 286, width: 654, height: 470), 72)
    NSGraphicsContext.saveGraphicsState()
    let glow = NSShadow()
    glow.shadowColor = color(0x2CDAC9, alpha: 0.23)
    glow.shadowBlurRadius = 46; glow.shadowOffset = .zero; glow.set()
    color(0x44E8DD).setFill(); screen.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0x77F1EB), ending: color(0x16AFAF))!.draw(in: screen, angle: -70)
    let inner = rounded(NSRect(x: 214, y: 317, width: 596, height: 407), 47)
    NSGradient(starting: color(0x143C53), ending: color(0x10243D))!.draw(in: inner, angle: -80)
    color(0xC2FFFF, alpha: 0.36).setStroke(); screen.lineWidth = 3; screen.stroke()

    // Quiet recording waveform reads clearly without introducing lettering at small sizes.
    for (index, height) in [54, 100, 150, 88, 46].enumerated() {
        color(0x72EEE6, alpha: 0.94).setFill()
        rounded(NSRect(x: 330 + index * 43, y: 512 - height / 2, width: 19, height: height), 9.5).fill()
    }
    color(0x5DDDD4, alpha: 0.55).setFill()
    rounded(NSRect(x: 386, y: 217, width: 252, height: 23), 11.5).fill()
    color(0x6CE6DF, alpha: 0.22).setFill()
    rounded(NSRect(x: 464, y: 238, width: 96, height: 48), 14).fill()

    NSGraphicsContext.saveGraphicsState()
    let badgeShadow = NSShadow()
    badgeShadow.shadowColor = color(0x030916, alpha: 0.6)
    badgeShadow.shadowBlurRadius = 23; badgeShadow.shadowOffset = NSSize(width: 0, height: -10); badgeShadow.set()
    color(0x0C1930).setFill()
    NSBezierPath(ovalIn: NSRect(x: 610, y: 202, width: 236, height: 236)).fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0xFF9A87), ending: color(0xFF4F69))!.draw(in: NSBezierPath(ovalIn: NSRect(x: 631, y: 223, width: 194, height: 194)), angle: -80)
    color(0xFFE7E0, alpha: 0.7).setStroke()
    let rim = NSBezierPath(ovalIn: NSRect(x: 632, y: 224, width: 192, height: 192)); rim.lineWidth = 3; rim.stroke()
}
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = base * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current!.imageInterpolation = .high
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: destination).appendingPathComponent(name))
    }
}
print("Generated \(destination)")
