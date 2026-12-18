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

    // macOS 14 name of `activateIgnoringOtherApps:`
    public func activate(ignoringOtherApps flag: Bool) {
        activateIgnoringOtherApps(flag)
    }
}

// NSWindowStyleMask is a typedef of NSUInteger with constants in the headers, which the API notes turn into a struct
// with a rawValue; on macOS it is an option set.
extension NSWindowStyleMask: OptionSet {
    public static var borderless: NSWindowStyleMask { NSWindowStyleMask(rawValue: 0) }
    public static var titled: NSWindowStyleMask { NSWindowStyleMask(rawValue: 1 << 0) }
    public static var closable: NSWindowStyleMask { NSWindowStyleMask(rawValue: 1 << 1) }
    public static var miniaturizable: NSWindowStyleMask { NSWindowStyleMask(rawValue: 1 << 2) }
    public static var resizable: NSWindowStyleMask { NSWindowStyleMask(rawValue: 1 << 3) }
}

// Strings: nothing bridges `String` and `NSString` here (the standard library of the Linux toolchain has no
// Objective-C bridging), so a property which is a String on macOS needs a Swift property of that type. The API notes
// rename the imported property to `__title`.
extension NSWindow {
    public var title: String {
        get {
            guard let s = __title else { return "" }
            return String(cString: s.utf8String)
        }
        set {
            newValue.withCString { __title = NSString(utf8String: $0) }
        }
    }
}
