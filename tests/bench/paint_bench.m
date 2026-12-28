/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What a paint of a window costs on Windows: the time and the painted area for a scroll step of 20 points in a window
 * with a large table (values from the data source, and cell views), and for a label which blinks beside it. Then, with all
 * that follows from the main loop, for a table which gets another width, and for a step of a sidebar which slides out of
 * the window or into it, beside such a table.
 * Usage: paint-bench [steps]
 */

#import "../../ApeKitten/AppKit/_CRAnimation.h"
#import "../../ApeKitten/AppKit/_CRViewLayout.h"
#import "../../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

#define BENCH_WIDTH 1000
#define BENCH_HEIGHT 800
#define BENCH_COLUMNS 5

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

@interface PaintSource : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation PaintSource
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return 20000;
}
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)tableView;
    return [NSString stringWithFormat:@"%@ of row %ld", column.identifier, (long)row];
}
@end

@interface PaintViewSource : PaintSource
@end

@implementation PaintViewSource
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSTableCellView *cell = [tableView makeViewWithIdentifier:@"cell" owner:self];
    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 180, 24)];
        cell.identifier = @"cell";
        NSTextField *field = [NSTextField labelWithString:@""];
        field.frame = NSMakeRect(0, 2, 180, 20);
        field.autoresizingMask = NSViewWidthSizable;
        [cell addSubview:field];
        cell.textField = field;
    }
    cell.textField.stringValue = [NSString stringWithFormat:@"%@ of row %ld", column.identifier, (long)row];
    return cell;
}
@end

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec * 1000.0 + (double)t.tv_nsec / 1e6;
}

static void pump(void) {
    @autoreleasepool {
        _CRPlatformPumpMainLoop(1);
    }
}

/* Runs the change `steps` times. The change, the layout and the paint of the window (WM_PAINT, sent by UpdateWindow) are
   timed, the paint also alone; other messages are handled between the steps. */
static void measure(const char *name, NSWindow *window, int steps, void (^change)(int step)) {
    _CRWin32Window *w = _cr_win32_window_peer(window);
    double all = 0, paint = 0;
    uint64_t pixels = 0;
    unsigned long solves = 0;
    for (int i = 0; i < steps + 5; i++) {
        uint64_t before = w->paintedPixels;
        unsigned long solved = _CRViewLayoutSolveCount();
        double start = now(), changed, done;
        @autoreleasepool {
            change(i);
            _cr_win32_window_layout_if_needed(w);
            changed = now();
            UpdateWindow(w->hwnd);
            GdiFlush();
            done = now();
        }
        if (i >= 5) { /* (the first ones fill caches) */
            all += done - start;
            paint += done - changed;
            pixels += w->paintedPixels - before;
            solves += _CRViewLayoutSolveCount() - solved;
        }
        pump();
    }
    RECT client;
    GetClientRect(w->hwnd, &client);
    printf("%-36s %8.2f ms a step, %8.2f ms of it the paint, %8.0f of %ld pixels painted, %.1f solved\n", name,
           all / steps, paint / steps, (double)pixels / steps, (long)client.right * client.bottom,
           (double)solves / steps);
    fflush(stdout);
}

/* The time for which this thread has worked */
static double busy(void) {
    FILETIME created, ended, kernel, user;
    GetThreadTimes(GetCurrentThread(), &created, &ended, &kernel, &user);
    ULARGE_INTEGER k = { .LowPart = kernel.dwLowDateTime, .HighPart = kernel.dwHighDateTime };
    ULARGE_INTEGER u = { .LowPart = user.dwLowDateTime, .HighPart = user.dwHighDateTime };
    return (double)(k.QuadPart + u.QuadPart) / 1e4;
}

/* The same with what the main loop does afterwards, until nothing is left to do: the time without the waiting */
static void measure_all(const char *name, NSWindow *window, int steps, void (^change)(int step)) {
    _CRWin32Window *w = _cr_win32_window_peer(window);
    double time = 0, area = 0;
    unsigned long solves = 0;
    for (int i = 0; i < steps + 5; i++) {
        uint64_t before = w->paintedPixels;
        unsigned long solved = _CRViewLayoutSolveCount();
        double start = busy();
        @autoreleasepool {
            change(i);
            _cr_win32_window_layout_if_needed(w);
            UpdateWindow(w->hwnd);
            GdiFlush();
            _CRPlatformPumpMainLoop(40); /* (what waits for the main loop to be idle comes with a timer) */
        }
        if (i < 5) continue;
        RECT client;
        GetClientRect(w->hwnd, &client);
        time += busy() - start;
        area += (double)(w->paintedPixels - before) / ((double)client.right * client.bottom);
        solves += _CRViewLayoutSolveCount() - solved;
    }
    printf("%-36s %8.2f ms a step, %8.2f times the window painted, %.1f solved\n", name, time / steps, area / steps,
           (double)solves / steps);
    fflush(stdout);
}

static NSScrollView *scrolled_table(PaintSource *source, NSRect frame) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:frame];
    scroll.hasVerticalScroller = YES;
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    for (int i = 0; i < BENCH_COLUMNS; i++) {
        NSTableColumn *column =
            [[NSTableColumn alloc] initWithIdentifier:[NSString stringWithFormat:@"Column %d", i + 1]];
        column.title = column.identifier;
        column.width = 180;
        [table addTableColumn:column];
    }
    scroll.documentView = table;
    table.dataSource = source;
    table.delegate = source;
    return scroll;
}

