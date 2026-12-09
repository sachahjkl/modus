type: Fixed

**Single-threaded `modustool cache-serve` loop for hardened systemd (`MemoryDenyWriteExecute=true`).** Multiplexed TCP, QUIC UDP, and the HTTP status page in one foreground event loop when `modustool cache-serve` runs as a daemon, removing `thread_spawn` (and its `mprotect(PROT_EXEC)` clone trampoline) so `modus-cache.service` runs cleanly without weakening `MemoryDenyWriteExecute=true`.
