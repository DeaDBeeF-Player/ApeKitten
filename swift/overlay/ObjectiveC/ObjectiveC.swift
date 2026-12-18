// Copyright (C) 2026 Oleksiy Yakovenko
// Licensed under the MIT license, see the LICENSE file in the root of this repository.

// The Swift compiler builds the value of `#selector(...)` as a `Selector` of the module ObjectiveC: a struct with one
// pointer, which is the SEL (runtime/swift_interop.c turns the names in the section objc_selrefs into SELs).
// The compiler needs `ObjCBool` and the two conversion functions below (looked up by name in this module) for every
// `@objc` method of a Swift class which takes or returns a `Bool`: the thunk which the Objective-C runtime calls
// converts at the boundary. BOOL is the C `bool` in this runtime's objc.h, as on arm64 Apple platforms.
public struct ObjCBool: ExpressibleByBooleanLiteral {
    var _value: Bool

    public init(_ value: Bool) {
        _value = value
    }

    public init(booleanLiteral value: Bool) {
        _value = value
    }

    public var boolValue: Bool {
        _value
    }
}

@_transparent public func _convertBoolToObjCBool(_ x: Bool) -> ObjCBool {
    ObjCBool(x)
}

@_transparent public func _convertObjCBoolToBool(_ x: ObjCBool) -> Bool {
    x.boolValue
}

// The compiler calls this to turn the `id` which an Objective-C method returns, or which is a parameter of a method
// that a Swift class overrides, into the `Any` that `id` is imported as (the standard library of Apple's platforms
// has it, the one of the Linux toolchain does not).
public func _bridgeAnyObjectToAny(_ possiblyNullObject: AnyObject?) -> Any {
    if let nonnullObject = possiblyNullObject {
        return nonnullObject
    }
    return Optional<Any>.none as Any
}

@_silgen_name("objc_autoreleasePoolPush")
private func _autoreleasePoolPush() -> UnsafeMutableRawPointer

@_silgen_name("objc_autoreleasePoolPop")
private func _autoreleasePoolPop(_ pool: UnsafeMutableRawPointer)

/// The objects which the Objective-C code autoreleases while `body` runs are released when it returns (a program
/// which has no run loop never drains the pool of its thread otherwise).
public func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result {
    let pool = _autoreleasePoolPush()
    defer { _autoreleasePoolPop(pool) }
    return try body()
}

public struct Selector: Equatable, Hashable {
    var ptr: OpaquePointer

    public init(_ name: String) {
        self = name.withCString { sel_registerName($0)! }
    }
}
