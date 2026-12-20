/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSPASTEBOARD_H
#define APEKITTEN_APPKIT_NSPASTEBOARD_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NSString *NSPasteboardType NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSPasteboard.PasteboardType);
typedef NSString *NSPasteboardName NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSPasteboard.Name);

extern NSPasteboardType const NSPasteboardTypeString;
extern NSPasteboardType const NSPasteboardTypeFileURL;
extern NSPasteboardName const NSPasteboardNameGeneral;
extern NSPasteboardName const NSPasteboardNameDrag;

@class NSPasteboard;

@protocol NSPasteboardWriting <NSObject>
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard;
- (nullable id)pasteboardPropertyListForType:(NSPasteboardType)type;
@end

typedef NS_OPTIONS(NSUInteger, NSPasteboardReadingOptions) {
    NSPasteboardReadingAsData NS_SWIFT_NAME(asData) = 0,
    NSPasteboardReadingAsString = 1 << 0,
    NSPasteboardReadingAsPropertyList = 1 << 1,
    NSPasteboardReadingAsKeyedArchive = 1 << 2
} NS_SWIFT_NAME(NSPasteboard.ReadingOptions);

typedef NS_ENUM(NSInteger, NSDraggingContext) {
    NSDraggingContextOutsideApplication = 0,
    NSDraggingContextWithinApplication = 1
};

@protocol NSPasteboardReading <NSObject>
+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)pasteboard;
@optional
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard;
- (nullable instancetype)initWithPasteboardPropertyList:(id)propertyList ofType:(NSPasteboardType)type;
@end

/* Strings and URLs can be written to a pasteboard (the methods are in NSPasteboard.m) */
@interface NSString (NSPasteboardSupport) <NSPasteboardWriting, NSPasteboardReading>
@end
@interface NSURL (NSPasteboardSupport) <NSPasteboardWriting, NSPasteboardReading>
@end

typedef NS_OPTIONS(NSUInteger, NSDragOperation) {
    NSDragOperationNone    = 0,
    NSDragOperationCopy    = 1,
    NSDragOperationLink    = 2,
    NSDragOperationGeneric = 4,
    NSDragOperationPrivate = 8,
    NSDragOperationMove    = 16,
    NSDragOperationDelete  = 32,
    NSDragOperationEvery   = NSUIntegerMax
};

@protocol NSDraggingInfo <NSObject>
- (NSPasteboard *)draggingPasteboard;
- (NSPoint)draggingLocation;
- (NSDragOperation)draggingSourceOperationMask;
- (nullable id)draggingSource;
@end

@interface NSDraggingItem : NSObject
@property (nonatomic, readonly, strong) id<NSPasteboardWriting> item;
@property (nonatomic, assign) NSRect draggingFrame;
/* The contents given to -setDraggingFrame:contents: (an NSImage: the drag image). ApeKitten extension. */
@property (nonatomic, readonly, strong) id draggingContents;
- (instancetype)initWithPasteboardWriter:(id<NSPasteboardWriting>)pasteboardWriter NS_DESIGNATED_INITIALIZER;
- (void)setDraggingFrame:(NSRect)frame contents:(nullable id)contents;
@end

@interface NSDraggingSession : NSObject <NSDraggingInfo>
@property (nonatomic, readonly, strong) NSPasteboard *draggingPasteboard;
@property (nonatomic, assign) NSPoint draggingLocation;
@property (nonatomic, assign) NSDragOperation draggingSourceOperationMask;
@property (nonatomic, assign) NSInteger draggingFormation;
@property (nonatomic, assign) BOOL animatesToStartingPositionsOnCancelOrFail;
@property (nonatomic, weak) id draggingSource;
@end

@protocol NSDraggingSource <NSObject>
- (NSDragOperation)draggingSession:(NSDraggingSession *)session
sourceOperationMaskForDraggingContext:(NSDraggingContext)context;
@optional
- (void)draggingSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)screenPoint;
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation;
@end

@protocol NSDraggingDestination <NSObject>
@optional
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender;
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender;
- (void)draggingExited:(nullable id<NSDraggingInfo>)sender;
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender NS_SWIFT_NAME(prepareForDragOperation(_:));
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender;
- (void)concludeDragOperation:(nullable id<NSDraggingInfo>)sender;
- (void)draggingEnded:(id<NSDraggingInfo>)sender;
- (BOOL)wantsPeriodicDraggingUpdates;
@end

@interface NSPasteboard : NSObject

@property (readonly, copy) NSPasteboardName name;
@property (nullable, readonly, copy) NSArray<NSPasteboardType> *types;
@property (nullable, readonly, copy) NSArray *pasteboardItems;
@property (readonly) NSInteger changeCount;

+(NSPasteboard *)generalPasteboard;
+ (NSPasteboard *)pasteboardWithName:(NSPasteboardName)name;

- (NSInteger)clearContents;
- (NSInteger)declareTypes:(NSArray<NSPasteboardType> *)newTypes owner:(nullable id)newOwner;
- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)dataType;
- (nullable NSString *)stringForType:(NSPasteboardType)dataType;
- (BOOL)setData:(nullable NSData *)data forType:(NSPasteboardType)dataType;
- (nullable NSData *)dataForType:(NSPasteboardType)dataType;
- (nullable id)propertyListForType:(NSPasteboardType)dataType;
- (BOOL)writeObjects:(NSArray<id<NSPasteboardWriting>> *)objects;
- (nullable NSArray *)readObjectsForClasses:(NSArray<Class> *)classArray options:(nullable NSDictionary *)options;
- (BOOL)canReadItemWithDataConformingToTypes:(NSArray<NSString *> *)types NS_SWIFT_NAME(canReadItem(withDataConformingToTypes:));

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSPASTEBOARD_H */
