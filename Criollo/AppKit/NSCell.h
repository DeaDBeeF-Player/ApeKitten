#ifndef CRIOLLO_APPKIT_NSCELL_H
#define CRIOLLO_APPKIT_NSCELL_H

#import <Foundation/Foundation.h>

@interface NSCell : NSObject
@property (nonatomic, assign, getter=isScrollable) BOOL scrollable;
@property (nonatomic, assign) BOOL wraps;
@end

#endif /* CRIOLLO_APPKIT_NSCELL_H */
