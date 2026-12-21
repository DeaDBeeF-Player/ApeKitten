/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The pasteboards, on every backend: a program's own class as a keyed archive next to file URLs, what is read back
 * (objects of a class, URLs, the filenames type), the questions about the types, the pasteboard of a class which
 * decodes its data as another class (as a program which keeps a blob does), a private pasteboard apart from the general
 * one, and the text of the general one. Suite "pasteboard" (--suite=pasteboard), also part of the Windows test program.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#ifndef _WIN32
#import "gtk_test_helpers.h"
#endif

static NSString *const kTrackType = @"test.pasteboard.track";
static NSString *const kBlobType = @"test.pasteboard.blob";

@interface PBTrack : NSObject <NSPasteboardReading, NSPasteboardWriting, NSSecureCoding> {
@public
    NSInteger number;
}
@end

@implementation PBTrack
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) number = [coder decodeIntegerForKey:@"number"];
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeInteger:number forKey:@"number"]; }
+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)board { return @[ kTrackType ]; }
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)board {
    return NSPasteboardReadingAsKeyedArchive;
}
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)board { return @[ kTrackType ]; }
- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    return [NSKeyedArchiver archivedDataWithRootObject:self];
}
@end

static PBTrack *track(NSInteger number) {
    PBTrack *t = [[PBTrack alloc] init];
    t->number = number;
    return t;
}

/* A class which saves its items as one blob, and decodes it as "an array" */
@interface PBBlob : NSObject <NSPasteboardReading, NSPasteboardWriting, NSSecureCoding> {
@public
    NSArray *blob;
}
@end

@implementation PBBlob
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) blob = [coder decodeObjectOfClass:NSArray.class forKey:@"Blob"];
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:blob forKey:@"Blob"]; }
+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)board { return @[ kBlobType ]; }
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)board {
    return NSPasteboardReadingAsKeyedArchive;
}
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)board { return @[ kBlobType ]; }
- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    return [NSKeyedArchiver archivedDataWithRootObject:self];
}
@end

/* Objects and files together: all the items come back, each by the class that asks for it */
static void test_pasteboard_objects_and_files(void) {
    [NSApplication sharedApplication];
    NSPasteboard *board = [NSPasteboard pasteboardWithName:@"test.pasteboard.objects"];
    NSInteger before = board.changeCount;
    [board clearContents];
    ASSERT_TRUE(board.changeCount > before);

    NSURL *file = [NSURL fileURLWithPath:@"/tmp/no such folder/a b.mp3"];
    NSArray *objects = @[ track(7), file, track(8) ];
    ASSERT_TRUE([board writeObjects:objects]);
    ASSERT_EQ(board.pasteboardItems.count, 3);

    NSArray<PBTrack *> *tracks = [board readObjectsForClasses:@[ PBTrack.class ] options:@{}];
    ASSERT_EQ(tracks.count, 2);
    ASSERT_EQ(tracks[0]->number, 7);
    ASSERT_EQ(tracks[1]->number, 8);
    NSArray<NSURL *> *urls = [board readObjectsForClasses:@[ NSURL.class ] options:@{}];
    ASSERT_EQ(urls.count, 1);
    ASSERT_STR_EQ(urls[0].path.UTF8String, file.path.UTF8String);

    ASSERT_TRUE([board.types containsObject:kTrackType]);
    ASSERT_TRUE([board.types containsObject:NSPasteboardTypeFileURL]);
    ASSERT_TRUE([board.types containsObject:NSFilenamesPboardType]);
    NSArray<NSString *> *paths = [board propertyListForType:NSFilenamesPboardType];
    ASSERT_EQ(paths.count, 1);
    ASSERT_STR_EQ(paths[0].UTF8String, file.path.UTF8String);
    ASSERT_TRUE([board canReadItemWithDataConformingToTypes:@[ kTrackType ]]);
    ASSERT_TRUE([board canReadItemWithDataConformingToTypes:@[ NSPasteboardTypeFileURL ]]);
    ASSERT_TRUE(![board canReadItemWithDataConformingToTypes:@[ @"test.pasteboard.nothing" ]]);

    /* a new content replaces all of it */
    [board clearContents];
    ASSERT_EQ([board readObjectsForClasses:@[ PBTrack.class ] options:@{}].count, 0);
    ASSERT_TRUE(![board canReadItemWithDataConformingToTypes:@[ kTrackType ]]);
}

