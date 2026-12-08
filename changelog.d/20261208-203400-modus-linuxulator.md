type: Added

**Modus Linuxulator**: added freestanding `modus:contract/linux_elf` (strict ELF64 parser/loader, SysV `auxv` stack builder, and closed Linux x86-64 syscall ABI enums) and `src/modules/system/linuxulator/` to run static Linux x86-64 ELF binaries directly on Modus storage workspaces and terminal streams without a VM.
