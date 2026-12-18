// Copyright (C) 2026 Oleksiy Yakovenko
// Licensed under the MIT license, see the LICENSE file in the root of this repository.

// A Swift subclass of an Objective-C class of ApeKitten (needs RUNTIME=apple, see swift/README.md): methods, an
// override which Objective-C code calls, super, stored properties and deinit, with the objects counted by both sides.
import Foundation
import ObjectiveC

var deinitCount = 0
var copyCount = 0

// The object which a Greeter holds: counts its own deinit as 100
final class Token: NSObject {
    deinit { deinitCount += 100 }
}

final class Greeter: NSObject {
    // stored properties: a value and a strong reference to an object
    var counter = 5
    var token: Token?

    @objc func greeting() -> Int {
        counter += 1
        return 42
    }

    // overrides which Objective-C code of ApeKitten calls
    override func description() -> NSString! {
        let base = super.description()!   // objc_msgSendSuper2
        let text = "Greeter(counter \(counter)) over ".withCString { NSString(utf8String: $0)! }
        return text.appending(base)
    }

    override func hash() -> UInt {
        7777
    }

    // `id` is imported as `Any?`, which the compiler cannot bridge in an override: the same selector under another
    // name, with `AnyObject?`
    @objc(isEqual:) func isEqualToObject(_ object: AnyObject?) -> Bool {
        object is Greeter
    }

    override func copy() -> Any {
        copyCount += 1
        return self
    }

    deinit {
        deinitCount += 1
    }
}

func string(_ s: NSString) -> String {
    String(cString: s.utf8String)
}

func nsstring(_ s: String) -> NSString {
    s.withCString { NSString(utf8String: $0)! }
}

// 1. a method, called by Swift, by the Objective-C runtime (the IMP of the class), and checked with respondsToSelector
let g = Greeter()!
print("greeting:", g.greeting(), g.responds(to: #selector(Greeter.greeting)))
typealias IntMethod = @convention(c) (AnyObject, OpaquePointer) -> Int
let selector = unsafeBitCast(#selector(Greeter.greeting), to: OpaquePointer.self)
let imp = unsafeBitCast(class_getMethodImplementation(object_getClass(g), #selector(Greeter.greeting)), to: IntMethod.self)
print("greeting through the runtime:", imp(g, selector))
print("counter:", g.counter)
print("class:", String(cString: class_getName(object_getClass(g))),
      "superclass:", String(cString: class_getName(class_getSuperclass(object_getClass(g)))))

// 2. a stored property which holds an object
g.token = Token()
print("token set:", g.token != nil)

// 3. overrides which Objective-C code calls: description (NSArray joins the descriptions of its elements, super is
// NSObject's), isEqual: (containsObject:), copy (initWithArray:copyItems:)
let array = NSArray(object: g)!
let joined = string(array.componentsJoined(by: nsstring(", "))!)
print("description:", joined.hasPrefix("Greeter(counter 7) over <_TtC4main7Greeter: 0x"))
let other = Greeter()!
print("isEqual: from Objective-C:", array.contains(other), "hash:", g.hash())
let copies = NSArray(array: array, copyItems: true)
print("copy from Objective-C:", copyCount, copies?.count ?? -1)

// 4. deinit: a Swift scope, an Objective-C container (the last reference is released by the Objective-C code)
autoreleasepool {
    let local = Greeter()!
    local.token = Token()
    _ = local.greeting()
}
print("deinit count after the Swift scope:", deinitCount)

autoreleasepool {
    let list = NSMutableArray()!
    list.add(Greeter()!)
    list.add(Greeter()!)
    print("in the array:", list.count)
}
print("deinit count after the array:", deinitCount)

// 5. what the Swift runtime does with such a class: generics, protocol conformances, casts, a Swift class without an
// Objective-C ancestor next to it
protocol Speaker { func speak() -> Int }
final class Talker: NSObject, Speaker {
    func speak() -> Int { 9 }
}
final class Plain {   // a native Swift class, counted by the Swift runtime
    var value = 3
    deinit { deinitCount += 10000 }
}

autoreleasepool {
    var talkers: [Talker] = []
    talkers.append(Talker()!)
    talkers.append(Talker()!)
    let copy = talkers
    talkers.removeAll()
    let value: Any = copy[0]
    print("array:", copy.count, "conforms to Speaker:", (value as? Speaker)?.speak() ?? -1, "is Talker:", value is Talker)
    print("type:", type(of: copy[0]), "cast to Greeter:", (value as? Greeter) == nil)
    let plain = Plain()
    let closure = { plain.value + copy.count }
    print("native Swift class:", closure())
    // handed to Objective-C code and back: counted by swift_retain, not in the side table
    let holder = NSArray(object: plain)!
    print("held by an NSArray:", holder.count)
}
print("deinit count at the end:", deinitCount)
