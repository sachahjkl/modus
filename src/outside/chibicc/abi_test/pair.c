// The first case of the matrix: two structs of 8 bytes, each one INTEGER
// eightbyte, before two more arguments. The callee must read the fifth
// argument from %r8, not from the stack.
typedef unsigned int u32;
typedef struct Pair { u32 low; u32 high; } Pair;
static void sum(void *unused, Pair a, Pair b, Pair *low_out, Pair *high_out) {
    (void)unused;
    low_out->low = a.low + b.low;
    high_out->high = a.high + b.high;
}
int formula_main(int argc, char **argv) {
    (void)argc; (void)argv;
    Pair a = {1, 2}; Pair b = {3, 4}; Pair low = {0, 0}; Pair high = {0, 0};
    sum(0, a, b, &low, &high);
    return (int)(low.low * 10 + high.high);   // expected 46
}
