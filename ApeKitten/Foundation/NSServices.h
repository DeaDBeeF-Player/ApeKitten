/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSSERVICES_H
#define APEKITTEN_FOUNDATION_NSSERVICES_H

#import <Foundation/NSObject.h>
#import <Foundation/NSGeometry.h>
#import <Foundation/NSString.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSData.h>
#import <Foundation/NSError.h>
#import <Foundation/NSURL.h>

NS_ASSUME_NONNULL_BEGIN

/* The errors are those of macOS: an NSCocoaErrorDomain code (NSFileNoSuchFileError, NSFileWriteFileExistsError,
   NSFileReadNoSuchFileError...) with the path (NSFilePathErrorKey), its file URL (NSURLErrorKey) and the errno
   value of the system as an NSPOSIXErrorDomain error (NSUnderlyingErrorKey). createDirectoryAtPath: fails for a
   directory which is there already (NSFileWriteFileExistsError) unless createIntermediates is YES, and
   for a file there always. */
NS_SWIFT_NAME(FileManager)
@interface NSFileManager : NSObject
@property (class, readonly, strong) NSFileManager *defaultManager;
- (BOOL)fileExistsAtPath:(NSString *)path;
- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(nullable BOOL *)isDirectory;
- (nullable NSArray<NSString *> *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)createDirectoryAtPath:(NSString *)path
  withIntermediateDirectories:(BOOL)createIntermediates
                   attributes:(nullable NSDictionary *)attributes
                        error:(NSError **)error;
- (BOOL)createDirectoryAtURL:(NSURL *)url
 withIntermediateDirectories:(BOOL)createIntermediates
                  attributes:(nullable NSDictionary *)attributes
                       error:(NSError **)error;
- (nullable NSArray<NSURL *> *)contentsOfDirectoryAtURL:(NSURL *)url
                    includingPropertiesForKeys:(nullable NSArray *)keys
                                       options:(NSUInteger)mask
                                         error:(NSError **)error;
/* A directory with all it holds; a symbolic link itself, not what it leads to */
- (BOOL)removeItemAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)removeItemAtURL:(NSURL *)URL error:(NSError **)error;
@end

NS_SWIFT_NAME(Bundle)
@interface NSBundle : NSObject
@property (class, readonly, strong) NSBundle *mainBundle;
@property (readonly, copy) NSString *bundlePath;
@property (nullable, readonly, copy) NSString *resourcePath;
@property (nullable, readonly, copy) NSURL *resourceURL;
- (nullable NSString *)pathForResource:(nullable NSString *)name ofType:(nullable NSString *)ext NS_SWIFT_NAME(path(forResource:ofType:));
- (nullable NSURL *)URLForResource:(nullable NSString *)name withExtension:(nullable NSString *)ext NS_SWIFT_NAME(url(forResource:withExtension:));
/* APEKITTEN STUB: always nil, a program has no Info.plist here */
- (nullable id)objectForInfoDictionaryKey:(NSString *)key NS_SWIFT_NAME(object(forInfoDictionaryKey:));
/* Directories searched for resources, after the directory of the program. A program has no bundle on Linux, so it
   says where its installed resources are; $APEKITTEN_RESOURCE_PATH (colon separated) adds more, for development. */
+ (void)addResourceDirectory:(NSString *)path;
- (NSString *)localizedStringForKey:(NSString *)key value:(nullable NSString *)value table:(nullable NSString *)tableName;
@end

/* APEKITTEN EXTENSION: the language of the texts which ApeKitten itself shows (the titles of the file dialogs, "Search",
   "Hide Toolbar", "Undo"). A program has no bundle which tells its languages, so a translated program says which one it
   is in: "de", "pt_BR". Until then, and with nil, the texts are English, as those of AppKit are in a program without
   translations. Call it on the main thread before the user interface is made: a text which is there already does not
   change. NO: there is no translation to this language, the texts are English.
   On Windows the language, with a translation here or without one, also gives NSApplication.userInterfaceLayoutDirection. */
@interface NSBundle (CRLocalization)
+ (BOOL)crUseLanguage:(nullable NSString *)language;
@end

#define NSLocalizedString(key, comment) [[NSBundle mainBundle] localizedStringForKey:(key) value:@"" table:nil]

