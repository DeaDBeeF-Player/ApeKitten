/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSSERVICES_H
#define APEKITTEN_FOUNDATION_NSSERVICES_H

#import <Foundation/NSObject.h>
#import <Foundation/NSString.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSData.h>
#import <Foundation/NSError.h>
#import <Foundation/NSURL.h>

NS_ASSUME_NONNULL_BEGIN

NS_SWIFT_NAME(FileManager)
@interface NSFileManager : NSObject
+ (NSFileManager *)defaultManager;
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
- (BOOL)removeItemAtPath:(NSString *)path error:(NSError **)error;
@end

NS_SWIFT_NAME(Bundle)
@interface NSBundle : NSObject
+ (NSBundle *)mainBundle;
@property (readonly, copy) NSString *bundlePath;
@property (nullable, readonly, copy) NSString *resourcePath;
@property (nullable, readonly, copy) NSURL *resourceURL;
- (nullable NSString *)pathForResource:(nullable NSString *)name ofType:(nullable NSString *)ext NS_SWIFT_NAME(path(forResource:ofType:));
- (nullable NSURL *)URLForResource:(nullable NSString *)name withExtension:(nullable NSString *)ext NS_SWIFT_NAME(url(forResource:withExtension:));
- (nullable id)objectForInfoDictionaryKey:(NSString *)key NS_SWIFT_NAME(object(forInfoDictionaryKey:));
/* Directories searched for resources, after the directory of the program. A program has no bundle on Linux, so it
   says where its installed resources are; $APEKITTEN_RESOURCE_PATH (colon separated) adds more, for development. */
+ (void)addResourceDirectory:(NSString *)path;
- (NSString *)localizedStringForKey:(NSString *)key value:(nullable NSString *)value table:(nullable NSString *)tableName;
@end

#define NSLocalizedString(key, comment) [[NSBundle mainBundle] localizedStringForKey:(key) value:@"" table:nil]

NS_SWIFT_NAME(UserDefaults)
@interface NSUserDefaults : NSObject
+ (NSUserDefaults *)standardUserDefaults;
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

NS_SWIFT_NAME(UndoManager)
@interface NSUndoManager : NSObject
@property (readonly) BOOL canUndo;
@property (readonly) BOOL canRedo;
@property (readonly, getter=isUndoing) BOOL undoing;
@property (readonly, getter=isRedoing) BOOL redoing;
@property (readonly, copy) NSString *undoActionName;
@property (readonly, copy) NSString *redoActionName;
- (void)registerUndoWithTarget:(id)target selector:(SEL)selector object:(nullable id)anObject;
- (void)registerUndoWithTarget:(id)target handler:(void (^)(id target))undoHandler NS_SWIFT_NAME(__registerUndoWithTarget(_:handler:)) NS_REFINED_FOR_SWIFT;
- (void)undo;
- (void)redo;
- (void)removeAllActions;
- (void)setActionName:(NSString *)actionName;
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

@interface NSParagraphStyle : NSObject
@property (nonatomic, assign) NSTextAlignment alignment;
@property (nonatomic, assign) NSUInteger lineBreakMode;
+ (NSParagraphStyle *)defaultParagraphStyle;
@end

@interface NSMutableParagraphStyle : NSParagraphStyle
@end

@interface NSAttributedString : NSObject
@property (readonly, copy) NSString *string;
/* Not Apple's: the attributes of the first character, or those given to a string which is empty */
@property (readonly, copy) NSDictionary *attributes;
@property (readonly) NSUInteger length;
- (instancetype)initWithString:(NSString *)str;
- (instancetype)initWithString:(NSString *)str attributes:(nullable NSDictionary *)attrs;
- (NSDictionary<NSString *, id> *)attributesAtIndex:(NSUInteger)location effectiveRange:(nullable NSRangePointer)range;
@end

@interface NSMutableAttributedString : NSAttributedString
- (void)appendAttributedString:(NSAttributedString *)attrString;
- (void)setAttributedString:(NSAttributedString *)attrString;
- (void)addAttribute:(NSString *)name value:(id)value range:(NSRange)range;
- (void)addAttributes:(NSDictionary<NSString *, id> *)attrs range:(NSRange)range;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSSERVICES_H */
