type: Added

**`modustool install --update-esp` keeps the settings of an installed disk.** The flag rewrites only the boot partition (`BOOTX64.EFI`, `boot.image`, `boot_a.image`, `boot_b.image`, `boot_slot.txt`) of an existing installed disk or device. It leaves the Modus Store partition unchanged, so the kept settings survive an update. Without the flag, `install` still writes a new disk and erases the store.
