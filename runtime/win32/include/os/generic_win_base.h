/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Stands in front of libdispatch's os/generic_win_base.h, which is written for Microsoft's C library: it declares
 * mode_t and pthread_attr_t, both of which MinGW has, with other types. Put this directory before libdispatch's on the
 * include path.
 */

#include <sys/types.h>

#ifndef HAVE_MODE_T
#define HAVE_MODE_T 1
#endif
#define pthread_attr_t _cr_dispatch_pthread_attr_t
#include_next <os/generic_win_base.h>
#undef pthread_attr_t
