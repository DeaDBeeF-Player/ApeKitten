#import <Foundation/Foundation.h>
#import "test_harness.h"

int g_tests_run = 0;
int g_tests_failed = 0;
int g_current_test_failed = 0;

extern void run_runtime_tests(void);
extern void run_arc_tests(void);
extern void run_dispatch_tests(void);
extern void run_foundation_tests(void);
extern void run_appkit_tests(void);
extern void run_metal_tests(void);

int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;

    @autoreleasepool {
        run_runtime_tests();
        run_arc_tests();
        run_dispatch_tests();
        run_foundation_tests();
        run_appkit_tests();
        run_metal_tests();
    }

    printf("\nSummary: %d/%d tests passed\n", g_tests_run - g_tests_failed, g_tests_run);
    return g_tests_failed == 0 ? 0 : 1;
}
