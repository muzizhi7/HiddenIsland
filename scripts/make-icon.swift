import AppKit

let output = CommandLine.arguments[1]
let image = NSImage(size: NSSize(width: 1024, height: 1024))
image.lockFocus()
NSColor(calibratedRed: 0.09, green: 0.105, blue: 0.11, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 38, y: 38, width: 948, height: 948), xRadius: 210, yRadius: 210).fill()
let frame = NSBezierPath(roundedRect: NSRect(x: 190, y: 280, width: 644, height: 464), xRadius: 54, yRadius: 54)
NSColor(calibratedRed: 0.46, green: 0.88, blue: 0.78, alpha: 1).setStroke()
frame.lineWidth = 26
frame.stroke()
let line = NSBezierPath()
line.move(to: NSPoint(x: 195, y: 639))
line.line(to: NSPoint(x: 829, y: 639))
line.lineWidth = 22
line.stroke()
NSColor(calibratedRed: 0.46, green: 0.88, blue: 0.78, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 435, y: 681, width: 154, height: 40), xRadius: 12, yRadius: 12).fill()
NSColor.white.setFill()
NSBezierPath(roundedRect: NSRect(x: 323, y: 453, width: 378, height: 33), xRadius: 16, yRadius: 16).fill()
image.unlockFocus()
let representation = NSBitmapImageRep(data: image.tiffRepresentation!)!
try representation.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
