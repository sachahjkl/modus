type: Added

**Microkernel hot-update trampoline and stateful E2E verification**: added 20-byte x86-64 `TRAMPOLINE_AMD64_CODE`, W^X/SMEP-safe identity page tables (`hot_update_trampoline_prepare`/`execute`/`teardown`), fixed-layout `Hot_Update_Complete` record, and stateful v1-to-v2 live swap + rollback verification tests in `kernel_handoff`.
