/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

// ApeKitten's AppKit from Swift without Swift subclasses, so it builds with both runtimes (a display is needed): a
// window, a button, and the value types and constants which the importer takes from the headers.
import AppKit
import ObjectiveC

func ns(_ s: String) -> NSString {
    s.withCString { NSString(utf8String: $0)! }
}

func str(_ s: NSString) -> String {
    String(cString: s.utf8String!)
}

_ = NSApplication.shared

let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable],
                      backing: .buffered, defer: false)
window.title = "Hello"
let button = NSButton(frame: NSRect(x: 10, y: 20, width: 80, height: 30))
button.title = ns("Press")
window.contentView!.addSubview(button)
print("window:", window.title, window.contentView!.subviews.count, str(button.title))

let rect: CGRect = NSMakeRect(1, 2, 3, 4)
let point = CGPoint(x: rect.origin.x, y: rect.origin.y)
let size = NSSize(width: rect.size.width, height: rect.size.height)
let insets = NSEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)
print("geometry:", point.x, point.y, size.width, size.height, insets.left, button.frame.size.width)

let transform = NSAffineTransform()
transform.translateX(by: 10, yBy: 20)
transform.scale(by: 2)
let m: NSAffineTransformStruct = transform.transformStruct
let moved = transform.transform(NSPoint(x: 1, y: 1))
print("transform:", m.m11, m.m22, m.tX, m.tY, moved.x, moved.y)
let cg = CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 5, ty: 6)
print("affine:", cg.a, cg.d, cg.tx, cg.ty)

print("url errors:", NSURLErrorCancelled, NSURLErrorTimedOut, str(NSURLErrorDomain))
let flags: NSEvent.ModifierFlags = [.shift, .command]
print("events:", NSEvent.EventType.keyDown.rawValue, NSEvent.EventType.leftMouseDown.rawValue,
      flags.contains(.shift), flags.contains(.option))
let color = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 1)
print("color:", color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent)
let found = ns("hello window").range(of: ns("window"))
print("range:", found.location, found.length)
print("font:", NSFont.systemFont(ofSize: 12).pointSize)
