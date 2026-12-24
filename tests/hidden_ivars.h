/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* A class with more instance variables than its interface shows. Its @implementation (test_runtime_threads.m) is not in
   the file with its subclasses (test_runtime.m): the compiler lays them out as if the hidden variables were not there,
   and puts their first ones into the space which it believes to be free behind `shown`. */

#ifndef APEKITTEN_TESTS_HIDDEN_IVARS_H
#define APEKITTEN_TESTS_HIDDEN_IVARS_H

#import <Foundation/Foundation.h>

@interface TestHiddenIvars : NSObject {
@public
    BOOL shown;
}
- (void)fillHidden:(uint8_t)byte;
- (BOOL)hiddenIs:(uint8_t)byte;
@end

#endif /* APEKITTEN_TESTS_HIDDEN_IVARS_H */
