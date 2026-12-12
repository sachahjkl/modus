# Vectors in the IR

Status: **Decided on 2026-12-09 (the recommendation that the owner approved), implemented for every `#simd` type. Amended on 2026-12-10 by step 3 of [backends.md](backends.md): the lowering writes each vector operation with no question to the machine, and the amd64 legalization computes each lane of one that SSE2 lacks. Amended the same day: the amd64 selection computes the product of 32-bit lanes below x86-64-v3.** Part of step 2 of [one_ir.md](one_ir.md): the `#simd` code of `std:strings`, `std:text/utf8`, `std:simd` and the tests took the AST backend because the IR knew only a few vector forms.

## Purpose

- **Each `#simd` construct lowers to the IR**, so a procedure with vectors takes the one path, and the passes (inlining, SROA, GVN) see it.
- **No vector program gets slower than with the AST backend.** That backend computes most SIMD builtins lane by lane through the frame; it uses one SSE2 instruction only for `simd_lanes_eq`, the bit operations, `simd_add` and `simd_extract_msbs`.

## The representation

- **A `#simd` type of 16 bytes is one `Vector_128` value**, for each lane type: 8-, 16-, 32- and 64-bit integers, `bool` (a byte), `f32` and `f64`. 32 and 64 bytes are `Vector_256` and `Vector_512` where the machine has registers of that width (`Machine.vector_bytes`: `--cpu x86-64-v3` and `v4` on amd64), with the lane types that the selector has today. This is the one machine fact of the lowering ([backends.md](backends.md), "The machine fact that stays in the lowering").
- **Each vector operation carries its lane type** (`operand_c` of `Vector_Value`, `Vector_Broadcast`, `Vector_Mask`). The selector reads the lane width there, never from the vector type: one `Vector_128` holds sixteen bytes or two `f64`.
- **A mask has the lanes of the mask type** of the checker (`simd_mask_vector_type`: `u8`, `u16`, `u32` or `u64` lanes of the width of the compared lanes), each lane all ones or zero, as the AST backend writes it.

## Two forms

- **A vector operation** is one `Vector_Value`: add, subtract, multiply, divide of float lanes, and, or, xor, and-not, and equal of integer lanes. The lowering writes it for each lane type, with no question to the machine. The legalization of the machine computes each lane of an operation that its selection has no instruction for ([backends.md](backends.md), "The legalization"): on amd64, the product of 8- and 64-bit lanes and the equality of 64-bit lanes. Below x86-64-v3 the amd64 selection computes the product of 32-bit lanes in registers, with two `pmuludq`, four `pshufd` and one `punpckldq` ([backends.md](backends.md), "The product of 32-bit lanes on amd64"), so the vectorizer also takes the loops of `[]i32` and `[]u32` products. `Vector_Mask` gives the bit of each lane (`simd_extract_msbs`, `bits` of an integer vector): `pmovmskb` for bytes, `packsswb` then `pmovmskb` for 16-bit lanes, `movmskps` and `movmskpd` for 32- and 64-bit lanes.
- **A lane form** for every other builtin: the lowering writes each source vector to a slot, computes each lane with scalar IR (the same compare, select or shift as the scalar code), writes each result lane, and loads the result vector. This is what the AST backend does today, so it is not slower; SROA can then keep the lanes in registers. A vector operation replaces a lane form only with a measure that shows the gain.
- **The decomposition is in the lowering or in the legalization**, never in the selector. The lowering writes the lane form of a construct that the IR has no vector operation for, the same on each machine; the legalization writes the lane form of a vector operation that the machine lacks, before the release passes, so SROA cleans both. The selector stays a selector ([one_ir.md](one_ir.md), "Decisions"): it writes a fixed sequence of registers for one operation, as the product of 32-bit lanes below x86-64-v3, but no lane through memory.

## The semantics, as the AST backend defined them

- **`simd_lanes_lt`, `_le`, `_gt`, `_ge`, `_ne`** compare signed or unsigned as the lane type says, floats as floats, and give a lane of all ones or zero.
- **`simd_shl` and `simd_shr`** take a count for each lane. A count at or past the lane width gives zero, or the sign in each bit for `simd_shr` of a signed lane.
- **`simd_extract_msbs` and `bits`** of `bool` lanes test each lane against zero; of integer lanes, they take the top bit.
- **`simd_shuffle`** takes constant lane indices into the two sources (the second from `lanes`).
- **`simd_select`** takes each lane from the second argument where the mask lane is not zero, else from the third.
- **`a < b` and the other comparison operators** give a `#simd[N]bool`: one byte for each lane, 1 where the lanes compare true. `==` and `!=` on sixteen byte lanes are native (`pcmpeqb`, then `and` or `and-not` with a broadcast of 1); the others are lane forms. A result of fewer than 16 bytes is an aggregate.
- **`-v` and `~v`** are native: `~v` is an xor with all ones, `-v` is `0 - v` on integer lanes and an xor of the sign bit on float lanes, as the AST backend does with `pxor`.
- **A slot of a lane form has the size of its vector**: 16 bytes, or the 32 and 64 bytes of a wider register (`lower_vector_slot`). Until 2026-12-10, `op=` and the result of a call took a slot of 16 bytes for any vector, so a vector of 32 or 64 bytes overwrote the frame (`tests/vector_legalization_wide.fm`).
- **The counts of `simd_shl` and `simd_shr` keep their own lane type**, also in a vector narrower than 16 bytes (`#simd[4]u8`), which is an aggregate in memory.

