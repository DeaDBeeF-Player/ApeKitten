#ifndef CRIOLLO_FOUNDATION_NSARRAY_H
#define CRIOLLO_FOUNDATION_NSARRAY_H

#import <Foundation/NSObject.h>

@interface NSArray<ObjectType> : NSObject <NSFastEnumeration>

@property (readonly) NSUInteger count;

+ (instancetype)arrayWithObjects:(const ObjectType *)objects count:(NSUInteger)cnt;
- (ObjectType)objectAtIndex:(NSUInteger)index;

@end

#endif /* CRIOLLO_FOUNDATION_NSARRAY_H */
