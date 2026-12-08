type: Added

**Modus disk installer**: added freestanding `modus:contract/gpt_disk` (Protective MBR, primary/backup GPT headers with IEEE CRC32, and fail-closed read-back validation) and `modustool install` to format bootable UEFI GPT disks with a 256 MiB FAT32 A/B boot ESP, Modus Store partition, and optional `modus-linux` rootfs partition.