/* The values are kept in "apekitten/<suite name>.json" ("defaults.json" for the standard ones, which all programs share)
   in the user's configuration directory. As on macOS a change is saved by itself: shortly after it, and when the program
   ends (-[NSApplication run] returns, main returns or exit() is called; not after a crash or _exit()). All objects of a
   suite in the process share their values, and what was registered is seen in every suite. Any thread may use an object.
   A value is copied when it is set. Saved are strings, numbers, and arrays and dictionaries of them; any other value is
   kept until the program ends (macOS saves dates and data too, and raises for the rest). */
NS_SWIFT_NAME(UserDefaults)
@interface NSUserDefaults : NSObject
@property (class, readonly, strong) NSUserDefaults *standardUserDefaults;
- (nullable instancetype)initWithSuiteName:(nullable NSString *)suitename NS_DESIGNATED_INITIALIZER;
- (void)registerDefaults:(NSDictionary *)registrationDictionary NS_SWIFT_NAME(register(defaults:));
- (nullable id)objectForKey:(NSString *)defaultName;
- (void)setObject:(nullable id)value forKey:(NSString *)defaultName NS_SWIFT_NAME(set(_:forKey:));
- (void)removeObjectForKey:(NSString *)defaultName;
- (nullable NSString *)stringForKey:(NSString *)defaultName;
- (nullable NSArray *)arrayForKey:(NSString *)defaultName;
- (nullable NSDictionary *)dictionaryForKey:(NSString *)defaultName;
- (NSInteger)integerForKey:(NSString *)defaultName;
- (void)setInteger:(NSInteger)value forKey:(NSString *)defaultName NS_SWIFT_NAME(set(_:forKey:));
- (BOOL)boolForKey:(NSString *)defaultName;
- (void)setBool:(BOOL)value forKey:(NSString *)defaultName NS_SWIFT_NAME(set(_:forKey:));
- (float)floatForKey:(NSString *)defaultName;
- (void)setFloat:(float)value forKey:(NSString *)defaultName NS_SWIFT_NAME(set(_:forKey:));
- (double)doubleForKey:(NSString *)defaultName;
- (void)setDouble:(double)value forKey:(NSString *)defaultName NS_SWIFT_NAME(set(_:forKey:));
/* Saves now, and reads what others saved meanwhile; NO when the file cannot be written (the changes stay, and are tried
   again with the next one). There is no need to call it at the end of a program. */
- (BOOL)synchronize;
@end

typedef NS_OPTIONS(NSUInteger, NSJSONWritingOptions) {
    NSJSONWritingPrettyPrinted = 1 << 0,
    NSJSONWritingSortedKeys = 1 << 1
} NS_SWIFT_NAME(JSONSerialization.WritingOptions);

/* Apple's is NS_OPTIONS(NSUInteger, NSJSONReadingOptions) with constants; ApeKitten declares none, and an enum needs
   one. */
typedef NSUInteger NSJSONReadingOptions;

NS_SWIFT_NAME(JSONSerialization)
@interface NSJSONSerialization : NSObject
+ (nullable NSData *)dataWithJSONObject:(id)obj options:(NSJSONWritingOptions)opt error:(NSError **)error;
+ (nullable id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError **)error;
@end

/* Registrations are collected into groups, as in AppKit. With groupsByEvent (the default) a registration outside of a
   group opens one, and it ends when the run loop comes back (the next pass of the main queue): all the registrations
   of one event are one undo step. Differences: -prepareWithInvocationTarget: (there is no message forwarding), the
   undo notifications and the exceptions AppKit raises for a wrong sequence of calls (ApeKitten has no exceptions: the
   call is ignored and a line goes to stderr). */
NS_SWIFT_NAME(UndoManager)
@interface NSUndoManager : NSObject
@property (readonly) BOOL canUndo;
@property (readonly) BOOL canRedo;
@property (readonly, getter=isUndoing) BOOL undoing;
@property (readonly, getter=isRedoing) BOOL redoing;
@property (readonly, copy) NSString *undoActionName;
@property (readonly, copy) NSString *redoActionName;
/* "Undo" or "Undo <action name>", "Redo" or "Redo <action name>" */
@property (readonly, copy) NSString *undoMenuItemTitle;
@property (readonly, copy) NSString *redoMenuItemTitle;
/* The number of groups begun and not ended */
@property (readonly) NSInteger groupingLevel;
/* YES (default): a registration outside of a group opens one, which ends at the end of the run loop pass */
@property (nonatomic, assign) BOOL groupsByEvent;
/* The most undo steps kept, the oldest are dropped; 0 (default): no limit */
@property (nonatomic, assign) NSUInteger levelsOfUndo;
@property (readonly, getter=isUndoRegistrationEnabled) BOOL undoRegistrationEnabled;
@property (readonly) BOOL undoActionIsDiscardable;
@property (readonly) BOOL redoActionIsDiscardable;
- (void)registerUndoWithTarget:(id)target selector:(SEL)selector object:(nullable id)anObject;
- (void)registerUndoWithTarget:(id)target handler:(void (^)(id target))undoHandler NS_SWIFT_NAME(__registerUndoWithTarget(_:handler:)) NS_REFINED_FOR_SWIFT;
- (void)beginUndoGrouping;
- (void)endUndoGrouping;
- (void)enableUndoRegistration;
- (void)disableUndoRegistration;
- (void)undo;
- (void)redo;
/* Ends the open group (when there is exactly one), then undoes the last group */
- (void)undoNestedGroup;
- (void)removeAllActions;
- (void)removeAllActionsWithTarget:(id)target;
/* Names the group being built (the open one, which an unnamed registration also joins): before or after the
   registration. While undoing it names the redo step, while redoing the undo step. */
