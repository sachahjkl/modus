type: Added

**Formula boot program and live Formula module test**: `modustool build --formula-boot` compiles `BOOTX64.EFI` with Formula and `formula:pe` without Odin, NASM, or `lld-link`, and `modustool test formula_boot` boots Modus from that UEFI image in QEMU/OVMF and runs Formula's `answer.module` (`42`) in an isolated call host over `module_files`.
