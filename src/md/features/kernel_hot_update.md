# Kernel hot-update

## Purpose

Live state-preserving hot-update replaces the running `modulus` microkernel image in place without rebooting the machine or stopping user processes. Every live process, thread, register frame, memory object, handle, budget, and monotonic clock continues across the transition.

## Constraints

- **Freestanding and zero-heap.** Both the handoff contract (`modus:contract/kernel_handoff`) and the kernel integration (`src/modulus/hot_update.fm`) run `"contextless"` with no allocator and no host APIs.
- **Explicit binary layout.** Every record of the handoff format uses fixed-size little-endian fields, 8-byte alignment, explicit reserved fields, and compile-time `#assert` checks on `size_of` and `offset_of` so old and new kernel images agree bit-for-bit.
- **Fail-closed verification.** The new kernel refuses any handoff buffer whose magic, version, total size, table bounds, alignment, cross-references, frame-run disjointness, or BLAKE3-256 digest fails validation.
- **Rollback safety.** Any failure during preparation (bad module header, hash mismatch, insufficient handoff buffer, invalid state) or restoration aborts cleanly before live kernel tables or user physical pages change. No user process is killed on a failed update.
- **Zero forbidden SIMD in the kernel.** Digest computation uses the scalar incremental BLAKE3 hasher (`blake3.hasher_make`, `blake3.hasher_update`, `blake3.hasher_finish`) rather than the SSE2 multi-chunk path so `modulus` stays free of forbidden SIMD instructions.

## Chosen form

### Binary handoff format (`MODKHND1` v1)

The handoff buffer lives in a contiguous physical memory region. Its format is registered in `modus:contract/format_header` as `Format.Kernel_Handoff` with magic `"MODKHND1"` and version `1`.

1. **`Kernel_Handoff_Header` (256 bytes):**
   - `format_header.Header` (`"MODKHND1"`, version `1`), `flags` (must be `0`), and `total_bytes`.
   - `old_kernel_hash` and `new_kernel_hash` (32-byte BLAKE3-256 digests).
   - `handoff_timestamp_ns`, `tsc_offset`, `boot_ns`, and `cycle_frequency` for monotonic clock continuity.
   - Six `Table_Span` descriptors (`offset`, `count`, `reserved`) for processes, threads, memory objects, handles, budgets, and physical frame runs.
   - `payload_digest` (32-byte BLAKE3-256 digest) at the end of the header, computed over the header with `payload_digest` zeroed followed by every byte of the payload up to `total_bytes`.

2. **Flat tables (8-byte aligned, non-overlapping):**
   - `Handoff_Process`: `slot`, `serial`, root page table `cr3`, `budget_index`, `flags`, `state`, `name_length`, and `name`.
   - `Handoff_Thread`: `slot`, `process_slot`, `state`, `kernel_ring_phys`, `kernel_ring_pages`, and saved x86-64 `Handoff_Registers` (`rip`, `rsp`, `rflags`, `rax`..`r15`, `fs_base`, `gs_base`).
   - `Handoff_Memory_Object`: `object_id`, `flags`, `base_phys`, `page_count`, `refcount`, `budget_id`, and `serial`.
   - `Handoff_Handle`: `process_slot`, `handle_index`, `kind`, `generation`, `rights`, `target_id`, and `count`.
   - `Handoff_Budget`: `budget_id`, `parent_id`, `memory_pages_limit`, `memory_pages_used`, `memory_pages_reserved`, `cpu_quota`, and `elastic` (`0` or `1`).
   - `Handoff_Frame_Run`: `base_pfn`, `page_count`, and `owner_kind` (`Kernel_Old`, `Kernel_New`, `User_Process`, `Free`, `Handoff_Buffer`).

3. **Fail-closed contract procedures:**
   - `handoff_serialize` checks all inputs and buffer capacity, zeroes the output span, writes the header and tables, and seals `payload_digest`.
   - `handoff_validate` checks header magic and version, reserved fields, `total_bytes`, table alignment/bounds/disjointness, BLAKE3-256 digest, enum ranges, duplicate IDs, cross-references (`thread.process_slot`, `handle.process_slot`, `process.budget_index`, `memory_object.budget_id`), and frame-run bounds/disjointness.
   - `handoff_parse_tables` runs `handoff_validate` first and returns typed slices only on `.None`.

### Kernel integration (`src/modulus/hot_update.fm`)

