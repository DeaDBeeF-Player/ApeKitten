/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The text classes with AppKit's signatures: NSTextView is an NSText, NSText keeps what it is given (a stub), the cell of
 * a text field is a real NSTextFieldCell (NSTextFieldCell : NSActionCell : NSCell) made once whose settings are the
 * field's (one source of truth), the delegate methods of editing text have AppKit's types (NSText *, NSCell *), and every
 * file which marks a stub ("APEKITTEN STUB") is listed in docs/STUBS.md, and the other way round.
 * Suite "textsignatures" on GTK, "text_signatures" on Windows.
 */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#ifdef _WIN32
extern void _CRDispatchBridgeInstall(void);
#else
#import "gtk_test_helpers.h"
#endif
#import "test_harness.h"
#include "comma_locale.h"

/* The application's start (the toolkit is initialised) */
static void start_app(void) {
#ifdef _WIN32
    _CRDispatchBridgeInstall();
#else
    [NSApplication sharedApplication];
#endif
}

/* A compile-time test of the delegate signatures: these implementations must match the protocols (an error otherwise) */
#pragma clang diagnostic push
#pragma clang diagnostic error "-Wmethod-signatures"
#pragma clang diagnostic error "-Wincompatible-pointer-types"
@interface TextSigDelegate : NSObject <NSTextFieldDelegate, NSTableViewDelegate, NSTextDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@end
@implementation TextSigDelegate
- (BOOL)control:(NSControl *)control textShouldBeginEditing:(NSText *)fieldEditor { return YES; }
- (BOOL)control:(NSControl *)control textShouldEndEditing:(NSText *)fieldEditor { return YES; }
- (BOOL)control:(NSControl *)control isValidObject:(nullable id)obj { return YES; }
- (BOOL)control:(NSControl *)control didFailToFormatString:(NSString *)string errorDescription:(nullable NSString *)error { return NO; }
- (void)control:(NSControl *)control didFailToValidatePartialString:(NSString *)string errorDescription:(nullable NSString *)error {}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector { return NO; }
- (NSArray<NSString *> *)control:(NSControl *)control textView:(NSTextView *)textView completions:(NSArray<NSString *> *)words
             forPartialWordRange:(NSRange)charRange indexOfSelectedItem:(NSInteger *)index { return words; }
- (void)controlTextDidBeginEditing:(NSNotification *)obj {}
- (void)controlTextDidEndEditing:(NSNotification *)obj {}
- (void)controlTextDidChange:(NSNotification *)obj {}
- (BOOL)textShouldBeginEditing:(NSText *)textObject { return YES; }
- (BOOL)textShouldEndEditing:(NSText *)textObject { return YES; }
- (void)textDidBeginEditing:(NSNotification *)notification {}
- (void)textDidEndEditing:(NSNotification *)notification {}
- (void)textDidChange:(NSNotification *)notification {}
- (void)tableView:(NSTableView *)tableView willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    /* what the delegate of a program does: casts the cell and sets its formatter, font, colour and reads its string */
    NSTextFieldCell *textCell = (NSTextFieldCell *)cell;
    textCell.formatter = textCell.formatter;
    textCell.font = textCell.font;
    textCell.textColor = textCell.textColor;
    [self.log addObject:[NSString stringWithFormat:@"%@ %@", NSStringFromClass([cell class]), textCell.stringValue]];
}
@end
#pragma clang diagnostic pop

static void test_text_view_is_a_text_is_a_view(void) {
    ASSERT_TRUE(class_getSuperclass([NSTextView class]) == [NSText class]);
    ASSERT_TRUE(class_getSuperclass([NSText class]) == [NSView class]);
    NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    ASSERT_TRUE([view isKindOfClass:[NSText class]]);
    NSText *text = view; /* (no cast needed) */
    ASSERT_TRUE(text == view);
}