- (void)setActionName:(NSString *)actionName;
/* The group being built is not an edit worth a "modified" mark */
- (void)setActionIsDiscardable:(BOOL)discardable;
- (NSString *)undoMenuTitleForUndoActionName:(NSString *)actionName;
- (NSString *)redoMenuTitleForUndoActionName:(NSString *)actionName;
@end

typedef NS_ENUM(NSInteger, NSTextAlignment) {
    NSTextAlignmentLeft = 0,
    NSTextAlignmentRight = 1,
    NSTextAlignmentCenter = 2,
    NSTextAlignmentJustified = 3,
    NSTextAlignmentNatural = 4
};

extern NSString *const NSFontAttributeName NS_SWIFT_NAME(font);
extern NSString *const NSForegroundColorAttributeName NS_SWIFT_NAME(foregroundColor);
extern NSString *const NSParagraphStyleAttributeName NS_SWIFT_NAME(paragraphStyle);
extern NSString *const NSBackgroundColorAttributeName NS_SWIFT_NAME(backgroundColor);
extern NSString *const NSUnderlineStyleAttributeName NS_SWIFT_NAME(underlineStyle);
extern NSString *const NSStrikethroughStyleAttributeName NS_SWIFT_NAME(strikethroughStyle);
extern NSString *const NSLinkAttributeName NS_SWIFT_NAME(link);
extern NSString *const NSKernAttributeName NS_SWIFT_NAME(kern);
extern NSString *const NSBaselineOffsetAttributeName NS_SWIFT_NAME(baselineOffset);
extern NSString *const NSObliquenessAttributeName NS_SWIFT_NAME(obliqueness);
/* Only the key: there is no NSShadow class, a value is stored and returned as it is */
extern NSString *const NSShadowAttributeName NS_SWIFT_NAME(shadow);

/* The values of NSUnderlineStyleAttributeName and NSStrikethroughStyleAttributeName (NSNumber, the style | pattern | by-word) */
typedef NS_OPTIONS(NSInteger, NSUnderlineStyle) {
    NSUnderlineStyleNone = 0x00,
    NSUnderlineStyleSingle NS_SWIFT_NAME(single) = 0x01,
    NSUnderlineStyleThick NS_SWIFT_NAME(thick) = 0x02,
    NSUnderlineStyleDouble NS_SWIFT_NAME(double) = 0x09,
    NSUnderlinePatternSolid = 0x0000,
    NSUnderlinePatternDot = 0x0100,
    NSUnderlinePatternDash = 0x0200,
    NSUnderlinePatternDashDot = 0x0300,
    NSUnderlinePatternDashDotDot = 0x0400,
    NSUnderlineByWord = 0x8000
};

typedef NS_OPTIONS(NSUInteger, NSAttributedStringEnumerationOptions) {
    NSAttributedStringEnumerationReverse = (1UL << 1),
    NSAttributedStringEnumerationLongestEffectiveRangeNotRequired = (1UL << 20)
} NS_SWIFT_NAME(NSAttributedString.EnumerationOptions);

/* Properties are readwrite on NSParagraphStyle too (Apple: readonly there): code written for AppKit only sets them
   on an NSMutableParagraphStyle, so the superset compiles the same. copy gives an immutable copy, mutableCopy a
   mutable one; isEqual: compares every property. */
