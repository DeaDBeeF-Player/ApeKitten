// Copyright (C) 2026 Oleksiy Yakovenko
// Licensed under the MIT license, see the LICENSE file in the root of this repository.

// The Swift side of ApeKitten's Foundation: `import Foundation` gives the Objective-C classes of ApeKitten/Foundation
// (the underlying clang module, swift/modules/module.modulemap) and the value types of the toolchain's
// swift-foundation (Data, Date, URL, UUID, Decimal, Calendar, Locale, Codable and so on), which do not depend on
// Objective-C.
@_exported import FoundationEssentials
// as on macOS, `import Foundation` gives `#selector`, `Selector`, `ObjCBool`
@_exported import ObjectiveC

// What macOS code written for Foundation uses and the importer does not give (see "Source compatibility with macOS"
// in swift/README.md).

// swift-foundation has no `Notification`; ApeKitten's NSNotification is the type of the delegate methods.
public typealias Notification = NSNotification

extension NSRect {
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.init(origin: NSPoint(x: x, y: y), size: NSSize(width: width, height: height))
    }

    public static var zero: NSRect { NSRect(origin: NSPoint(x: 0, y: 0), size: NSSize(width: 0, height: 0)) }
}

extension NSPoint {
    public static var zero: NSPoint { NSPoint(x: 0, y: 0) }
}

extension NSSize {
    public static var zero: NSSize { NSSize(width: 0, height: 0) }
}
