// Draws the app icon: rabbit ears and a spark coming out of a magician's hat.
// Usage: icon <output folder>.  Writes AppIcon.iconset, ready for iconutil.
import AppKit

struct Look { var top = "#DDD5C6", bottom = "#B8AB94", hat = "#2B2926", shade = "#1A1917", band = "#94836A", ear = "#FBF8F1", inner = "#CDBB9B", hole = "#0C0B0A", spark = "#FFFFFF" }
func svg(_ px: Int, _ c: Look = Look()) -> String {
    let small = px <= 32
    func star(_ x: Int, _ y: Int, _ r: Int) -> String {
        let k = max(3, r / 7)
        return "<path transform=\"translate(\(x) \(y))\" d=\"M0 -\(r) Q\(k) -\(k) \(r) 0 Q\(k) \(k) 0 \(r) Q-\(k) \(k) -\(r) 0 Q-\(k) -\(k) 0 -\(r)Z\" fill=\"\(c.spark)\"/>"
    }
    func ear(_ x: Int, _ turn: Int, _ flip: Int) -> String {
        "<g transform=\"translate(\(x) 668) rotate(\(turn)) scale(\(Double(flip) * 1.12) 1.12)\"><path d=\"M-46 0 C-84 -120 -92 -290 -14 -384 C-6 -394 8 -394 16 -384 C92 -290 78 -120 46 0Z\" fill=\"\(c.ear)\"/>" +
        (small ? "" : "<path d=\"M-20 -30 C-46 -130 -52 -250 0 -322 C50 -250 42 -130 20 -30Z\" fill=\"\(c.inner)\"/>") + "</g>"
    }
    // Small sizes lose the fine details and gain a bigger spark.
    let sparks = small ? star(800, 318, 100) : star(790, 300, 82) + star(846, 440, 34) + star(248, 392, 46)
    return """
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
    <defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="\(c.top)"/><stop offset="1" stop-color="\(c.bottom)"/></linearGradient>
    <linearGradient id="h" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="\(c.hat)"/><stop offset="0.6" stop-color="\(c.hat)"/><stop offset="1" stop-color="\(c.shade)"/></linearGradient></defs>
    <rect x="100" y="100" width="824" height="824" rx="186" fill="url(#g)"/>
    <rect x="102" y="102" width="820" height="820" rx="184" fill="none" stroke="#FFFFFF" stroke-opacity="0.10" stroke-width="4"/>
    <g transform="translate(-10 6)">
    <ellipse cx="512" cy="586" rx="282" ry="66" fill="\(c.hat)"/>
    <ellipse cx="512" cy="582" rx="204" ry="40" fill="\(c.hole)"/>
    \(ear(446, -12, 1))\(ear(568, 12, -1))
    <path d="M318 600 L356 806 C362 842 662 842 668 806 L706 600 C660 640 364 640 318 600Z" fill="url(#h)"/>
    <path d="M325 640 L337 706 C420 742 604 742 687 706 L699 640 C610 676 414 676 325 640Z" fill="\(c.band)"/>
    <path d="M230 586 A282 66 0 0 0 794 586 L716 582 A204 40 0 0 1 308 582 Z" fill="\(c.hat)"/>
    <path d="M236 600 A282 66 0 0 0 788 600" fill="none" stroke="#FFFFFF" stroke-opacity="0.16" stroke-width="5"/>
    \(sparks)
    </g></svg>
    """
}
func draw(_ px: Int, _ c: Look = Look()) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let g = NSGraphicsContext(bitmapImageRep: rep)!, k = CGFloat(px) / 1024
    NSGraphicsContext.current = g
    g.imageInterpolation = .high
    g.cgContext.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 28 * k, color: CGColor(gray: 0, alpha: 0.35))
    NSImage(data: Data(svg(px, c).utf8))!.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    return rep.representation(using: .png, properties: [:])!
}
let out = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("AppIcon.iconset")
try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for p in [16, 32, 128, 256, 512] {
    try! draw(p).write(to: out.appendingPathComponent("icon_\(p)x\(p).png"))
    try! draw(p * 2).write(to: out.appendingPathComponent("icon_\(p)x\(p)@2x.png"))
}