@interface NSParagraphStyle : NSObject <NSCopying, NSMutableCopying>
@property (nonatomic, assign) NSTextAlignment alignment;
@property (nonatomic, assign) NSUInteger lineBreakMode;
@property (nonatomic, assign) CGFloat lineSpacing;
@property (nonatomic, assign) CGFloat paragraphSpacing;
@property (nonatomic, assign) CGFloat firstLineHeadIndent;
@property (nonatomic, assign) CGFloat headIndent;
@property (nonatomic, assign) CGFloat tailIndent;
@property (nonatomic, assign) CGFloat lineHeightMultiple;
@property (nonatomic, assign) CGFloat minimumLineHeight;
@property (nonatomic, assign) CGFloat maximumLineHeight;
@property (class, readonly, copy) NSParagraphStyle *defaultParagraphStyle;
@end

@interface NSMutableParagraphStyle : NSParagraphStyle
@end

/*
 * Cross-platform: the same code on Linux (GTK 3/4) and Windows, no backend calls. All indexes and ranges are in
 * UTF-16 units, like NSString's (an emoji is 2).
 *
 * Storage: the text, and the runs (a start and an attributes dictionary each) in two C arrays; the runs cover the text,
 * and neighbours with equal attributes (isEqual:) are always merged, so a run is also the longest effective range.
 * Lookup by location is a binary search; an edit costs a search plus a move of the runs behind it. An immutable
 * instance has no state which changes after init (no caches), so it may be read from several threads at once; a
 * mutable one is not thread safe (like Apple's).
 *
 * Out of range (Apple raises NSRangeException): a range is clamped to the string and an edit with a range which
 * starts behind the end is ignored; attributesAtIndex: at or after the end returns an empty dictionary and the
 * effective range {NSNotFound, 0} (for the empty string at 0: {0, 0}); the other query methods do the same.
 */
@interface NSAttributedString : NSObject <NSCopying, NSMutableCopying>
@property (readonly, copy) NSString *string;
/* Not Apple's: the attributes of the first character, or those given to a string which is empty */
@property (readonly, copy) NSDictionary *attributes;
@property (readonly) NSUInteger length;
- (instancetype)initWithString:(NSString *)str;
- (instancetype)initWithString:(NSString *)str attributes:(nullable NSDictionary<NSString *, id> *)attrs;
- (instancetype)initWithAttributedString:(NSAttributedString *)attrStr;
- (NSDictionary<NSString *, id> *)attributesAtIndex:(NSUInteger)location effectiveRange:(nullable NSRangePointer)range;
- (NSDictionary<NSString *, id> *)attributesAtIndex:(NSUInteger)location longestEffectiveRange:(nullable NSRangePointer)range inRange:(NSRange)rangeLimit;
- (nullable id)attribute:(NSString *)attrName atIndex:(NSUInteger)location effectiveRange:(nullable NSRangePointer)range;
- (nullable id)attribute:(NSString *)attrName atIndex:(NSUInteger)location longestEffectiveRange:(nullable NSRangePointer)range inRange:(NSRange)rangeLimit;
- (NSAttributedString *)attributedSubstringFromRange:(NSRange)range;
- (void)enumerateAttributesInRange:(NSRange)enumerationRange options:(NSAttributedStringEnumerationOptions)opts usingBlock:(void (^)(NSDictionary<NSString *, id> *attrs, NSRange range, BOOL *stop))block;
- (void)enumerateAttribute:(NSString *)attrName inRange:(NSRange)enumerationRange options:(NSAttributedStringEnumerationOptions)opts usingBlock:(void (^)(id _Nullable value, NSRange range, BOOL *stop))block;
- (BOOL)isEqualToAttributedString:(NSAttributedString *)other;
@end

@interface NSMutableAttributedString : NSAttributedString
/* The text of the receiver, live: changing it changes the receiver (the attributes follow replaceCharactersInRange:withString:) */
@property (readonly, retain) NSMutableString *mutableString;
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)str;
- (void)replaceCharactersInRange:(NSRange)range withAttributedString:(NSAttributedString *)attrString;
- (void)insertAttributedString:(NSAttributedString *)attrString atIndex:(NSUInteger)loc;
- (void)deleteCharactersInRange:(NSRange)range;
- (void)appendAttributedString:(NSAttributedString *)attrString;
- (void)setAttributedString:(NSAttributedString *)attrString;
- (void)setAttributes:(nullable NSDictionary<NSString *, id> *)attrs range:(NSRange)range;
- (void)addAttribute:(NSString *)name value:(id)value range:(NSRange)range;
- (void)addAttributes:(NSDictionary<NSString *, id> *)attrs range:(NSRange)range;
- (void)removeAttribute:(NSString *)name range:(NSRange)range;
- (void)beginEditing;
- (void)endEditing;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSSERVICES_H */
