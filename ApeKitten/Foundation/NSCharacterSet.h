/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSCHARACTERSET_H
#define APEKITTEN_FOUNDATION_NSCHARACTERSET_H

#import <Foundation/NSObject.h>

NS_ASSUME_NONNULL_BEGIN

@class NSString;

typedef uint32_t UTF32Char;

/*
 * A set of Unicode code points (0 ... 0x10FFFF), kept as sorted ranges. `characterIsMember:` takes a UTF-16 unit (a
 * surrogate is a member only when the set holds that code point itself), `longCharacterIsMember:` a code point.
 *
 * The standard sets have the members of macOS: their tables were probed on macOS (Unicode 15/16 data), they are not
 * computed from the Unicode data of this library. Not provided: illegalCharacterSet, decomposableCharacterSet, the URL
 * sets, bitmap representations, and the sets from files. Instances are immutable, so `copy` is the object itself; the
 * sets of the class methods are shared (macOS answers the same object too).
 */
@interface NSCharacterSet : NSObject

@property (class, readonly, copy) NSCharacterSet *controlCharacterSet NS_SWIFT_NAME(controlCharacters);
/* Zs and tab; not the line breaks */
@property (class, readonly, copy) NSCharacterSet *whitespaceCharacterSet NS_SWIFT_NAME(whitespaces);
/* with U+000A-U+000D, U+0085, U+2028, U+2029 */
@property (class, readonly, copy) NSCharacterSet *whitespaceAndNewlineCharacterSet NS_SWIFT_NAME(whitespacesAndNewlines);
@property (class, readonly, copy) NSCharacterSet *decimalDigitCharacterSet NS_SWIFT_NAME(decimalDigits);
/* letters and marks */
@property (class, readonly, copy) NSCharacterSet *letterCharacterSet NS_SWIFT_NAME(letters);
@property (class, readonly, copy) NSCharacterSet *lowercaseLetterCharacterSet NS_SWIFT_NAME(lowercaseLetters);
@property (class, readonly, copy) NSCharacterSet *uppercaseLetterCharacterSet NS_SWIFT_NAME(uppercaseLetters);
/* the marks */
@property (class, readonly, copy) NSCharacterSet *nonBaseCharacterSet NS_SWIFT_NAME(nonBaseCharacters);
@property (class, readonly, copy) NSCharacterSet *alphanumericCharacterSet NS_SWIFT_NAME(alphanumerics);
@property (class, readonly, copy) NSCharacterSet *punctuationCharacterSet NS_SWIFT_NAME(punctuationCharacters);
@property (class, readonly, copy) NSCharacterSet *capitalizedLetterCharacterSet NS_SWIFT_NAME(capitalizedLetters);
@property (class, readonly, copy) NSCharacterSet *symbolCharacterSet NS_SWIFT_NAME(symbols);
/* U+000A-U+000D, U+0085, U+2028, U+2029 */
@property (class, readonly, copy) NSCharacterSet *newlineCharacterSet NS_SWIFT_NAME(newlines);
/* The code points of the range (NSMakeRange(first, count)); an empty set for an empty range */
+ (NSCharacterSet *)characterSetWithRange:(NSRange)aRange;
+ (NSCharacterSet *)characterSetWithCharactersInString:(NSString *)aString;

- (BOOL)characterIsMember:(unichar)aCharacter;
- (BOOL)longCharacterIsMember:(UTF32Char)theLongChar;
/* Has the set a member in the plane (0 ... 16)? */
- (BOOL)hasMemberInPlane:(uint8_t)thePlane;
- (BOOL)isSupersetOfSet:(NSCharacterSet *)theOtherSet;
@property (readonly, copy) NSCharacterSet *invertedSet;
/* The set itself when it is not mutable, else an immutable copy */
- (id)copy;
/* An NSMutableCharacterSet with the same members */
- (id)mutableCopy;

@end

@interface NSMutableCharacterSet : NSCharacterSet

+ (NSMutableCharacterSet *)characterSetWithRange:(NSRange)aRange;
+ (NSMutableCharacterSet *)characterSetWithCharactersInString:(NSString *)aString;
+ (NSMutableCharacterSet *)whitespaceCharacterSet;
+ (NSMutableCharacterSet *)whitespaceAndNewlineCharacterSet;

- (void)addCharactersInRange:(NSRange)aRange;
- (void)removeCharactersInRange:(NSRange)aRange;
- (void)addCharactersInString:(NSString *)aString;
- (void)removeCharactersInString:(NSString *)aString;
- (void)formUnionWithCharacterSet:(NSCharacterSet *)otherSet;
- (void)formIntersectionWithCharacterSet:(NSCharacterSet *)otherSet;
/* Members become non members and the other way round */
- (void)invert;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSCHARACTERSET_H */
