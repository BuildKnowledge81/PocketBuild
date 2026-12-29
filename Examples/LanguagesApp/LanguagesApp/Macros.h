// Shared by the assembly in this app.
#define FUNCTION(name) .globl _##name %% .p2align 2 %% _##name:
#define NEXT(register, from) ldr register, [from], #4
