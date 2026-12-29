_Static_assert(__STDC_VERSION__ >= 201710L, "The project asks for C17");

// This is in Fast.S.
extern const char fast_text[];

const char *old_text(void) { return fast_text; }

int old_standard(void) { return (int)(__STDC_VERSION__ / 100); }
