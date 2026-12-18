/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>

int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;

    @autoreleasepool {
        [NSApplication sharedApplication];

        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Hello from ApeKitten";
        alert.informativeText = @"This NSAlert is running on Linux with ARC and Foundation.";
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
    }

    return 0;
}
