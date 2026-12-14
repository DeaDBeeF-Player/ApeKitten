#import <Foundation/Foundation.h>
#import "test_harness.h"

typedef struct {
    double x;
    double y;
    double width;
    double height;
} TestRect;

@interface TestBase : NSObject
@property (nonatomic, assign) NSInteger baseValue;
- (NSInteger)compute:(NSInteger)x;
- (double)sumDoubles:(double)a b:(double)b c:(double)c d:(double)d;
- (NSInteger)sumManyInts:(NSInteger)a b:(NSInteger)b c:(NSInteger)c d:(NSInteger)d
                       e:(NSInteger)e f:(NSInteger)f g:(NSInteger)g h:(NSInteger)h;
- (TestRect)makeRectX:(double)x y:(double)y w:(double)w h:(double)h;
@end

@implementation TestBase

- (NSInteger)compute:(NSInteger)x {
    return x + self.baseValue;
}

- (double)sumDoubles:(double)a b:(double)b c:(double)c d:(double)d {
    return a + b + c + d;
}

- (NSInteger)sumManyInts:(NSInteger)a b:(NSInteger)b c:(NSInteger)c d:(NSInteger)d
                       e:(NSInteger)e f:(NSInteger)f g:(NSInteger)g h:(NSInteger)h {
    return a + b + c + d + e + f + g + h;
}

- (TestRect)makeRectX:(double)x y:(double)y w:(double)w h:(double)h {
    TestRect r = { x, y, w, h };
    return r;
}

@end

@interface TestDerived : TestBase
@property (nonatomic, copy) NSString *label;
@property (nonatomic, assign) NSInteger extra;
@end

@implementation TestDerived

- (NSInteger)compute:(NSInteger)x {
    return [super compute:x] + self.extra;
}

@end

static void test_runtime_nil_messaging(void) {
    TestBase *obj = nil;
    ASSERT_EQ([obj compute:42], 0);
    ASSERT_DOUBLE_EQ([obj sumDoubles:1.0 b:2.0 c:3.0 d:4.0], 0.0, 1e-9);
    ASSERT_TRUE([obj self] == nil);
}

static void test_runtime_inheritance_and_super(void) {
    TestDerived *d = [[TestDerived alloc] init];
    d.baseValue = 10;
    d.extra = 5;
    d.label = @"derived";

    ASSERT_EQ([d compute:7], 22);
    ASSERT_STR_EQ([d.label UTF8String], "derived");
    ASSERT_TRUE([d class] == [TestDerived class]);
    ASSERT_TRUE([d class] != [TestBase class]);
}

static void test_runtime_msgsend_args_and_returns(void) {
    TestBase *b = [[TestBase alloc] init];

    /* Floating-point registers q0..q3 */
    double dsum = [b sumDoubles:1.5 b:2.25 c:3.75 d:4.5];
    ASSERT_DOUBLE_EQ(dsum, 12.0, 1e-9);

    /* Spills past x0..x7 onto the stack on aarch64 (self=x0, _cmd=x1, a..f=x2..x7, g..h=stack) */
    NSInteger isum = [b sumManyInts:1 b:2 c:3 d:4 e:5 f:6 g:7 h:8];
    ASSERT_EQ(isum, 36);

    /* HFA struct return (4 doubles in d0..d3 on aarch64) */
    TestRect r = [b makeRectX:10.0 y:20.0 w:300.0 h:400.0];
    ASSERT_DOUBLE_EQ(r.x, 10.0, 1e-9);
    ASSERT_DOUBLE_EQ(r.y, 20.0, 1e-9);
    ASSERT_DOUBLE_EQ(r.width, 300.0, 1e-9);
    ASSERT_DOUBLE_EQ(r.height, 400.0, 1e-9);
}

void run_runtime_tests(void) {
    RUN_TEST(test_runtime_nil_messaging);
    RUN_TEST(test_runtime_inheritance_and_super);
    RUN_TEST(test_runtime_msgsend_args_and_returns);
}
