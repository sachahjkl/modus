type: Added

**Full Modus Linuxulator and `modustool run-linux`**: expanded Linuxulator to 107 Linux x86-64 syscalls, `PT_INTERP` dynamic loading, TLB-cached address spaces, `FS:`/`GS:` TLS, file-backed `mmap`/`mremap`, `getdents64`, `poll`/`epoll`, `futex`, signals, `fork`/`clone`/`execve`/`wait4`, and `modustool run-linux [--root=<dir>] [--bench]`, reaching 6.56 MIPS and 1.25M syscalls/sec on real GCC, Clang, and Formula ELF64 binaries.
