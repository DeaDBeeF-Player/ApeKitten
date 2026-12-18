// Copyright (C) 2026 Oleksiy Yakovenko
// Licensed under the MIT license, see the LICENSE file in the root of this repository.

// The Swift side of ApeKitten's AppKit: `import AppKit` gives the classes of ApeKitten/AppKit (the underlying clang
// module, swift/modules/module.modulemap) and, as on macOS, the Foundation of ApeKitten.
//
// The rest of this file is what Swift code written for macOS uses and neither the importer nor the API notes
// (swift/modules/AppKit.apinotes) can give: see "Source compatibility with macOS" in swift/README.md.
@_exported import Foundation

// `NSApplication.shared`: a class property on macOS. The importer's `shared()` (`+sharedApplication`) is renamed to
// `__shared()` by the API notes.
extension NSApplication {
    public static var shared: NSApplication {
        __shared()
    }
}

// NSWindowStyleMask is a typedef of NSUInteger with constants in the headers, which the API notes turn into a struct
// with a rawValue named `NSWindow.StyleMask` (as on macOS, where it is an option set).
extension NSWindow.StyleMask: OptionSet {
    public static var borderless: NSWindow.StyleMask { NSWindow.StyleMask(rawValue: 0) }
    public static var titled: NSWindow.StyleMask { NSWindow.StyleMask(rawValue: 1 << 0) }
    public static var closable: NSWindow.StyleMask { NSWindow.StyleMask(rawValue: 1 << 1) }
    public static var miniaturizable: NSWindow.StyleMask { NSWindow.StyleMask(rawValue: 1 << 2) }
    public static var resizable: NSWindow.StyleMask { NSWindow.StyleMask(rawValue: 1 << 3) }
}

// Strings: nothing bridges `String` and `NSString` here (the standard library of the Linux toolchain has no
// Objective-C bridging), so a property which is a String on macOS needs a Swift property of that type. The API notes
// rename the imported property to `__title`.
extension NSWindow {
    public var title: String {
        get {
            return String(cString: __title.utf8String)
        }
        set {
            newValue.withCString { __title = NSString(utf8String: $0)! }
        }
    }
}