## Calls

- **A vector crosses a call as an aggregate in memory.** `sysv_classify_type` gives a `#simd` the class MEMORY, and the AST backend passes it so; `type_is_register_value` keeps the IR on the same convention. A vector parameter arrives as an in-memory `Parameter`, a vector result returns through `sret`, and a call that returns a vector writes a slot that the caller loads (`call_returns_in_memory`).

## Other forms

- **A vector literal** writes each lane into a zeroed slot and loads the vector (`lower_vector_literal`); `{}` and `---` give a broadcast of zero (`lower_vector_zero`).
- **A vector constant** is an aggregate constant in read-only data: one `Vector_Load` at its `Global_Address`.
- **`transmute` of a 16-byte aggregate to a vector** goes through a slot.
- **`[N]T = scalar`** fills each element when `N` is at most 64 (`ARRAY_FILL_MOST_ELEMENTS`).
- **An operator with no vector operation in the IR** (an integer division with the check of each lane, a shift, a saturating operator) is a lane form of the lowering ([ir_expressions.md](ir_expressions.md), "Subtleties"). A product of any lane width is one `Vector_Value`, which the legalization expands where the machine has no instruction for it.

## Vectors with no IR type

A `#simd` type that is not 16 bytes, nor 32 bytes under `--cpu x86-64-v3` or 64 bytes under `v4` with the lane types of the selector (`#simd[4]u8`, `#simd[8]u8`, `#simd[2]u16`, `#simd[4]bool`, `#simd[8]i32` and `#simd[16]i16` without `--cpu`), has no `Ir_Type`.

- **Decision: it is memory, and each operation on it is the lane form, lane by lane.** Its bytes live in a slot, a parameter or a return buffer, as any aggregate (`type_is_in_memory`), and the calling conventions pass it in memory already. A literal writes each lane (the path of an array), `transmute` copies its bytes, and a copy is a `Copy`. An operation reads each lane of each source with scalar IR and writes each lane of the result, as the lane form above does for a vector of 16 bytes.
- **Refused: two `Vector_128` halves for 32 bytes without AVX2.** Each pass and the selector would need a pair of values for one vector, as for 128-bit integers; the lane form needs nothing new and SROA can still keep its lanes in registers. A native form replaces it only with a measure that shows the gain.
- **Refused: widening a small vector to 16 bytes.** The lanes past the type would need a value at each operation, and a `bits` or a `reduce` would read them.

## One lane form for each builtin

- **Each lane form works on memory** (`lower_simd_lanes_into`, `lower_simd_lanes_scalar`): each source goes to a slot of its own (`lower_vector_operand`, through `lower_expr_into`, so a scalar fills each lane), each lane is the scalar IR of its type, and each result lane goes to the destination. A vector with no IR type writes its own place (`lower_builtin_into`); a vector of 16 bytes writes a slot, then one load (`lower_simd_lanes_value`). One implementation serves both, so the two sizes cannot drift apart.
- **A source has a slot of its own**, so `v = simd_select(m, w, v)` reads each lane of `v` before the result overwrites it.
- **The vector operations stay for 16 bytes**: the bit operations, `simd_extract_msbs` and `bits`, `simd_add`, and `simd_lanes_eq` of integer lanes (`lower_simd_builtin` decides before it reads an operand, so no operand runs twice). The amd64 legalization computes each lane of `simd_lanes_eq` of 64-bit lanes.
- **`bits` and `simd_extract_msbs` in lane form** take the top bit of each lane, read as an integer of the lane width (so a float lane gives its sign), and a `bool` lane counts when it is not zero; bit `i` of the result is lane `i`. The AST backend read 16 bytes for a vector of 8, and gave other bits.
- **`reduce(op, v)`** is the reduction of the builtin that `op` names (`+ * & | ~`; `+` and `*` only for floats), and `min(v)` and `max(v)` of one vector are `simd_reduce_min` and `simd_reduce_max`. The AST backend gave `reduce` a frame of 16 bytes, whatever the size of the vector.

## Conversions

- **A conversion between two vectors with lanes of other types converts each lane** with the scalar conversion of the two element types (`lower_vector_convert_into`): `cast(F4)ints` gives each lane as a float, `cast(Bytes16)wide` keeps the low byte of each lane. The two vectors have the same count of lanes, and either can have no IR type. Before this, `lower_convert` gave a vector of 16 bytes back unchanged when the other vector had the same IR type: `cast(F4)V4{3, 2, 3, 4}` kept the bits of the integers (`tests/vectors.fm`, `converted_lanes`).
- **A scalar to a vector with no IR type fills each lane** (`Wide(0)`, `cast(Wide)x`); to a vector of 16 bytes it stays a `Vector_Broadcast`.
- **A vector to a scalar is an error of the check** (`check_vector_conversion`): it has no lane meaning, and `transmute` gives the bits. The checker accepted `int(v)`; the AST backend gave neither a lane nor the bits.

## The first measure (2026-12-09)

A program that runs `strings.index_byte`, `utf8.is_valid`, `utf8.rune_count` and `strings.count` over 32 MiB of valid UTF-8 text, built in release mode, gives the same output with both compilers: 3,725 M cycles and 9,410 M instructions with the base (c213697), 2,198 M cycles and 5,073 M instructions with the IR forms (−41% and −46%). The inliner can now take these procedures into their callers; it never inlines a procedure that the lowering refuses (`INLINE_CACHE_NEVER`).
