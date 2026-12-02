// The matrix of the System V AMD64 classes of arguments and results
// (section 3.2.3). One compiler builds the callees, the other the callers:
// tools/modustool/build/c_abi_matrix_test.odin loads the two builds, and
// each calls the other through the addresses of the table of callees.
//
// Each case is a struct type and a count of fillers before it. A filler is
// a long and a double, so the struct finds the general and the XMM
// registers full in turn: a struct that does not fit in the registers that
// are left goes whole on the stack, and the long and the double after it
// take a register again. The struct types have no padding: each byte of
// them is a value.

#include "pair.c"

typedef unsigned char u8;
typedef unsigned short u16;
typedef unsigned long u64;

// Each type: its name and its fields. I is INTEGER, F and D are SSE, M is
// mixed, and a size past 16 bytes is MEMORY.
#define STRUCT_TYPES(X) \
  X(I1, u8 v[1];) \
  X(I2, u16 v;) \
  X(I3, u8 v[3];) \
  X(I4, u32 v;) \
  X(I5, u8 v[5];) \
  X(I6, u16 v[3];) \
  X(I7, u8 v[7];) \
  X(I8, u32 low; u32 high;) \
  X(I9, u8 v[9];) \
  X(I10, u16 v[5];) \
  X(I11, u8 v[11];) \
  X(I12, u32 v[3];) \
  X(I13, u8 v[13];) \
  X(I14, u16 v[7];) \
  X(I15, u8 v[15];) \
  X(I16, u64 a; u64 b;) \
  X(F4, float v;) \
  X(F8, float v[2];) \
  X(D8, double v;) \
  X(F12, float v[3];) \
  X(F16, float v[4];) \
  X(D16, double a; double b;) \
  X(FD16, float a; float b; double c;) \
  X(M8, float f; u32 i;) \
  X(M8B, u8 c[4]; float f;) \
  X(M12, u32 i; float a; float b;) \
  X(M16A, double d; u64 i;) \
  X(M16B, u64 i; double d;) \
  X(M16C, float a[3]; u32 i;) \
  X(M16D, double d; u8 c[8];) \
  X(N16, struct { float a; float b; } pair; u64 i;) \
  X(U4, union { float f; u32 i; } v;) \
  X(I17, u8 v[17];) \
  X(I24, u64 v[3];) \
  X(D24, double v[3];)

#define DEFINE_TYPE(NAME, FIELDS) typedef struct NAME { FIELDS } NAME;
STRUCT_TYPES(DEFINE_TYPE)

// The fillers before the struct: a long and a double for each count.
#define FILLERS_0
#define FILLERS_1 FILLERS_0 long a0, double b0,
#define FILLERS_2 FILLERS_1 long a1, double b1,
#define FILLERS_3 FILLERS_2 long a2, double b2,
#define FILLERS_4 FILLERS_3 long a3, double b3,
#define FILLERS_5 FILLERS_4 long a4, double b4,
#define FILLERS_6 FILLERS_5 long a5, double b5,
#define FILLERS_7 FILLERS_6 long a6, double b6,
#define FILLERS_8 FILLERS_7 long a7, double b7,

#define FILLER_VALUES_0
#define FILLER_VALUES_1 FILLER_VALUES_0 1000L, 0.25,
#define FILLER_VALUES_2 FILLER_VALUES_1 1037L, 1.25,
#define FILLER_VALUES_3 FILLER_VALUES_2 1074L, 2.25,
#define FILLER_VALUES_4 FILLER_VALUES_3 1111L, 3.25,
#define FILLER_VALUES_5 FILLER_VALUES_4 1148L, 4.25,
#define FILLER_VALUES_6 FILLER_VALUES_5 1185L, 5.25,
#define FILLER_VALUES_7 FILLER_VALUES_6 1222L, 6.25,
#define FILLER_VALUES_8 FILLER_VALUES_7 1259L, 7.25,

#define MIX_FILLERS_0(H)
#define MIX_FILLERS_1(H) MIX_FILLERS_0(H) H = mix_word(H, (u64)a0); H = mix_word(H, (u64)(b0 * 4));
#define MIX_FILLERS_2(H) MIX_FILLERS_1(H) H = mix_word(H, (u64)a1); H = mix_word(H, (u64)(b1 * 4));
#define MIX_FILLERS_3(H) MIX_FILLERS_2(H) H = mix_word(H, (u64)a2); H = mix_word(H, (u64)(b2 * 4));
#define MIX_FILLERS_4(H) MIX_FILLERS_3(H) H = mix_word(H, (u64)a3); H = mix_word(H, (u64)(b3 * 4));
#define MIX_FILLERS_5(H) MIX_FILLERS_4(H) H = mix_word(H, (u64)a4); H = mix_word(H, (u64)(b4 * 4));
#define MIX_FILLERS_6(H) MIX_FILLERS_5(H) H = mix_word(H, (u64)a5); H = mix_word(H, (u64)(b5 * 4));
#define MIX_FILLERS_7(H) MIX_FILLERS_6(H) H = mix_word(H, (u64)a6); H = mix_word(H, (u64)(b6 * 4));
#define MIX_FILLERS_8(H) MIX_FILLERS_7(H) H = mix_word(H, (u64)a7); H = mix_word(H, (u64)(b7 * 4));