/* The class which decodes its blob as an array reads what the same class wrote */
static void test_pasteboard_blob_class(void) {
    [NSApplication sharedApplication];
    NSPasteboard *board = [NSPasteboard pasteboardWithName:@"test.pasteboard.blob"];
    [board clearContents];
    PBBlob *blob = [[PBBlob alloc] init];
    blob->blob = @[ @"Artists", @"Albums" ];
    ASSERT_TRUE([board writeObjects:@[ blob ]]);
    ASSERT_TRUE([board.types containsObject:kBlobType]);
    NSArray<PBBlob *> *read = [board readObjectsForClasses:@[ PBBlob.class ] options:@{}];
    ASSERT_EQ(read.count, 1);
    ASSERT_EQ(read[0]->blob.count, 2);
    ASSERT_STR_EQ([read[0]->blob[1] UTF8String], "Albums");
    /* and nothing of another class */
    ASSERT_EQ([board readObjectsForClasses:@[ PBTrack.class ] options:@{}].count, 0);
}

/* A private pasteboard is a pasteboard of its own: the general one does not see it, and it keeps its own changes */
static void test_pasteboard_private_is_apart(void) {
    [NSApplication sharedApplication];
    NSPasteboard *general = [NSPasteboard generalPasteboard];
    [general clearContents];
    [general setString:@"general" forType:NSPasteboardTypeString];
    NSPasteboard *board = [NSPasteboard pasteboardWithName:@"test.pasteboard.private"];
    ASSERT_TRUE(board == [NSPasteboard pasteboardWithName:@"test.pasteboard.private"]);
    ASSERT_TRUE(board != general);
    ASSERT_STR_EQ(board.name.UTF8String, "test.pasteboard.private");
    NSInteger generalCount = general.changeCount;
    [board clearContents];
    [board writeObjects:@[ @"private" ]];
    ASSERT_EQ(general.changeCount, generalCount);
    ASSERT_STR_EQ([[board readObjectsForClasses:@[ NSString.class ] options:@{}].firstObject UTF8String], "private");
    ASSERT_STR_EQ([general stringForType:NSPasteboardTypeString].UTF8String, "general");
}

/* The text of the general pasteboard: set and read back, new lines kept, and every change counted */
static void test_pasteboard_general_text(void) {
    [NSApplication sharedApplication];
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    [board clearContents];
    NSInteger before = board.changeCount;
    ASSERT_TRUE([board setString:@"one\ntwo \u00e9\U0001F600" forType:NSPasteboardTypeString]);
    ASSERT_STR_EQ([board stringForType:NSPasteboardTypeString].UTF8String, "one\ntwo \u00e9\U0001F600");
    [board clearContents];
    ASSERT_TRUE(board.changeCount > before);
    ASSERT_TRUE([board stringForType:NSPasteboardTypeString] == nil);
    [board setString:@"again" forType:NSPasteboardTypeString];
    NSArray<NSString *> *strings = [board readObjectsForClasses:@[ NSString.class ] options:@{}];
    ASSERT_EQ(strings.count, 1);
    ASSERT_STR_EQ(strings[0].UTF8String, "again");
#ifndef _WIN32
    /* the system's clipboard gets the text (the other programs read it there) */
    ASSERT_TRUE(_cr_gtk_clipboard_has_text());
#endif
}

void run_pasteboard_tests(void) {
    RUN_TEST(test_pasteboard_objects_and_files);
    RUN_TEST(test_pasteboard_blob_class);
    RUN_TEST(test_pasteboard_private_is_apart);
    RUN_TEST(test_pasteboard_general_text);
}
