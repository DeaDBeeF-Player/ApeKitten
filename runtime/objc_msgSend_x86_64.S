/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Minimal x86_64 (System V) objc_msgSend trampolines.
 * Preserves all argument registers across the method lookup and tail-calls the resolved IMP, so stack
 * arguments stay where the caller put them.
 *
 * Argument registers: rdi, rsi, rdx, rcx, r8, r9, xmm0-xmm7; al is the number of vector registers used by a
 * variadic call; r10 is the static chain. Only the 128-bit xmm part of vector arguments is preserved: methods
 * taking __m256 or __m512 arguments are not supported.
 *
 * Which entry point clang calls (-fobjc-runtime=gnustep-2.0) depends on the return type:
 *   objc_msgSend        everything not listed below (also _Complex long double, with a nil check in the caller)
 *   objc_msgSend_stret  struct returned in memory: rdi = result, rsi = self, rdx = _cmd
 *   objc_msgSend_fpret  long double
 * A nil receiver returns zero.
 */
#ifdef __CET__
#include <cet.h>
#else
#define _CET_ENDBR
#endif

/* integer registers (8 * 8 bytes) and xmm0-xmm7 (8 * 16 bytes); a multiple of 16 keeps the stack aligned */
#define FRAME_SIZE 192

/* Calls lookup(self_reg, cmd_reg) with every argument register saved, then jumps to the returned IMP. */
.macro LOOKUP_AND_JUMP lookup, self_reg, cmd_reg, super_reg=
    pushq   %rbp
    .cfi_def_cfa_offset 16
    .cfi_offset %rbp, -16
    movq    %rsp, %rbp
    .cfi_def_cfa_register %rbp
    subq    $FRAME_SIZE, %rsp

    movdqa  %xmm0, 0(%rsp)
    movdqa  %xmm1, 16(%rsp)
    movdqa  %xmm2, 32(%rsp)
    movdqa  %xmm3, 48(%rsp)
    movdqa  %xmm4, 64(%rsp)
    movdqa  %xmm5, 80(%rsp)
    movdqa  %xmm6, 96(%rsp)
    movdqa  %xmm7, 112(%rsp)
    movq    %rax, 128(%rsp)
    movq    %rdi, 136(%rsp)
    movq    %rsi, 144(%rsp)
    movq    %rdx, 152(%rsp)
    movq    %rcx, 160(%rsp)
    movq    %r8, 168(%rsp)
    movq    %r9, 176(%rsp)
    movq    %r10, 184(%rsp)

    /* returns the IMP in rax */
    movq    \self_reg, %rdi
    movq    \cmd_reg, %rsi
    call    \lookup@PLT
    movq    %rax, %r11

    movdqa  0(%rsp), %xmm0
    movdqa  16(%rsp), %xmm1
    movdqa  32(%rsp), %xmm2
    movdqa  48(%rsp), %xmm3
    movdqa  64(%rsp), %xmm4
    movdqa  80(%rsp), %xmm5
    movdqa  96(%rsp), %xmm6
    movdqa  112(%rsp), %xmm7
    movq    128(%rsp), %rax
    movq    136(%rsp), %rdi
    movq    144(%rsp), %rsi
    movq    152(%rsp), %rdx
    movq    160(%rsp), %rcx
    movq    168(%rsp), %r8
    movq    176(%rsp), %r9
    movq    184(%rsp), %r10

    movq    %rbp, %rsp
    popq    %rbp
    .cfi_def_cfa %rsp, 8
    .cfi_restore %rbp

    /* objc_msgSendSuper: the register held the objc_super pointer, self is its first field */
    .ifnb \super_reg
    movq    (\super_reg), \super_reg
    .endif

    /* Tail-call IMP */
    jmpq    *%r11
.endm

/* Zero in every register a value can be returned in, except x87. */
.macro CLEAR_RETURN_REGISTERS
    xorl    %eax, %eax
    xorl    %edx, %edx
    xorps   %xmm0, %xmm0
    xorps   %xmm1, %xmm1
.endm

.macro ENTRY name
    .p2align 4
    .globl  \name
    .type   \name, @function
\name:
    .cfi_startproc
    _CET_ENDBR
.endm

.macro END name
    .cfi_endproc
    .size   \name, .-\name
.endm

.text

ENTRY objc_msgSend
    testq   %rdi, %rdi
    jz      1f
    LOOKUP_AND_JUMP objc_runtime_lookup, %rdi, %rsi
1:
    CLEAR_RETURN_REGISTERS
    ret
END objc_msgSend

ENTRY objc_msgSend_stret
    testq   %rsi, %rsi
    jz      1f
    /* the separate lookup gives an unrecognized selector handler which expects the result address first */
    LOOKUP_AND_JUMP objc_runtime_lookup_stret, %rsi, %rdx
1:
    /* the result address is returned in rax; the size of the result is not known here, the caller zeroes it */
    movq    %rdi, %rax
    ret
END objc_msgSend_stret

ENTRY objc_msgSend_fpret
    testq   %rdi, %rdi
    jz      1f
    LOOKUP_AND_JUMP objc_runtime_lookup, %rdi, %rsi
1:
    CLEAR_RETURN_REGISTERS
    fldz
    ret
END objc_msgSend_fpret

/* objc_msgSendSuper(struct objc_super *super, SEL _cmd, ...): looks _cmd up in super->super_class and calls the
 * IMP with self = super->receiver. A nil super or receiver returns zero. */
ENTRY objc_msgSendSuper
    testq   %rdi, %rdi
    jz      1f
    cmpq    $0, (%rdi)
    je      1f
    LOOKUP_AND_JUMP objc_runtime_lookup_super, %rdi, %rsi, %rdi
1:
    CLEAR_RETURN_REGISTERS
    ret
END objc_msgSendSuper

/* rdi = result, rsi = super, rdx = _cmd */
ENTRY objc_msgSendSuper_stret
    testq   %rsi, %rsi
    jz      1f
    cmpq    $0, (%rsi)
    je      1f
    LOOKUP_AND_JUMP objc_runtime_lookup_super_stret, %rsi, %rdx, %rsi
1:
    movq    %rdi, %rax
    ret
END objc_msgSendSuper_stret

#ifdef OBJC_SUPER2
/* objc_msgSendSuper2 (the Apple runtime, which clang calls for [super ...]): the objc_super holds the class where
 * the method is defined, and the lookup starts at its superclass */
ENTRY objc_msgSendSuper2
    testq   %rdi, %rdi
    jz      1f
    cmpq    $0, (%rdi)
    je      1f
    LOOKUP_AND_JUMP objc_runtime_lookup_super2, %rdi, %rsi, %rdi
1:
    CLEAR_RETURN_REGISTERS
    ret
END objc_msgSendSuper2

ENTRY objc_msgSendSuper2_stret
    testq   %rsi, %rsi
    jz      1f
    cmpq    $0, (%rsi)
    je      1f
    LOOKUP_AND_JUMP objc_runtime_lookup_super2_stret, %rsi, %rdx, %rsi
1:
    movq    %rdi, %rax
    ret
END objc_msgSendSuper2_stret
#endif

/* Without this the linker gives the whole binary an executable stack, and glibc refuses to dlopen it. */
.section .note.GNU-stack, "", @progbits
