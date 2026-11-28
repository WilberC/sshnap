// Draws the SSHNap app icon: the classic terminal prompt ">_" (the usual SSH
// glyph) on a dark graphite macOS-style squircle.
// Usage: swift assets/gen_icon.swift assets/icon_1024.png
import AppKit

let canvas: CGFloat = 1024
let image = NSImage(size: NSSize(width: canvas, height: canvas))
image.lockFocus()

// macOS Big Sur+ grid: 824 pt body inset 100 pt, ~185 pt corner radius.
let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
let body = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)

NSGraphicsContext.current?.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.shadowBlurRadius = 22
shadow.set()
NSColor(calibratedWhite: 0.08, alpha: 1).setFill()
body.fill()
NSGraphicsContext.current?.restoreGraphicsState()

NSGradient(
    starting: NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.08, alpha: 1),
    ending: NSColor(calibratedRed: 0.24, green: 0.27, blue: 0.32, alpha: 1)
)!.draw(in: body, angle: 90)

// Thin inner rim so the dark icon does not melt into a dark Dock.
NSColor.white.withAlphaComponent(0.14).setStroke()
let rim = NSBezierPath(roundedRect: rect.insetBy(dx: 3, dy: 3), xRadius: 182, yRadius: 182)
rim.lineWidth = 6
rim.stroke()

let green = NSColor(calibratedRed: 0.30, green: 0.92, blue: 0.48, alpha: 1)

// Soft glow behind the prompt, like phosphor on a terminal.
NSGraphicsContext.current?.saveGraphicsState()
let glow = NSShadow()
glow.shadowColor = green.withAlphaComponent(0.55)
glow.shadowOffset = .zero
glow.shadowBlurRadius = 40
glow.set()

green.setStroke()

// ">" chevron
let chevron = NSBezierPath()
chevron.move(to: NSPoint(x: 290, y: 660))
chevron.line(to: NSPoint(x: 470, y: 512))
chevron.line(to: NSPoint(x: 290, y: 364))
chevron.lineWidth = 78
chevron.lineCapStyle = .round
chevron.lineJoinStyle = .round
chevron.stroke()

// "_" cursor
let cursor = NSBezierPath()
cursor.move(to: NSPoint(x: 540, y: 364))
cursor.line(to: NSPoint(x: 734, y: 364))
cursor.lineWidth = 78
cursor.lineCapStyle = .round
cursor.stroke()

NSGraphicsContext.current?.restoreGraphicsState()

image.unlockFocus()

let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
let png = rep.representation(using: .png, properties: [:])!
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
try! png.write(to: URL(fileURLWithPath: out))
print("written \(out) at \(rep.pixelsWide)x\(rep.pixelsHigh)")
