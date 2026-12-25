/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What NSSavePanel makes of the name which the user gives: the rules for the extension, as measured on macOS; the
 * question before a file is replaced which the dialog has not asked about (with a dialog and a user which are played by
 * the test); and the same with the dialog of the system, which is really shown and answered by the test
 * (save_dialog_driver.h). Files are made in the scratch folder only. Suite "savepanel", on Windows "save_panel".
 */
#import <Cocoa/Cocoa.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "../ApeKitten/AppKit/backend/_crb_panel.h"
#import "save_dialog_driver.h"
#import "test_harness.h"

static void test_a_saved_name_gets_the_first_allowed_extension(void) {
    NSArray *list = @[ @"abc", @"m3u" ];
    /* name, saved as, saved as when other extensions are allowed */
    NSArray<NSArray<NSString *> *> *names = @[
        @[ @"test", @"test.abc", @"test.abc" ],
        @[ @"test.abc", @"test.abc", @"test.abc" ],
        @[ @"TEST.ABC", @"TEST.ABC", @"TEST.ABC" ],
        @[ @"test.m3u", @"test.m3u", @"test.m3u" ],
        @[ @"test.M3U", @"test.M3U", @"test.M3U" ],
        @[ @"test.pdf", @"test.pdf.abc", @"test.pdf" ],
        @[ @"test.xyzq", @"test.xyzq.abc", @"test.xyzq.abc" ],
        @[ @"Vol. 2", @"Vol. 2.abc", @"Vol. 2.abc" ],
        @[ @"Vol.2", @"Vol.2.abc", @"Vol.2.abc" ],
        @[ @"test.", @"test..abc", @"test..abc" ],
        @[ @"test..", @"test...abc", @"test...abc" ],
        @[ @".abc", @".abc.abc", @".abc.abc" ],
        @[ @"test.abc.", @"test.abc..abc", @"test.abc..abc" ],
        @[ @"test.mp3.abc", @"test.mp3.abc", @"test.mp3.abc" ],
    ];
    for (NSArray<NSString *> *n in names) {
        ASSERT_STR_EQ(_CRSavedFileName(n[0], list, NO).UTF8String, n[1].UTF8String);
        ASSERT_STR_EQ(_CRSavedFileName(n[0], list, YES).UTF8String, n[2].UTF8String);
        ASSERT_STR_EQ(_CRSavedFileName(n[0], @[], NO).UTF8String, n[0].UTF8String);
    }
    ASSERT_STR_EQ(_CRSavedFileName(@"test", @[ @"ABC" ], NO).UTF8String, "test.ABC");
    ASSERT_STR_EQ(_CRSavedFileName(@"test.abc", @[ @"ABC" ], NO).UTF8String, "test.abc");
}

/* --- With a dialog and a user which the test plays --- */

@interface SPPanel : NSSavePanel
@property (nonatomic, strong) NSMutableArray<NSString *> *answers; /* the paths the dialog ends with; then cancelled */
@property (nonatomic, strong) NSMutableArray<NSNumber *> *replaces; /* the user's answers; then NO */
@property (nonatomic, strong) NSMutableArray<NSString *> *asked;    /* the paths the user was asked about */
@property (nonatomic, strong) NSMutableArray<NSString *> *shown;    /* the folder and the name of each dialog */
@end

@implementation SPPanel
- (NSInteger)_cr_runDialog:(_CRFileDialogRequest *)request
                 forWindow:(NSWindow *)window
                     paths:(NSArray<NSString *> **)paths {
    (void)window;
    [self.shown addObject:[NSString stringWithFormat:@"%@|%@", request.directory, request.name]];
    NSString *answer = self.answers.firstObject;
    if (!answer) return NSModalResponseCancel;
    [self.answers removeObjectAtIndex:0];
    *paths = @[ answer ];
    return NSModalResponseOK;
}
- (BOOL)_cr_askToReplace:(NSString *)path {
    [self.asked addObject:path];
    BOOL replace = self.replaces.firstObject.boolValue;
    if (self.replaces.count) [self.replaces removeObjectAtIndex:0];
    return replace;
}
@end

