import AppKit
// usage: sheet out.png cols cellWidth img...
let a = CommandLine.arguments
let out = a[1], cols = Int(a[2])!, cw = CGFloat(Double(a[3])!)
let paths = Array(a.dropFirst(4))
let imgs = paths.compactMap { NSImage(contentsOfFile: $0) }
let ratio = imgs.first.map { $0.size.height / $0.size.width } ?? 2
let ch = cw * ratio, label: CGFloat = 16
let rows = (imgs.count + cols - 1) / cols
let size = NSSize(width: CGFloat(cols) * (cw + 8), height: CGFloat(rows) * (ch + label + 8))
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor.gray.setFill(); NSRect(origin: .zero, size: size).fill()
for (i, img) in imgs.enumerated() {
    let c = i % cols, r = i / cols
    let x = CGFloat(c) * (cw + 8), y = size.height - CGFloat(r + 1) * (ch + label + 8)
    img.draw(in: NSRect(x: x, y: y, width: cw, height: ch))
    let name = (paths[i] as NSString).lastPathComponent
    (name as NSString).draw(at: NSPoint(x: x + 2, y: y + ch + 2), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.white])
}
NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