- **`hot_update_prepare`**: validates the candidate new kernel module header (`format_header.header_read(..., .Module_File)`) and verifies its BLAKE3-256 digest against the expected `new_kernel_hash` before touching live scheduling state. It then quiesces other processors (`processor_sync`), snapshots live budgets, processes, threads, memory objects, handles, and physical frame runs into the physical handoff buffer, and seals the `MODKHND1` payload. On any error, it clears the handoff buffer and returns without stopping any process.
- **`hot_update_trampoline_prepare` / `hot_update_trampoline_cleanup`**: validates trampoline arguments and re-validates the `MODKHND1` payload before allocating a 4 KiB physical trampoline page and a dedicated 4-level identity page-table subtree (`trampoline_cr3`, PDPT, PD, PT). It copies the 20-byte position-independent x86-64 trampoline stub (`kh.TRAMPOLINE_AMD64_CODE`) into the trampoline page through the direct map and installs a single read-only, supervisor-only, executable identity mapping (`PAGE_PRESENT`, no `PAGE_WRITE`, no `PAGE_USER`, no `PAGE_NO_EXECUTE`) into both `trampoline_cr3` and `new_kernel_cr3`. On any error or pre-jump rollback, `hot_update_trampoline_cleanup` removes the lower-half entry from `new_kernel_cr3` and frees all five frames.
- **`hot_update_execute`**: performs final fail-closed invariant checks on the trampoline descriptor and re-validates the `MODKHND1` handoff buffer before quiescing other processors, loading `trampoline_cr3`, and jumping to the identity-mapped trampoline page. The trampoline disables interrupts (`cli`), switches `CR3` to `new_kernel_cr3`, switches `RSP` to `new_kernel_stack`, loads `(handoff_phys, handoff_bytes)` into `(RDI, RSI)`, zeroes `RBP`, and jumps to `new_kernel_entry`.
- **`hot_update_restore` / `hot_update_trampoline_teardown`**: validates the physical handoff buffer through `handoff_parse_tables` and verifies every table fits the new kernel's capacities before mutating any kernel table. On failure, it aborts with zero partial mutation (rollback safety). On success, it restores monotonic clock parameters, budgets, memory objects, processes (retaining existing `cr3` page tables without touching user physical pages), handles, and threads (reopening each kernel ring through the direct map), marks `Kernel_Old` physical frame runs reclaimable via `frames_free_held`, populates a structured `kh.Hot_Update_Complete` record, and logs a structured `boot_log_row` with the old hash, new hash, and preserved process and thread counts. `hot_update_trampoline_teardown` removes the lower-half identity mapping from the new kernel's `kernel_table` and flushes the trampoline TLB entry.

## Refused forms

- **Cold reboot.** Rebooting discards all running processes, open connections, and in-memory state.
- **Killing user processes.** Stopping and restarting processes breaks state preservation and loses live work.
- **Unverified handoff.** Trusting a handoff buffer without magic, version, structural, cross-reference, and BLAKE3-256 verification would allow silent corruption of page tables, handles, or register frames.
- **Pointer-bearing or heap-allocated handoff.** Virtual addresses of the old kernel are not valid in the new kernel; the handoff must be flat physical-address records with zero heap allocation.
- **Mutating live tables before validation.** Writing partial state before verifying the full buffer and capacities makes rollback impossible.
- **SSE2 BLAKE3 in the kernel.** Calling `blake3.hash` on x86-64 pulls in SSE2 vector instructions that violate the kernel zero-SIMD invariant.

## Subtle points

- **CR3 and physical frame ownership.** User address spaces keep their existing lower-half page tables (`cr3`) and physical pages untouched. The new kernel updates only the shared upper-half kernel mappings in each restored `cr3` when switching to the new kernel image; user pages are never copied or zeroed during handoff.
- **Monotonic clock continuity.** The old kernel records `handoff_timestamp_ns`, `tsc_offset`, `boot_ns`, and `cycle_frequency`. The new kernel restores `cycle_frequency` and monotonic time base from these values so deadlines, elapsed durations, and `time_milliseconds` never jump backward.
- **Old-kernel frame reclamation.** Physical frames marked `Kernel_Old` are returned to the free-frame allocator only after all tables are restored and verified. Frames marked `User_Process`, `Kernel_New`, and `Handoff_Buffer` remain reserved until their respective owners release them.
- **W^X and SMEP trampoline isolation.** The trampoline page is mapped at its physical address with `PAGE_PRESENT` only (no `PAGE_WRITE`, no `PAGE_USER`, no `PAGE_NO_EXECUTE`). Mapping only that single 4 KiB page keeps W^X intact, satisfies SMEP (supervisor-only), and avoids exposing the direct map as executable.
- **Digest self-inclusion.** `payload_digest` sits at the final 32 bytes of `Kernel_Handoff_Header`. Both serializer and validator feed `[0 ..< PAYLOAD_DIGEST_OFFSET]`, 32 zero bytes, and `[HEADER_SIZE ..< total_bytes]` into the scalar BLAKE3 hasher so every header field except the digest itself is authenticated.

## State

Built: `format_header.Format.Kernel_Handoff` (`"MODKHND1"` v1), the freestanding `modus:contract/kernel_handoff` serializer, validator, table parser, `Hot_Update_Complete` record, `TRAMPOLINE_AMD64_CODE` stub, unit and stateful end-to-end swap tests, and the `modulus` prepare/trampoline/execute/restore/reclaim integration in `src/modulus/hot_update.fm`.

Left: full-machine QEMU live hot-update boot test exercising the hardware jump across two compiled kernel images.