/* A new folder with small files in it */
static NSString *new_folder(NSString *name, NSArray<NSString *> *files) {
    NSString *folder = [NSString stringWithFormat:@"%s/save-%@", cr_test_scratch_dir(), name];
    [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *file in files) {
        [@"old" writeToFile:[NSString stringWithFormat:@"%@/%@", folder, file] atomically:NO
                   encoding:NSUTF8StringEncoding error:NULL];
    }
    return folder;
}

static SPPanel *played_panel(NSString *folder, NSArray<NSString *> *names, NSArray<NSNumber *> *replaces) {
    [NSApplication sharedApplication];
    SPPanel *panel = [[SPPanel alloc] init];
    panel.allowedFileTypes = @[ @"abc", @"m3u" ];
    panel.directoryURL = [NSURL fileURLWithPath:folder];
    panel.nameFieldStringValue = @"first";
    panel.answers = [NSMutableArray array];
    for (NSString *name in names) [panel.answers addObject:[NSString stringWithFormat:@"%@/%@", folder, name]];
    panel.replaces = [replaces mutableCopy];
    panel.asked = [NSMutableArray array];
    panel.shown = [NSMutableArray array];
    return panel;
}

static void test_a_save_panel_returns_the_name_with_its_extension(void) {
    NSString *folder = new_folder(@"new", @[]);
    SPPanel *panel = played_panel(folder, @[ @"test" ], @[]);
    ASSERT_EQ([panel runModal], NSModalResponseOK);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "test.abc");
    ASSERT_EQ((int)panel.asked.count, 0);

    panel = played_panel(folder, @[ @"test.m3u" ], @[]);
    ASSERT_EQ([panel runModal], NSModalResponseOK);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "test.m3u");

    /* the content types do the same; without any types the name is the user's */
    panel = played_panel(folder, @[ @"test" ], @[]);
    panel.allowedFileTypes = nil;
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"xyz"] ];
    ASSERT_EQ([panel runModal], NSModalResponseOK);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "test.xyz");
    panel = played_panel(folder, @[ @"test" ], @[]);
    panel.allowedFileTypes = nil;
    ASSERT_EQ([panel runModal], NSModalResponseOK);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "test");

    /* what is no extension is passed over */
    panel = played_panel(folder, @[ @"test" ], @[]);
    panel.allowedFileTypes = @[ @"public.plain-text", @"tar.gz", @"*", @"m3u" ];
    ASSERT_EQ([panel runModal], NSModalResponseOK);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "test.m3u");
}

static void test_a_save_panel_asks_before_the_name_with_the_extension_replaces_a_file(void) {
    NSString *folder = new_folder(@"ask", @[ @"test.abc", @"plain" ]);
    NSString *file = [folder stringByAppendingString:@"/test.abc"];

    /* no: the dialog again, in the same folder with the same name; then another name */
    SPPanel *panel = played_panel(folder, @[ @"test", @"other" ], @[ @NO ]);
    ASSERT_EQ([panel runModal], NSModalResponseOK);
    ASSERT_EQ((int)panel.asked.count, 1);
    ASSERT_STR_EQ(panel.asked[0].UTF8String, file.UTF8String);
    ASSERT_EQ((int)panel.shown.count, 2);
    ASSERT_STR_EQ(panel.shown[1].UTF8String, [folder stringByAppendingString:@"|test"].UTF8String);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "other.abc");

    /* no, and then the dialog is cancelled */
    panel = played_panel(folder, @[ @"test" ], @[ @NO ]);
    ASSERT_EQ([panel runModal], NSModalResponseCancel);
    ASSERT_TRUE(panel.URL == nil);

    /* yes: asked once */
    panel = played_panel(folder, @[ @"test" ], @[ @YES ]);
    ASSERT_EQ([panel runModal], NSModalResponseOK);
    ASSERT_EQ((int)panel.asked.count, 1);
    ASSERT_EQ((int)panel.shown.count, 1);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "test.abc");

    /* a yes does not count for the next time */
    [panel.answers addObject:[folder stringByAppendingString:@"/test"]];
    ASSERT_EQ([panel runModal], NSModalResponseCancel);
    ASSERT_EQ((int)panel.asked.count, 2);

    /* the name as given: the dialog has asked itself. A file without the extension is not touched. */
    panel = played_panel(folder, @[ @"test.abc" ], @[]);
    ASSERT_EQ([panel runModal], NSModalResponseOK);
    ASSERT_EQ((int)panel.asked.count, 0);
    panel = played_panel(folder, @[ @"plain" ], @[]);
    ASSERT_EQ([panel runModal], NSModalResponseOK);
    ASSERT_EQ((int)panel.asked.count, 0);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "plain.abc");
}

