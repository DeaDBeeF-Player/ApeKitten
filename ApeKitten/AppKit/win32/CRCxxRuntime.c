/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What the C++ files of the backend (COM classes behind a C interface) can ask of a C++ runtime, which is not linked:
 * only __cxa_pure_virtual. A COM interface is an abstract class; where its constructor is not inlined (-O0), the
 * constructor stores the vtable of the interface, whose pure virtual entries point at this function. Nothing calls
 * it: an object which is complete has the vtable of its own class.
 */
#ifdef _WIN32

#include <stdlib.h>

void __cxa_pure_virtual(void);

void __cxa_pure_virtual(void) {
    abort();
}

#endif
