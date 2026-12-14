#ifndef CRIOLLO_APPKIT_NSSTACKVIEW_H
#define CRIOLLO_APPKIT_NSSTACKVIEW_H

#import <AppKit/NSView.h>

typedef NS_ENUM(NSInteger, NSUserInterfaceLayoutOrientation) {
    NSUserInterfaceLayoutOrientationHorizontal = 0,
    NSUserInterfaceLayoutOrientationVertical = 1
};

@interface NSStackView : NSView

@property (nonatomic, assign) NSUserInterfaceLayoutOrientation orientation;
@property (nonatomic, assign) CGFloat spacing;
@property (nonatomic, assign) NSEdgeInsets edgeInsets;

- (void)addArrangedSubview:(NSView *)view;

@end

#endif /* CRIOLLO_APPKIT_NSSTACKVIEW_H */
