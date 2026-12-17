# SIMD dispatch in one executable

A portable executable starts at its build level. Calling an annotated procedure is a promise by its caller:
the processor implements the whole level and the system saves its registers. Check `std:simd.host_isa()`
outside the loop. CPUID alone cannot establish that the system saves the upper lanes. Never run XGETBV
before checking OSXSAVE. Requiring the full level also covers scalar instructions that optimization selects.

`std:simd.host_levels()` derives both x86 levels from the cached ISA. The fuzzer runs each supported
level. The compiler caps `--cpu native` at v3 even on v4 hosts. The seed lacks CPUID and XGETBV
intrinsics. Its `compiler.HAS_SIMD` is false, so the bootstrap compiler uses the amd64 baseline.
Its command line accepts no CPU selection.

`@(simd_bytes = width)` takes an integer parameter of the specialization or a literal: 16, 32 or 64.
On amd64 these widths select x86-64, x86-64-v3 and x86-64-v4. Use an explicit lane count such as
`#simd[width / 4]f32`. The program-wide type of `#simd[auto]` must stay stable across calls.
Use pointers or scalar arguments at the boundary. The attribute selects code, not a new calling convention.
The ARMv8-A target includes NEON. Reuse the four-pixel kernels with 16-byte vectors.
The arm64 backend legalizes their operations and stops after register allocation.

A specialized body needs its own view of the machine from lowering through selection. The cached IR type of
a wide vector depends on that machine. Neither that cache nor the shared inline forms can cross the boundary.
Keep the checked tables shared and the machine local to lowering. Never change the machine of another worker.
The compiler does not clone a call graph or infer a CPU guard from a condition.
A variant keeps separate multiply and add operations. Implicit fusion changes the rounding on wider machines.