static void test_text_forwards_to_the_text_view(void) {
    NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    NSText *text = view;
    text.string = @"hello world";
    ASSERT_STR_EQ([view.string UTF8String], "hello world");
    ASSERT_STR_EQ([text.string UTF8String], "hello world");
    text.selectedRange = NSMakeRange(6, 5);
    ASSERT_TRUE(NSEqualRanges(view.selectedRange, NSMakeRange(6, 5)));
    ASSERT_TRUE(NSEqualRanges(text.selectedRange, NSMakeRange(6, 5)));
    NSFont *font = [NSFont boldSystemFontOfSize:17];
    text.font = font;
    ASSERT_TRUE(view.font == font && text.font == font);
    NSColor *red = [NSColor redColor];
    text.textColor = red;
    ASSERT_TRUE(view.textColor == red && text.textColor == red);
    text.editable = NO;
    ASSERT_TRUE(!view.isEditable && !text.isEditable);
    text.selectable = NO;
    ASSERT_TRUE(!view.isSelectable);
    TextSigDelegate *delegate = [TextSigDelegate new];
    text.delegate = delegate;
    ASSERT_TRUE(view.delegate == delegate);
    text.delegate = nil;
}

static void test_a_text_which_is_not_a_text_view_keeps_what_it_is_given(void) {
    NSText *text = [[NSText alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    ASSERT_TRUE(text != nil);
    ASSERT_STR_EQ([text.string UTF8String], "");
    text.string = @"abcdef";
    ASSERT_STR_EQ([text.string UTF8String], "abcdef");
    text.selectedRange = NSMakeRange(4, 10); /* clamped */
    ASSERT_TRUE(NSEqualRanges(text.selectedRange, NSMakeRange(4, 2)));
    [text replaceCharactersInRange:NSMakeRange(0, 3) withString:@"X"];
    ASSERT_STR_EQ([text.string UTF8String], "Xdef");
    [text selectAll:nil];
    ASSERT_TRUE(NSEqualRanges(text.selectedRange, NSMakeRange(0, 4)));
    ASSERT_TRUE(text.isEditable && text.isSelectable);
    text.richText = YES;
    text.importsGraphics = YES;
    text.richText = NO; /* (as in AppKit, also clears importsGraphics) */
    ASSERT_TRUE(!text.importsGraphics);
    text.importsGraphics = YES; /* (and sets richText) */
    ASSERT_TRUE(text.isRichText);
    ASSERT_TRUE(!text.isRulerVisible);
    text.fieldEditor = YES;
    ASSERT_TRUE(text.isFieldEditor);
    [text alignRight:nil];
    ASSERT_EQ(text.alignment, NSTextAlignmentRight);
    [text underline:nil]; /* (stubs which do nothing do not crash) */
    [text checkSpelling:nil];
}

static void test_the_cell_of_a_text_field_is_one_real_text_field_cell(void) {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
    NSTextFieldCell *cell = field.cell; /* (no cast needed) */
    ASSERT_TRUE(cell != nil);
    ASSERT_TRUE(field.cell == cell && field.cell == cell);
    ASSERT_TRUE([cell isKindOfClass:[NSTextFieldCell class]]);
    ASSERT_TRUE(class_getSuperclass([NSTextFieldCell class]) == [NSActionCell class]);
    ASSERT_TRUE(class_getSuperclass([NSActionCell class]) == [NSCell class]);
    ASSERT_TRUE(cell.controlView == field);
    ASSERT_TRUE([NSTextField cellClass] == [NSTextFieldCell class]);
    ASSERT_TRUE([NSSearchField cellClass] == [NSSearchFieldCell class]);
    ASSERT_TRUE([NSControl cellClass] == nil);
    NSSearchField *search = [[NSSearchField alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
    ASSERT_TRUE([search.cell isKindOfClass:[NSSearchFieldCell class]]);
    ASSERT_TRUE(search.cell == search.cell);
    NSTextField *label = [NSTextField labelWithString:@"label"];
    ASSERT_TRUE([label.cell isKindOfClass:[NSTextFieldCell class]]);
    ASSERT_STR_EQ([[label.cell stringValue] UTF8String], "label");
    ASSERT_TRUE(field.cell != label.cell);
}

@interface TextSigFormatter : NSFormatter
@end
@implementation TextSigFormatter
- (NSString *)stringForObjectValue:(id)obj { return [NSString stringWithFormat:@"<%@>", obj]; }
- (BOOL)getObjectValue:(id *)obj forString:(NSString *)string errorDescription:(NSString **)error { *obj = string; return YES; }
@end

static void test_the_cell_settings_are_the_fields(void) {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
    NSTextFieldCell *cell = field.cell;
    /* field -> cell */
    NSFont *font = [NSFont boldSystemFontOfSize:15];
    field.font = font;
    ASSERT_TRUE(cell.font == font);
    TextSigFormatter *formatter = [TextSigFormatter new];
    field.formatter = formatter;
    ASSERT_TRUE(cell.formatter == formatter);
    field.stringValue = @"abc";
    ASSERT_STR_EQ([cell.stringValue UTF8String], "abc");
    ASSERT_STR_EQ([[cell.objectValue description] UTF8String], "abc");
    field.alignment = NSTextAlignmentCenter;
    ASSERT_EQ(cell.alignment, NSTextAlignmentCenter);
    field.editable = NO;
    ASSERT_TRUE(!cell.isEditable);
    field.selectable = NO;
    ASSERT_TRUE(!cell.isSelectable);
    field.enabled = NO;
    ASSERT_TRUE(!cell.isEnabled);
    NSColor *blue = [NSColor blueColor];
    field.textColor = blue;
    ASSERT_TRUE(cell.textColor == blue);
    field.placeholderString = @"type here";
    ASSERT_STR_EQ([cell.placeholderString UTF8String], "type here");
    field.usesSingleLineMode = YES;
    ASSERT_TRUE(cell.usesSingleLineMode);
    id target = [NSObject new];
    field.target = target;
    field.action = @selector(copy);
    ASSERT_TRUE(cell.target == target && sel_isEqual(cell.action, @selector(copy)));
    /* cell -> field (what a delegate does in willDisplayCell:) */
    TextSigFormatter *other = [TextSigFormatter new];
    cell.formatter = other;
    ASSERT_TRUE(field.formatter == other && cell.formatter == other);
    NSFont *small = [NSFont systemFontOfSize:9];
    cell.font = small;
    ASSERT_TRUE(field.font == small);
    cell.stringValue = @"xyz";
    ASSERT_STR_EQ([field.stringValue UTF8String], "xyz");
    cell.editable = YES;
    ASSERT_TRUE(field.isEditable);
    cell.alignment = NSTextAlignmentRight;
    ASSERT_EQ(field.alignment, NSTextAlignmentRight);
    cell.textColor = nil;
    ASSERT_TRUE(field.textColor == nil);
    cell.lineBreakMode = NSLineBreakByTruncatingTail;
    ASSERT_EQ(field.lineBreakMode, NSLineBreakByTruncatingTail);
    cell.controlSize = NSControlSizeSmall;
    ASSERT_EQ(field.controlSize, NSControlSizeSmall);
    /* what the field has no setting for the cell keeps, once */
    ASSERT_TRUE(!cell.sendsActionOnEndEditing);
    cell.sendsActionOnEndEditing = YES;
    ASSERT_TRUE(field.cell.sendsActionOnEndEditing);
    cell.wraps = YES;
    ASSERT_TRUE([field.cell wraps]);
    cell.backgroundStyle = NSBackgroundStyleEmphasized;
    ASSERT_EQ([field.cell backgroundStyle], NSBackgroundStyleEmphasized);
}

static void test_a_cell_set_on_a_field_gives_it_its_settings(void) {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
    NSTextFieldCell *first = field.cell;
    NSTextFieldCell *cell = [[NSTextFieldCell alloc] initTextCell:@"hi"];
    ASSERT_TRUE(cell.controlView == nil);
    NSFont *font = [NSFont boldSystemFontOfSize:13];
    cell.font = font; /* (kept by the cell: it has no field) */
    ASSERT_TRUE(cell.font == font);
    TextSigFormatter *formatter = [TextSigFormatter new];
    cell.formatter = formatter;
    field.cell = cell;
    ASSERT_TRUE(field.cell == cell && cell.controlView == field && first.controlView == nil);
    ASSERT_TRUE(field.font == font && field.formatter == formatter);
    ASSERT_TRUE(cell.font == font);
    field.font = [NSFont systemFontOfSize:8];
    ASSERT_TRUE(cell.font == field.font);
}

static void test_a_cell_without_a_control_keeps_its_own_settings(void) {
    NSCell *cell = [[NSCell alloc] init];
    ASSERT_TRUE(cell.controlView == nil);
    ASSERT_TRUE(cell.isEnabled);
    NSFont *font = [NSFont systemFontOfSize:11];
    cell.font = font;
    cell.stringValue = @"s";
    cell.alignment = NSTextAlignmentRight;
    cell.editable = YES;
    ASSERT_TRUE(cell.font == font && cell.isEditable && cell.alignment == NSTextAlignmentRight);
    ASSERT_STR_EQ([cell.stringValue UTF8String], "s");
    ASSERT_STR_EQ([[cell.objectValue description] UTF8String], "s");
    cell.objectValue = @42;
    ASSERT_TRUE([cell.objectValue isEqual:@42]);
    NSActionCell *action = [[NSActionCell alloc] init];
    action.tag = 7;
    action.action = @selector(copy);
    ASSERT_TRUE(action.tag == 7 && sel_isEqual(action.action, @selector(copy)));
}

static void test_the_delegate_of_willdisplaycell_is_given_the_text_field_cell(void) {
    TextSigDelegate *delegate = [TextSigDelegate new];
    delegate.log = [NSMutableArray array];
    NSTextField *field = [NSTextField labelWithString:@"value"];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
    [delegate tableView:table willDisplayCell:field.cell forTableColumn:nil row:0];
    ASSERT_STR_EQ([[delegate.log componentsJoinedByString:@","] UTF8String], "NSTextFieldCell value");
    /* a delegate which only needs the protocol's type (id) and AppKit's cell API */
    id<NSTextFieldDelegate> asField = delegate;
    id<NSControlTextEditingDelegate> asControl = asField;
    ASSERT_TRUE([asControl respondsToSelector:@selector(control:textShouldBeginEditing:)]);
    ASSERT_TRUE([asControl respondsToSelector:@selector(control:textShouldEndEditing:)]);
}

/* The number of a field is its text: written and read with a decimal point, whatever locale the program has set */
static void test_the_number_of_a_text_field_in_a_locale_with_a_decimal_comma(void) {
    start_app();
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 100, 24)];
    char before[128];
    if (!cr_test_set_comma_locale(before)) SKIP_TEST(CR_TEST_NO_COMMA_LOCALE);
    field.doubleValue = 0.25;
    NSString *text = field.stringValue;
    double value = field.doubleValue;
    setlocale(LC_NUMERIC, before);
    ASSERT_STR_EQ(text.UTF8String, "0.25");
    ASSERT_TRUE(value == 0.25);
}

/* --- STUBS.md and the markers --- */

static NSString *read_text(NSString *path) {
    NSError *error = nil;
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error];
    return text;
}

/* Every file which holds "APEKITTEN STUB" is named in docs/STUBS.md, and every file named there holds the marker. A
   missing docs/STUBS.md or source folder is a failure (the working directory of a run is the root of ApeKitten). */
static void test_every_stub_marker_is_listed_in_stubs_md(void) {
    NSString *list = read_text(@"docs/STUBS.md");
    ASSERT_TRUE(list != nil);
    NSString *folder = @"ApeKitten/AppKit";
    NSError *listError = nil;
    NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:&listError];
    ASSERT_TRUE(names.count > 20);
    NSMutableSet<NSString *> *marked = [NSMutableSet set];
    for (NSString *name in names) {
        if (![name hasSuffix:@".h"] && ![name hasSuffix:@".m"]) continue;
        NSString *path = [folder stringByAppendingPathComponent:name];
        NSString *source = read_text(path);
        if (!source) {
            fprintf(stderr, "  cannot read %s\n", [path UTF8String]);
            ASSERT_TRUE(source != nil);
        }
        if ([source rangeOfString:@"APEKITTEN STUB"].location != NSNotFound) [marked addObject:path];
    }
    ASSERT_TRUE(marked.count >= 3);
    for (NSString *path in marked) {
        if ([list rangeOfString:path].location == NSNotFound) {
            fprintf(stderr, "  %s marks a stub but docs/STUBS.md does not name it\n", [path UTF8String]);
            ASSERT_TRUE(NO);
        }
    }
    /* the other way round: the files docs/STUBS.md names (`ApeKitten/AppKit/<file>`) hold the marker */
    NSString *prefix = @"ApeKitten/AppKit/";
    NSUInteger pos = 0;
    int named = 0;
    while (pos < list.length) {
        NSRange found = [[list substringFromIndex:pos] rangeOfString:prefix];
        if (found.location == NSNotFound) break;
        found.location += pos;
        NSUInteger end = NSMaxRange(found);
        while (end < list.length) {
            unichar c = [list characterAtIndex:end];
            BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '.' || c == '-';
            if (!ok) break;
            end++;
        }
        if (end == NSMaxRange(found)) { /* (the folder itself) */
            pos = end;
            continue;
        }
        NSString *path = [list substringWithRange:NSMakeRange(found.location, end - found.location)];
        if (![marked containsObject:path]) {
            fprintf(stderr, "  docs/STUBS.md names %s which holds no stub marker\n", [path UTF8String]);
            ASSERT_TRUE(NO);
        }
        named++;
        pos = end;
    }
    ASSERT_TRUE(named >= 3);
}

