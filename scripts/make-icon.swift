// Draws the app icon (our own design: a clipboard holding a stack of cards) into an .iconset folder.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // Background tile.
    let tile = NSBezierPath(roundedRect: NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8), xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(colors: [NSColor(red: 0.10, green: 0.62, blue: 0.62, alpha: 1), NSColor(red: 0.16, green: 0.36, blue: 0.95, alpha: 1)])!
        .draw(in: tile, angle: -60)
    // Clipboard board.
    let board = NSRect(x: s * 0.27, y: s * 0.2, width: s * 0.46, height: s * 0.56)
    NSColor(white: 1, alpha: 0.22).setFill()
    NSBezierPath(roundedRect: board, xRadius: s * 0.05, yRadius: s * 0.05).fill()
    // Stack of three cards, the front one white with text lines.
    for i in 0..<3 {
        let inset = CGFloat(2 - i) * s * 0.025
        let r = NSRect(x: board.minX + s * 0.04 + inset, y: board.minY + s * 0.05 + CGFloat(i) * s * 0.05,
                       width: board.width - s * 0.08 - inset * 2, height: s * 0.3)
        NSColor(white: 1, alpha: i == 2 ? 0.97 : 0.45 + CGFloat(i) * 0.2).setFill()
        NSBezierPath(roundedRect: r, xRadius: s * 0.03, yRadius: s * 0.03).fill()
        if i == 2 {
            NSColor(red: 0.16, green: 0.40, blue: 0.85, alpha: 0.85).setFill()
            for (n, w) in [0.7, 0.5, 0.6].enumerated() {
                let line = NSRect(x: r.minX + s * 0.04, y: r.maxY - s * 0.07 - CGFloat(n) * s * 0.07,
                                  width: (r.width - s * 0.08) * CGFloat(w), height: s * 0.03)
                NSBezierPath(roundedRect: line, xRadius: s * 0.015, yRadius: s * 0.015).fill()
            }
        }
    }
    // Clip at the top.
    let clip = NSRect(x: s * 0.4, y: board.maxY - s * 0.04, width: s * 0.2, height: s * 0.09)
    NSColor(white: 0.97, alpha: 1).setFill()
    NSBezierPath(roundedRect: clip, xRadius: s * 0.03, yRadius: s * 0.03).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
