#ifndef APEKITTEN_APPKIT_NSBOX_H
#define APEKITTEN_APPKIT_NSBOX_H

#import <AppKit/NSView.h>

typedef NS_ENUM(NSUInteger, NSBoxType) {
    NSBoxPrimary = 0,
    NSBoxSecondary = 1,
    NSBoxSeparator = 2,
    NSBoxOldStyle = 3,
    NSBoxCustom = 4
};

@class NSColor;

@interface NSBox : NSView
@property (nonatomic, assign) NSBoxType boxType;
@property (nonatomic, strong) NSColor *borderColor;
@end

#endif /* APEKITTEN_APPKIT_NSBOX_H */
