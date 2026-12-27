/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Minimal aarch64 objc_msgSend trampoline.
 * Preserves all integer/FP argument registers across objc_runtime_lookup(self, _cmd)
 * and tail-calls the resolved IMP.
 */
.text
.align 4
.global objc_msgSend
.type objc_msgSend, %function
/* On aarch64 a struct return uses x8 for the result address and the receiver stays in x0,
 * so objc_msgSend_stret is the same entry point as objc_msgSend. */
.global objc_msgSend_stret
.type objc_msgSend_stret, %function

objc_msgSend_stret:
objc_msgSend:
    /* If self (x0) == nil, return 0 */
    cbz     x0, .Lnil_receiver

    /* Save frame pointer, link register, x0-x8, and q0-q7 */
    stp     x29, x30, [sp, #-224]!
    mov     x29, sp
    stp     x0, x1, [sp, #16]
    stp     x2, x3, [sp, #32]
    stp     x4, x5, [sp, #48]
    stp     x6, x7, [sp, #64]
    str     x8, [sp, #80]
    stp     q0, q1, [sp, #96]
    stp     q2, q3, [sp, #128]
    stp     q4, q5, [sp, #160]
    stp     q6, q7, [sp, #192]

    /* x0 = self, x1 = _cmd -> returns IMP in x0 */
    bl      objc_runtime_lookup
    mov     x16, x0

    /* Restore all argument registers and stack frame */
    ldp     q6, q7, [sp, #192]
    ldp     q4, q5, [sp, #160]
    ldp     q2, q3, [sp, #128]
    ldp     q0, q1, [sp, #96]
    ldr     x8, [sp, #80]
    ldp     x6, x7, [sp, #64]
    ldp     x4, x5, [sp, #48]
    ldp     x2, x3, [sp, #32]
    ldp     x0, x1, [sp, #16]
    ldp     x29, x30, [sp], #224

    /* Tail-call IMP */
    br      x16

.Lnil_receiver:
    mov     x0, #0
    movi    v0.2d, #0
    ret

.size objc_msgSend, .-objc_msgSend

/* What objc_runtime_lookup gives for a message which another object is to get (-forwardingTargetForSelector:): the same
 * message again, with self = objc_runtime_forward(self, _cmd) */
.global _objc_msgForward
.type _objc_msgForward, %function
_objc_msgForward:
    stp     x29, x30, [sp, #-224]!
    mov     x29, sp
    stp     x0, x1, [sp, #16]
    stp     x2, x3, [sp, #32]
    stp     x4, x5, [sp, #48]
    stp     x6, x7, [sp, #64]
    str     x8, [sp, #80]
    stp     q0, q1, [sp, #96]
    stp     q2, q3, [sp, #128]
    stp     q4, q5, [sp, #160]
    stp     q6, q7, [sp, #192]

    bl      objc_runtime_forward
    str     x0, [sp, #16]

    ldp     q6, q7, [sp, #192]
    ldp     q4, q5, [sp, #160]
    ldp     q2, q3, [sp, #128]
    ldp     q0, q1, [sp, #96]
    ldr     x8, [sp, #80]
    ldp     x6, x7, [sp, #64]
    ldp     x4, x5, [sp, #48]
    ldp     x2, x3, [sp, #32]
    ldp     x0, x1, [sp, #16]
    ldp     x29, x30, [sp], #224
    b       objc_msgSend

.size _objc_msgForward, .-_objc_msgForward

/*
 * objc_msgSendSuper(struct objc_super *super, SEL _cmd, ...): looks _cmd up in super->super_class and calls
 * the IMP with self = super->receiver. A nil super or receiver returns zero.
 */
.macro MSGSEND_SUPER name, stret_name, lookup
.global \name
.type \name, %function
.global \stret_name
.type \stret_name, %function

\stret_name:
\name:
    cbz     x0, .Lnil_super\@
    ldr     x9, [x0]
    cbz     x9, .Lnil_super\@

    stp     x29, x30, [sp, #-224]!
    mov     x29, sp
    stp     x0, x1, [sp, #16]
    stp     x2, x3, [sp, #32]
    stp     x4, x5, [sp, #48]
    stp     x6, x7, [sp, #64]
    str     x8, [sp, #80]
    stp     q0, q1, [sp, #96]
    stp     q2, q3, [sp, #128]
    stp     q4, q5, [sp, #160]
    stp     q6, q7, [sp, #192]

    /* x0 = super, x1 = _cmd -> returns IMP in x0 */
    bl      \lookup
    mov     x16, x0

    ldp     q6, q7, [sp, #192]
    ldp     q4, q5, [sp, #160]
    ldp     q2, q3, [sp, #128]
    ldp     q0, q1, [sp, #96]
    ldr     x8, [sp, #80]
    ldp     x6, x7, [sp, #64]
    ldp     x4, x5, [sp, #48]
    ldp     x2, x3, [sp, #32]
    ldp     x0, x1, [sp, #16]
    ldp     x29, x30, [sp], #224

    /* self = super->receiver */
    ldr     x0, [x0]
    br      x16

.Lnil_super\@:
    mov     x0, #0
    movi    v0.2d, #0
    ret

.size \name, .-\name
.endm

MSGSEND_SUPER objc_msgSendSuper, objc_msgSendSuper_stret, objc_runtime_lookup_super

#ifdef OBJC_SUPER2
/* objc_msgSendSuper2 (the Apple runtime, which clang calls for [super ...]): the objc_super holds the class where
 * the method is defined, and the lookup starts at its superclass */
MSGSEND_SUPER objc_msgSendSuper2, objc_msgSendSuper2_stret, objc_runtime_lookup_super2
#endif
