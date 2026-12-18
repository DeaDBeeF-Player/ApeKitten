// Copyright (C) 2026 Oleksiy Yakovenko
// Licensed under the MIT license, see the LICENSE file in the root of this repository.

import Foundation
import ObjectiveC

// #selector, and a message sent with a selector which Swift created
let text = "hello".withCString { NSString(utf8String: $0)! }
let hasPrefix = #selector(NSString.hasPrefix(_:))
print("responds:", text.responds(to: hasPrefix), text.responds(to: Selector("noSuchMethod")))
