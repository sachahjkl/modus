// The output of the scripting language of the test programs: print writes
// into memory that the caller lends, and a write past its end is cut and
// recorded, never lost in silence (script_output.c).
#ifndef SCRIPT_OUTPUT_H
#define SCRIPT_OUTPUT_H

#include <stddef.h>

void script_output_bind(char *output, size_t output_capacity, char *diagnostic, size_t diagnostic_capacity);
void script_output_write(const char *bytes, size_t count);
void script_diagnostic_write(const char *format, const char *argument);
size_t script_output_length(void);
size_t script_diagnostic_length(void);
int script_output_overflowed(void);

#endif
