#ifndef CRIOLLO_APPKIT_NSGRAPHICSCONTEXT_H
#define CRIOLLO_APPKIT_NSGRAPHICSCONTEXT_H

#import <Foundation/Foundation.h>

@interface NSGraphicsContext : NSObject

+ (NSGraphicsContext *)currentContext;
- (void)saveGraphicsState;
- (void)restoreGraphicsState;

@end

#endif /* CRIOLLO_APPKIT_NSGRAPHICSCONTEXT_H */
