#ifndef CRIOLLO_APPKIT_NSBOX_H
#define CRIOLLO_APPKIT_NSBOX_H

#import <AppKit/NSView.h>

typedef NS_ENUM(NSUInteger, NSBoxType) {
    NSBoxPrimary = 0,
    NSBoxSecondary = 1,
    NSBoxSeparator = 2,
    NSBoxOldStyle = 3,
    NSBoxCustom = 4
};

@interface NSBox : NSView
@property (nonatomic, assign) NSBoxType boxType;
@end

#endif /* CRIOLLO_APPKIT_NSBOX_H */
