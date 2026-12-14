#ifndef CRIOLLO_APPKIT_NSSLIDER_H
#define CRIOLLO_APPKIT_NSSLIDER_H

#import <AppKit/NSControl.h>

@interface NSSlider : NSControl

@property (nonatomic, assign) double minValue;
@property (nonatomic, assign) double maxValue;

@end

#endif /* CRIOLLO_APPKIT_NSSLIDER_H */
