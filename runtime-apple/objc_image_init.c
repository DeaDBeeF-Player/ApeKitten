/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Registers the Objective-C data of the image (the program or the shared library) which this file is linked into.
 * clang puts the classes, categories and selector references into sections which are named like C identifiers
 * (objc_classlist, ...), so the linker defines __start_<section> and __stop_<section> for the link unit: the image
 * finds its own data and hands it to the runtime. A plugin which is linked with this file registers itself the
 * same way when it is loaded. The runtime keeps no state which has to be initialized by a constructor, so the order
 * of the constructors of several images does not matter.
 */

#include "objc_private.h"

#define SECTION_RANGE(type, name)                                                                                  \
    extern type __start_##name[] __attribute__((weak, visibility("hidden")));                                     \
    extern type __stop_##name[] __attribute__((weak, visibility("hidden")));

SECTION_RANGE(Class, objc_classlist)
SECTION_RANGE(Class, objc_nlclslist)
SECTION_RANGE(category_t *, objc_catlist)
SECTION_RANGE(category_t *, objc_nlcatlist)
SECTION_RANGE(SEL, objc_selrefs)

/* before the constructors of the application (priority 65535), after those reserved for the implementation */
__attribute__((constructor(101))) static void _objc_image_init(void) {
    struct objc_image_ranges r = {
        __start_objc_classlist, __stop_objc_classlist,
        __start_objc_nlclslist, __stop_objc_nlclslist,
        __start_objc_catlist,   __stop_objc_catlist,
        __start_objc_nlcatlist, __stop_objc_nlcatlist,
        __start_objc_selrefs,   __stop_objc_selrefs,
    };
    _objc_map_images(&r);
}
