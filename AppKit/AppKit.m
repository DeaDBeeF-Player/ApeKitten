#import <AppKit/AppKit.h>
#import <stdio.h>

@implementation NSApplication

+ (NSApplication *)sharedApplication {
    static NSApplication *shared = nil;
    if (!shared) {
        shared = [[NSApplication alloc] init];
    }
    return shared;
}

- (void)terminate:(id)sender {
    (void)sender;
    printf("[AppKit stub] NSApplication terminate\n");
}

@end

@implementation NSAlert {
    NSString *_lastButtonTitle;
}

- (id)addButtonWithTitle:(NSString *)title {
    _lastButtonTitle = [title copy];
    return nil;
}

- (NSModalResponse)runModal {
    printf("[AppKit stub] NSAlert runModal\n");
    printf("  messageText:     %s\n", self.messageText ? [self.messageText UTF8String] : "(null)");
    printf("  informativeText: %s\n", self.informativeText ? [self.informativeText UTF8String] : "(null)");
    printf("  button:          %s\n", _lastButtonTitle ? [_lastButtonTitle UTF8String] : "(none)");
    return 1000;
}

@end
