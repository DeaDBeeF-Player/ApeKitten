/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSPASTEBOARD_H
#define APEKITTEN_APPKIT_NSPASTEBOARD_H

#import <Foundation/Foundation.h>

typedef NSString *NSPasteboardType;
typedef NSString *NSPasteboardName;

extern NSPasteboardType const NSPasteboardTypeString;
extern NSPasteboardType const NSPasteboardTypeFileURL;
extern NSPasteboardName const NSPasteboardNameGeneral;
extern NSPasteboardName const NSPasteboardNameDrag;

@class NSPasteboard;

@protocol NSPasteboardWriting <NSObject>
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard;
- (id)pasteboardPropertyListForType:(NSPasteboardType)type;
@end

typedef NS_OPTIONS(NSUInteger, NSPasteboardReadingOptions) {
    NSPasteboardReadingAsData = 0,
    NSPasteboardReadingAsString = 1 << 0,
    NSPasteboardReadingAsPropertyList = 1 << 1,
    NSPasteboardReadingAsKeyedArchive = 1 << 2
};

typedef NS_ENUM(NSInteger, NSDraggingContext) {
    NSDraggingContextOutsideApplication = 0,
    NSDraggingContextWithinApplication = 1
};

@protocol NSPasteboardReading <NSObject>
+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)pasteboard;
@optional
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard;
- (instancetype)initWithPasteboardPropertyList:(id)propertyList ofType:(NSPasteboardType)type;
@end

/* Strings and URLs can be written to a pasteboard (the methods are in NSAppKitCore.m) */
@interface NSString (NSPasteboardSupport) <NSPasteboardWriting, NSPasteboardReading>
@end
@interface NSURL (NSPasteboardSupport) <NSPasteboardWriting>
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
- (id)draggingSource;
@end

@interface NSDraggingItem : NSObject
@property (nonatomic, readonly, strong) id<NSPasteboardWriting> item;
@property (nonatomic, assign) NSRect draggingFrame;
/* The contents given to -setDraggingFrame:contents: (an NSImage: the drag image). ApeKitten extension. */
@property (nonatomic, readonly, strong) id draggingContents;
- (instancetype)initWithPasteboardWriter:(id<NSPasteboardWriting>)pasteboardWriter;
- (void)setDraggingFrame:(NSRect)frame contents:(id)contents;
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
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation;
@end

@protocol NSDraggingDestination <NSObject>
@optional
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender;
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender;
- (void)draggingExited:(id<NSDraggingInfo>)sender;
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender;
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender;
- (void)concludeDragOperation:(id<NSDraggingInfo>)sender;
@end

@interface NSPasteboard : NSObject

@property (readonly, copy) NSPasteboardName name;
@property (readonly, copy) NSArray<NSPasteboardType> *types;
@property (readonly, copy) NSArray *pasteboardItems;

+ (NSPasteboard *)generalPasteboard;
+ (NSPasteboard *)pasteboardWithName:(NSPasteboardName)name;

- (NSInteger)clearContents;
- (NSInteger)declareTypes:(NSArray<NSPasteboardType> *)newTypes owner:(id)newOwner;
- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)dataType;
- (NSString *)stringForType:(NSPasteboardType)dataType;
- (BOOL)setData:(NSData *)data forType:(NSPasteboardType)dataType;
- (NSData *)dataForType:(NSPasteboardType)dataType;
- (id)propertyListForType:(NSPasteboardType)dataType;
- (BOOL)writeObjects:(NSArray<id<NSPasteboardWriting>> *)objects;
- (NSArray *)readObjectsForClasses:(NSArray<Class> *)classArray options:(NSDictionary *)options;
- (BOOL)canReadItemWithDataConformingToTypes:(NSArray<NSString *> *)types;

@end

#endif /* APEKITTEN_APPKIT_NSPASTEBOARD_H */
