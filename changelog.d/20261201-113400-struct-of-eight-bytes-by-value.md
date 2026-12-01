type: Fixed

**A struct of 8 bytes passed by value in C**: C code that passes an 8-byte struct by value before other arguments now gets the right arguments. `chibicc` gives each argument the registers that clang gives it, for structs and unions of 1 to 16 bytes of integers, floats or both, also when the registers run out at that argument.