/* --- With the dialog of the system --- */

typedef enum { SP_SAVE, SP_CANCEL, SP_REPLACE, SP_KEEP } SPStep; /* the last two answer the panel's question */

static NSMutableArray<NSNumber *> *g_steps;
static NSString *g_file;     /* the name the question is to be about */
static BOOL g_over, g_wrong; /* the dialog has ended; it had to be cancelled, or the question was not the right one */
static NSDate *g_since, *g_start;

/* Does the next step when the window it is for has been there for a moment */
static void next_step(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (g_over) return;
        void *question = sd_question(), *dialog = sd_dialog();
        if (-g_start.timeIntervalSinceNow > 15) {
            if (!g_wrong) {
                fprintf(stderr, "  %d steps left; question %d, dialog %d\n", (int)g_steps.count, question != NULL,
                        dialog != NULL);
            }
            g_wrong = YES;
            sd_give_up();
        } else if (g_steps.count) {
            SPStep step = (SPStep)g_steps[0].intValue;
            BOOL forQuestion = step == SP_REPLACE || step == SP_KEEP;
            if (forQuestion ? !question : (question || !dialog)) {
                g_since = nil;
            } else if (!g_since) {
                g_since = [NSDate date];
            } else if (-g_since.timeIntervalSinceNow > 0.5) {
                g_since = nil;
                [g_steps removeObjectAtIndex:0];
                if (forQuestion) {
                    if (!sd_question_fits(question, g_file)) g_wrong = YES;
                    sd_answer_question(question, step == SP_REPLACE);
                } else {
                    sd_answer_dialog(dialog, step == SP_SAVE);
                }
            }
        }
        next_step();
    });
}

static NSModalResponse run_with_steps(NSSavePanel *panel, NSArray<NSNumber *> *steps) {
    g_steps = [steps mutableCopy];
    g_file = @"test.abc";
    g_over = g_wrong = NO;
    g_since = nil;
    g_start = [NSDate date];
    next_step();
    NSModalResponse response = [panel runModal];
    g_over = YES;
    return response;
}

static NSSavePanel *real_panel(NSString *folder, NSString *name) {
    [NSApplication sharedApplication];
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.allowedFileTypes = @[ @"abc", @"m3u" ];
    panel.directoryURL = [NSURL fileURLWithPath:folder];
    panel.nameFieldStringValue = name;
    return panel;
}

static void test_the_dialog_saves_with_the_extension(void) {
    NSString *folder = new_folder(@"dialog-new", @[]);
    NSSavePanel *panel = real_panel(folder, @"test");
    ASSERT_EQ(run_with_steps(panel, @[ @(SP_SAVE) ]), NSModalResponseOK);
    ASSERT_TRUE(!g_wrong);
    ASSERT_STR_EQ(panel.URL.path.UTF8String, [folder stringByAppendingString:@"/test.abc"].UTF8String);
    /* the second extension, which no program is registered for, is not followed by the first */
    panel = real_panel(folder, @"test.xyzq");
    panel.allowedFileTypes = @[ @"abc", @"xyzq" ];
    ASSERT_EQ(run_with_steps(panel, @[ @(SP_SAVE) ]), NSModalResponseOK);
    ASSERT_TRUE(!g_wrong);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "test.xyzq");
}

