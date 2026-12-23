// The menu bar icon: a magician's hat. Ears up = listening, ears tucked in = off, "!" = needs you.
import AppKit

enum Hat { case up, tucked, trouble }
func hatImage(_ h: Hat, _ about: String) -> NSImage {
    let im = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
        NSColor.black.setFill()
        func ear(_ x: CGFloat, _ turn: CGFloat, _ long: CGFloat) {
            let p = NSBezierPath()
            p.move(to: NSPoint(x: -1.1, y: 0))
            p.curve(to: NSPoint(x: 0, y: long), controlPoint1: NSPoint(x: -2.3, y: long * 0.45), controlPoint2: NSPoint(x: -1.7, y: long * 0.9))
            p.curve(to: NSPoint(x: 1.1, y: 0), controlPoint1: NSPoint(x: 1.7, y: long * 0.9), controlPoint2: NSPoint(x: 2.3, y: long * 0.45))
            p.close()
            var t = AffineTransform(translationByX: x, byY: 7.6); t.rotate(byDegrees: turn)
            p.transform(using: t); p.fill()
        }
        switch h {
        case .up: ear(7.9, 11, 9.6); ear(12.1, -11, 9.6)
        case .tucked: break
        case .trouble:
            NSBezierPath(roundedRect: NSRect(x: 9.1, y: 12, width: 1.8, height: 5.6), xRadius: 0.9, yRadius: 0.9).fill()
            NSBezierPath(ovalIn: NSRect(x: 9, y: 9.2, width: 2, height: 2)).fill()
        }
        NSBezierPath(roundedRect: NSRect(x: 2.5, y: 6.2, width: 15, height: 1.9), xRadius: 0.95, yRadius: 0.95).fill()
        let crown = NSBezierPath()
        crown.move(to: NSPoint(x: 5.2, y: 5.5)); crown.line(to: NSPoint(x: 14.8, y: 5.5))
        crown.line(to: NSPoint(x: 14.1, y: 0.9)); crown.line(to: NSPoint(x: 5.9, y: 0.9)); crown.close()
        crown.lineJoinStyle = .round; crown.fill()
        return true
    }
    im.isTemplate = true; im.accessibilityDescription = about
    return im
}
