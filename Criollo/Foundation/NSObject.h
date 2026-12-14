#import <Foundation/NSObjCRuntime.h>

@protocol NSObject
- (BOOL)isEqual:(id)object;
- (Class)class;
- (id)self;
- (BOOL)respondsToSelector:(SEL)aSelector;
- (id)performSelector:(SEL)aSelector withObject:(id)object;
@end

NS_ROOT_CLASS
@interface NSObject <NSObject> {
    Class isa;
}

+ (instancetype)alloc;
+ (Class)class;
- (instancetype)init;
- (void)dealloc;
- (id)copy;

@end