#define FILLER_COUNTS(X, NAME) X(NAME, 0) X(NAME, 1) X(NAME, 2) X(NAME, 3) X(NAME, 4) X(NAME, 5) X(NAME, 6) X(NAME, 7) X(NAME, 8)

#define HASH_START 1469598103934665603UL

static u64 mix_byte(u64 hash, u8 byte) {
  return (hash ^ byte) * 1099511628211UL;
}

static u64 mix_word(u64 hash, u64 word) {
  for (int i = 0; i < 8; i++)
    hash = mix_byte(hash, (u8)(word >> (i * 8)));
  return hash;
}

static u64 mix_bytes(u64 hash, const void *start, int size) {
  const u8 *bytes = (const u8 *)start;
  for (int i = 0; i < size; i++)
    hash = mix_byte(hash, bytes[i]);
  return hash;
}

static void fill(void *start, int size, int seed) {
  u8 *bytes = (u8 *)start;
  for (int i = 0; i < size; i++)
    bytes[i] = (u8)(seed + i * 7);
}

// Three callees for each case: one struct, two structs, and a struct as the
// result. Each callee mixes every argument that it reads.
#define DEFINE_CALLEES(NAME, COUNT) \
  static u64 take_##NAME##_##COUNT(FILLERS_##COUNT NAME s, long tail_long, double tail_double) { \
    u64 hash = HASH_START; \
    MIX_FILLERS_##COUNT(hash) \
    hash = mix_bytes(hash, &s, (int)sizeof s); \
    hash = mix_word(hash, (u64)tail_long); \
    return mix_word(hash, (u64)(tail_double * 4)); \
  } \
  static u64 take_two_##NAME##_##COUNT(FILLERS_##COUNT NAME s, NAME t, long tail_long, double tail_double) { \
    u64 hash = HASH_START; \
    MIX_FILLERS_##COUNT(hash) \
    hash = mix_bytes(hash, &s, (int)sizeof s); \
    hash = mix_bytes(hash, &t, (int)sizeof t); \
    hash = mix_word(hash, (u64)tail_long); \
    return mix_word(hash, (u64)(tail_double * 4)); \
  } \
  static NAME give_##NAME##_##COUNT(FILLERS_##COUNT NAME s, long tail_long, double tail_double) { \
    u64 hash = HASH_START; \
    MIX_FILLERS_##COUNT(hash) \
    hash = mix_word(hash, (u64)tail_long); \
    hash = mix_word(hash, (u64)(tail_double * 4)); \
    u8 *bytes = (u8 *)&s; \
    for (int i = 0; i < (int)sizeof s; i++) \
      bytes[i] ^= (u8)(hash >> ((i % 8) * 8)); \
    return s; \
  }

