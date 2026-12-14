#import <Foundation/NSObjCRuntime.h>

@protocol NSObject
- (BOOL)isEqual:(id)object;
- (Class)class;
- (id)self;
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
