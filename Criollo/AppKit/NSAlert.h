#import <Foundation/Foundation.h>

typedef NSInteger NSModalResponse;

enum {
    NSAlertFirstButtonReturn = 1000,
    NSAlertSecondButtonReturn = 1001,
    NSAlertThirdButtonReturn = 1002
};

typedef NS_ENUM(NSUInteger, NSAlertStyle) {
    NSAlertStyleWarning = 0,
    NSAlertStyleInformational = 1,
    NSAlertStyleCritical = 2
};

@interface NSAlert : NSObject

@property (copy) NSString *messageText;
@property (copy) NSString *informativeText;
@property NSAlertStyle alertStyle;

- (id)addButtonWithTitle:(NSString *)title;
- (NSModalResponse)runModal;

@end