// The callers of a case: each takes the address of a callee of the other
// build, and gives the hash of what the callee gave. The fourth kind passes
// the result straight to a call with stack arguments: the caller moves rsp
// before it copies the result, so a result that the callee left in its own
// dead frame comes out wrong.
#define DEFINE_CALLERS(NAME, COUNT) \
  static u64 call_take_##NAME##_##COUNT(void *callee) { \
    NAME s; \
    fill(&s, (int)sizeof s, 11 + COUNT * 3); \
    return ((u64 (*)(FILLERS_##COUNT NAME, long, double))callee)(FILLER_VALUES_##COUNT s, 777L, 2.75); \
  } \
  static u64 call_take_two_##NAME##_##COUNT(void *callee) { \
    NAME s, t; \
    fill(&s, (int)sizeof s, 13 + COUNT * 5); \
    fill(&t, (int)sizeof t, 101 + COUNT); \
    return ((u64 (*)(FILLERS_##COUNT NAME, NAME, long, double))callee)(FILLER_VALUES_##COUNT s, t, 778L, 3.75); \
  } \
  static u64 call_give_##NAME##_##COUNT(void *callee) { \
    NAME s; \
    fill(&s, (int)sizeof s, 17 + COUNT * 3); \
    NAME r = ((NAME (*)(FILLERS_##COUNT NAME, long, double))callee)(FILLER_VALUES_##COUNT s, 779L, 4.75); \
    return mix_bytes(HASH_START, &r, (int)sizeof r); \
  } \
  static u64 mix_given_##NAME##_##COUNT(NAME r, NAME s) { \
    return mix_bytes(mix_bytes(HASH_START, &r, (int)sizeof r), &s, (int)sizeof s); \
  } \
  static u64 call_give_pass_##NAME##_##COUNT(void *callee) { \
    NAME s; \
    fill(&s, (int)sizeof s, 19 + COUNT * 3); \
    return mix_given_##NAME##_##COUNT(((NAME (*)(FILLERS_##COUNT NAME, long, double))callee)(FILLER_VALUES_##COUNT s, 780L, 5.75), s); \
  }

// One line for each type: the preprocessor of chibicc copies the tokens of
// an expansion at each rescan, so one expansion for all the types would
// take more memory than its arena holds. A line that is missing leaves the
// tables below with a name that no function has.
#define DEFINE_CASES(NAME) FILLER_COUNTS(DEFINE_CALLEES, NAME) FILLER_COUNTS(DEFINE_CALLERS, NAME)
DEFINE_CASES(I1)
DEFINE_CASES(I2)
DEFINE_CASES(I3)
DEFINE_CASES(I4)
DEFINE_CASES(I5)
DEFINE_CASES(I6)
DEFINE_CASES(I7)
DEFINE_CASES(I8)
DEFINE_CASES(I9)
DEFINE_CASES(I10)
DEFINE_CASES(I11)
DEFINE_CASES(I12)
DEFINE_CASES(I13)
DEFINE_CASES(I14)
DEFINE_CASES(I15)
DEFINE_CASES(I16)
DEFINE_CASES(F4)
DEFINE_CASES(F8)
DEFINE_CASES(D8)
DEFINE_CASES(F12)
DEFINE_CASES(F16)
DEFINE_CASES(D16)
DEFINE_CASES(FD16)
DEFINE_CASES(M8)
DEFINE_CASES(M8B)
DEFINE_CASES(M12)
DEFINE_CASES(M16A)
DEFINE_CASES(M16B)
DEFINE_CASES(M16C)
DEFINE_CASES(M16D)
DEFINE_CASES(N16)
DEFINE_CASES(U4)
DEFINE_CASES(I17)
DEFINE_CASES(I24)
DEFINE_CASES(D24)

// The table of callees and the results list the calls in one order: for
// each type, for each count of fillers, take, take_two, give, then give
// with its result passed on.
#define CALLEE_ENTRIES(NAME, COUNT) (void *)take_##NAME##_##COUNT, (void *)take_two_##NAME##_##COUNT, (void *)give_##NAME##_##COUNT, (void *)give_##NAME##_##COUNT,
#define CALLEE_ENTRIES_OF_TYPE(NAME, FIELDS) FILLER_COUNTS(CALLEE_ENTRIES, NAME)
#define CALLER_ENTRIES(NAME, COUNT) call_take_##NAME##_##COUNT, call_take_two_##NAME##_##COUNT, call_give_##NAME##_##COUNT, call_give_pass_##NAME##_##COUNT,
#define CALLER_ENTRIES_OF_TYPE(NAME, FIELDS) FILLER_COUNTS(CALLER_ENTRIES, NAME)

typedef u64 (*Caller)(void *callee);

static void *const callees[] = {STRUCT_TYPES(CALLEE_ENTRIES_OF_TYPE)};
static const Caller callers[] = {STRUCT_TYPES(CALLER_ENTRIES_OF_TYPE)};

// The count of calls of the matrix: the length of the table of callees and
// of the results.
long abi_matrix_count(long unused) {
  (void)unused;
  return (long)(sizeof callers / sizeof callers[0]);
}

// Writes the address of each callee into the table at table_address.
long abi_matrix_callees(long table_address) {
  void **table = (void **)table_address;
  long count = abi_matrix_count(0);
  for (long i = 0; i < count; i++)
    table[i] = callees[i];
  return count;
}

// The record of a run: the table of callees of the other build, and the
// results, one for each call.
typedef struct Matrix_Run {
  void **callees;
  u64 *results;
} Matrix_Run;

// Calls each callee of the table with the callers of this build.
long abi_matrix_run(long record_address) {
  Matrix_Run *run = (Matrix_Run *)record_address;
  long count = abi_matrix_count(0);
  for (long i = 0; i < count; i++)
    run->results[i] = callers[i](run->callees[i]);
  return count;
}

// The case of pair.c, which this build compiles alone.
long abi_pair(long unused) {
  (void)unused;
  return formula_main(0, 0);
}
