type: Added

**Formula module builds for all 187 Modus modules**: `modustool build --formula-modules` and the `formula_modules` QEMU test now compile and validate every freestanding module under `src/modules/` (50 system services, 12 libraries including zero-rebase `.Library` modules `drawing`, `text_rendering`, and `store_library`, 6 applications including `doom`, 59 demonstrations including `fault_ring`, `imports`, and `gears`, and 60 tests) in topological parallel waves, booting a signed 100% Formula user-space image (all 159 boot-image modules plus Formula `BOOTX64.EFI`) live in QEMU.