/* A text field has a text colour from the start (macOS 27): a label NSColor.labelColor, a field, its subclasses and a
   text field cell NSColor.controlTextColor; nil stays nil when the program sets it. The cell which a label makes when
   asked for keeps the label's colour. */
static void test_text_colour_defaults(void) {
    ASSERT_TRUE([NSTextField labelWithString:@"a"].textColor == NSColor.labelColor);
    ASSERT_TRUE([NSTextField wrappingLabelWithString:@"a"].textColor == NSColor.labelColor);
    ASSERT_TRUE([NSTextField textFieldWithString:@"a"].textColor == NSColor.controlTextColor);
    ASSERT_TRUE([[NSTextField alloc] initWithFrame:NSZeroRect].textColor == NSColor.controlTextColor);
    ASSERT_TRUE([[NSSecureTextField alloc] initWithFrame:NSZeroRect].textColor == NSColor.controlTextColor);
    ASSERT_TRUE([[NSSearchField alloc] initWithFrame:NSZeroRect].textColor == NSColor.controlTextColor);
    ASSERT_TRUE([[NSTextFieldCell alloc] initTextCell:@"a"].textColor == NSColor.controlTextColor);
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.textColor = nil;
    ASSERT_TRUE(field.textColor == nil);
    NSTextFieldCell *cell = [[NSTextFieldCell alloc] initTextCell:@"a"];
    cell.textColor = nil;
    ASSERT_TRUE(cell.textColor == nil);
    NSTextField *label = [NSTextField labelWithString:@"a"];
    NSColor *red = [NSColor redColor];
    label.textColor = red;
    (void)label.cell;
    ASSERT_TRUE(label.textColor == red && [label.cell textColor] == red);
}

void run_text_signatures_tests(void) {
    start_app();
    RUN_TEST(test_text_colour_defaults);
    RUN_TEST(test_text_view_is_a_text_is_a_view);
    RUN_TEST(test_text_forwards_to_the_text_view);
    RUN_TEST(test_a_text_which_is_not_a_text_view_keeps_what_it_is_given);
    RUN_TEST(test_the_cell_of_a_text_field_is_one_real_text_field_cell);
    RUN_TEST(test_the_cell_settings_are_the_fields);
    RUN_TEST(test_a_cell_set_on_a_field_gives_it_its_settings);
    RUN_TEST(test_a_cell_without_a_control_keeps_its_own_settings);
    RUN_TEST(test_the_delegate_of_willdisplaycell_is_given_the_text_field_cell);
    RUN_TEST(test_the_number_of_a_text_field_in_a_locale_with_a_decimal_comma);
    RUN_TEST(test_every_stub_marker_is_listed_in_stubs_md);
}
