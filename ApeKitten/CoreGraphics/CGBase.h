/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_COREGRAPHICS_CGBASE_H
#define APEKITTEN_COREGRAPHICS_CGBASE_H

#import <Foundation/NSGeometry.h>

#ifndef CG_EXTERN
#ifdef __cplusplus
#define CG_EXTERN extern "C" __attribute__((visibility("default")))
#else
#define CG_EXTERN extern __attribute__((visibility("default")))
#endif
#endif

/* (Apple's headers spell it __nullable, which clang knows only for Apple's targets) */
#ifndef cg_nullable
#define cg_nullable _Nullable
#endif

#endif /* APEKITTEN_COREGRAPHICS_CGBASE_H */
