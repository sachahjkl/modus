type: Added

**Live state-preserving microkernel hot-update**: added freestanding `modus:contract/kernel_handoff` (`MODKHND1` v1 with BLAKE3-256 verification) and `src/modulus/hot_update.fm` (`hot_update_prepare` / `hot_update_restore`) to swap the Modus kernel live while preserving running processes, thread registers, CR3 page tables, memory objects, handles, budgets, and monotonic time with fail-closed rollback.
