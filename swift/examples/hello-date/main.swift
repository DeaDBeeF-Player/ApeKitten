// Copyright (C) 2026 Oleksiy Yakovenko
// Licensed under the MIT license, see the LICENSE file in the root of this repository.

import Foundation

let reference = Date(timeIntervalSinceReferenceDate: 0)
print("Date from swift-foundation:", reference.timeIntervalSince1970)

let greeting = "hello from ApeKitten".withCString { NSString(utf8String: $0)! }
print("NSString from ApeKitten Foundation:", String(cString: greeting.uppercased.utf8String!), greeting.length)
