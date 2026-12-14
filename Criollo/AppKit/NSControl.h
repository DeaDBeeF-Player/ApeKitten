#ifndef CRIOLLO_APPKIT_NSCONTROL_H
#define CRIOLLO_APPKIT_NSCONTROL_H

#import <AppKit/NSView.h>

@interface NSControl : NSView

@property (nonatomic, weak) id target;
@property (nonatomic, assign) SEL action;
@property (nonatomic, assign, getter=isContinuous) BOOL continuous;
@property (nonatomic, assign) double doubleValue;

@end

#endif /* CRIOLLO_APPKIT_NSCONTROL_H */