#define SLIDE_STEPS 15 /* 0.25 s with 60 pictures a second */

/* A sidebar slides out and in again, `slides` times in all. The first step of each, which starts it, is not counted. */
static void run_sidebar(PaintSource *source, int slides) {
    @autoreleasepool {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(50, 50, BENCH_WIDTH, BENCH_HEIGHT)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        window.releasedWhenClosed = NO;
        NSViewController *side = [[NSViewController alloc] init], *body = [[NSViewController alloc] init];
        side.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, BENCH_HEIGHT)];
        for (int i = 0; i < 20; i++) {
            NSTextField *label = [NSTextField labelWithString:[NSString stringWithFormat:@"Album %d", i]];
            label.frame = NSMakeRect(10, 10 + i * 30, 180, 20);
            [side.view addSubview:label];
        }
        body.view = scrolled_table(source, NSMakeRect(0, 0, BENCH_WIDTH - 200, BENCH_HEIGHT));
        NSSplitViewController *controller = [[NSSplitViewController alloc] init];
        [controller addSplitViewItem:[NSSplitViewItem sidebarWithViewController:side]];
        [controller addSplitViewItem:[NSSplitViewItem splitViewItemWithViewController:body]];
        controller.view.frame = NSMakeRect(0, 0, BENCH_WIDTH, BENCH_HEIGHT);
        [window.contentView addSubview:controller.view];
        [window makeKeyAndOrderFront:nil];
        for (int i = 0; i < 20; i++) pump();

        _CRAnimationSetTestClock(YES);
        _CRAnimationsSetWanted(1);
        _CRWin32Window *w = _cr_win32_window_peer(window);
        double picture = 0, all = 0, area = 0;
        unsigned long solves = 0;
        for (int slide = 0; slide < slides; slide++) {
            for (int step = 0; step <= SLIDE_STEPS; step++) {
                uint64_t before = w->paintedPixels;
                unsigned long solved = _CRViewLayoutSolveCount();
                double start = now(), started = busy(), shown;
                @autoreleasepool {
                    if (step == 0) [controller toggleSidebar:nil];
                    _CRAnimationStep(slide * 10 + step * 0.25 / SLIDE_STEPS);
                    _cr_win32_window_layout_if_needed(w);
                    UpdateWindow(w->hwnd);
                    GdiFlush();
                    shown = now();
                    _CRPlatformPumpMainLoop(40);
                }
                if (step == 0) continue;
                RECT client;
                GetClientRect(w->hwnd, &client);
                picture += shown - start;
                all += busy() - started;
                area += (double)(w->paintedPixels - before) / ((double)client.right * client.bottom);
                solves += _CRViewLayoutSolveCount() - solved;
            }
        }
        _CRAnimationsSetWanted(0);
        _CRAnimationSetTestClock(NO);
        int count = slides * SLIDE_STEPS;
        printf("%-36s %8.2f ms until the picture, %.2f ms with what follows, %.2f times the window painted, %.1f solved\n",
               "a step of the sliding sidebar", picture / count, all / count, area / count, (double)solves / count);
        fflush(stdout);
        [window close];
    }
}

static void run(const char *title, PaintSource *source, int steps) {
    @autoreleasepool {
        printf("== %s ==\n", title);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(50, 50, BENCH_WIDTH, BENCH_HEIGHT)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        window.releasedWhenClosed = NO;
        NSScrollView *scroll = scrolled_table(source, NSMakeRect(0, 40, BENCH_WIDTH, BENCH_HEIGHT - 40));
        NSTableView *table = scroll.documentView;
        [window.contentView addSubview:scroll];
        NSTextField *label = [NSTextField labelWithString:@"Playing"];
        label.frame = NSMakeRect(10, 10, 120, 20);
        [window.contentView addSubview:label];
        [window makeKeyAndOrderFront:nil];
        for (int i = 0; i < 20; i++) pump();

        measure("scroll by 20 points", window, steps, ^(int step) {
            [table scrollPoint:NSMakePoint(0, 100 + step * 20)];
        });
        measure("a label blinks", window, steps, ^(int step) { label.hidden = step & 1; });
        measure("a label gets another text", window, steps, ^(int step) {
            label.stringValue = step & 1 ? @"Playing" : @"Paused";
        });
        int widths = MIN(steps, 40);
        measure_all("the scroll view gets another width", window, widths, ^(int step) {
            scroll.frame = NSMakeRect(step * 4, 40, BENCH_WIDTH - step * 4, BENCH_HEIGHT - 40);
        });
        scroll.frame = NSMakeRect(0, 40, BENCH_WIDTH, BENCH_HEIGHT - 40);
        scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        measure_all("the window gets another width", window, widths, ^(int step) {
            [window setContentSize:NSMakeSize(BENCH_WIDTH - step * 4, BENCH_HEIGHT)];
        });
        [window close];
        run_sidebar(source, 6);
    }
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        int steps = argc > 1 ? atoi(argv[1]) : 100;
        [NSApplication sharedApplication];
        run("values from the data source", [PaintSource new], steps);
        run("cell views from the delegate", [PaintViewSource new], steps);
    }
    return 0;
}