static void test_the_dialog_does_not_replace_a_file_with_the_extension_unasked(void) {
    NSString *folder = new_folder(@"dialog-ask", @[ @"test.abc" ]);
    NSSavePanel *panel = real_panel(folder, @"test");
    NSModalResponse response = run_with_steps(panel, @[ @(SP_SAVE), @(SP_KEEP), @(SP_CANCEL) ]);
    ASSERT_TRUE(!g_wrong);
    ASSERT_EQ((int)g_steps.count, 0);
    ASSERT_EQ(response, NSModalResponseCancel);
    ASSERT_TRUE(panel.URL == nil);

    response = run_with_steps(panel, @[ @(SP_SAVE), @(SP_REPLACE) ]);
    ASSERT_TRUE(!g_wrong);
    ASSERT_EQ(response, NSModalResponseOK);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "test.abc");
}

static void test_the_name_as_it_was_typed_does_not_replace_a_file_unasked(void) {
    if (sd_dialog_asks()) SKIP_TEST("the dialog asks itself");
    NSString *folder = new_folder(@"dialog-typed", @[ @"test.abc" ]);
    NSSavePanel *panel = real_panel(folder, @"test.abc");
    NSModalResponse response = run_with_steps(panel, @[ @(SP_SAVE), @(SP_KEEP), @(SP_SAVE), @(SP_REPLACE) ]);
    ASSERT_TRUE(!g_wrong);
    ASSERT_EQ((int)g_steps.count, 0);
    ASSERT_EQ(response, NSModalResponseOK);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "test.abc");
}

/* "test" is there too, or alone, and is not the file which is written */
static void test_the_dialog_does_not_ask_about_the_file_without_the_extension(void) {
    if (sd_dialog_asks()) SKIP_TEST("the dialog asks itself");
    NSString *folder = new_folder(@"dialog-other", @[ @"test" ]);
    NSSavePanel *panel = real_panel(folder, @"test");
    ASSERT_EQ(run_with_steps(panel, @[ @(SP_SAVE) ]), NSModalResponseOK);
    ASSERT_TRUE(!g_wrong);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "test.abc");

    folder = new_folder(@"dialog-both", @[ @"test", @"test.abc" ]);
    panel = real_panel(folder, @"test");
    ASSERT_EQ(run_with_steps(panel, @[ @(SP_SAVE), @(SP_REPLACE) ]), NSModalResponseOK);
    ASSERT_TRUE(!g_wrong);
    ASSERT_EQ((int)g_steps.count, 0);
    ASSERT_STR_EQ(panel.URL.lastPathComponent.UTF8String, "test.abc");
    NSString *other = [NSString stringWithContentsOfFile:[folder stringByAppendingString:@"/test"]
                                                encoding:NSUTF8StringEncoding error:NULL];
    ASSERT_STR_EQ(other.UTF8String, "old");
}

void run_save_panel_tests(void) {
    RUN_TEST(test_a_saved_name_gets_the_first_allowed_extension);
    RUN_TEST(test_a_save_panel_returns_the_name_with_its_extension);
    RUN_TEST(test_a_save_panel_asks_before_the_name_with_the_extension_replaces_a_file);
    RUN_TEST(test_the_dialog_saves_with_the_extension);
    RUN_TEST(test_the_dialog_does_not_replace_a_file_with_the_extension_unasked);
    RUN_TEST(test_the_name_as_it_was_typed_does_not_replace_a_file_unasked);
    RUN_TEST(test_the_dialog_does_not_ask_about_the_file_without_the_extension);
}
