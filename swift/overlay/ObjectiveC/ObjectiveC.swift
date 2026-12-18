// Copyright (C) 2026 Oleksiy Yakovenko
// Licensed under the MIT license, see the LICENSE file in the root of this repository.

// The Swift compiler builds the value of `#selector(...)` as a `Selector` of the module ObjectiveC: a struct with one
// pointer, which is the SEL (runtime/swift_interop.c turns the names in the section objc_selrefs into SELs).
public struct Selector: Equatable, Hashable {
    var ptr: OpaquePointer

    public init(_ name: String) {
        self = name.withCString { sel_registerName($0)! }
    }
}
