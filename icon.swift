import AppKit

let size = 1024.0
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let rect = NSRect(x: 0, y: 0, width: size, height: size).insetBy(dx: 90, dy: 90)
let path = NSBezierPath(roundedRect: rect, xRadius: 190, yRadius: 190)
NSGradient(colors: [NSColor(red: 0.16, green: 0.72, blue: 0.45, alpha: 1),
                    NSColor(red: 0.05, green: 0.45, blue: 0.35, alpha: 1)])!.draw(in: path, angle: -90)
let emoji = "✏️" as NSString
let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 520)]
let es = emoji.size(withAttributes: attrs)
emoji.draw(at: NSPoint(x: (size - es.width) / 2, y: (size - es.height) / 2 - 10), withAttributes: attrs)
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
