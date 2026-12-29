/* Adds up numbers, sixteen at a time if there are enough. */
#include "Macros.h"
#if defined(__arm64__)

.macro add_four sum, numbers
    uaddw   \sum\().2d, \sum\().2d, \numbers\().2s
    uaddw2  \sum\().2d, \sum\().2d, \numbers\().4s
.endm

.text
FUNCTION(fast_sum)
    movi    v0.2d, #0           // the total
    movi    v5.2d, #0
1:  cmp     x1, #16
    b.lo    2f
    ld1     {v1.4s, v2.4s, v3.4s, v4.4s}, [x0], #64
    add_four v0, v1
    add_four v5, v2
    add_four v0, v3
    add_four v5, v4
    sub     x1, x1, #16
    b       1b
2:  add     v0.2d, v0.2d, v5.2d
    addp    d0, v0.2d
    fmov    x2, d0
3:  cbz     x1, 4f              ; the ones that are left
    NEXT(w3, x0)
    add     x2, x2, x3
    sub     x1, x1, #1
    b       3b
4:  mov     x0, x2
    ret

.section __TEXT,__const
.globl _fast_text
_fast_text: .asciz "Made with \"assembly\"; 100%"

#else
#error This is only for iPhones
#endif
.subsections_via_symbols
