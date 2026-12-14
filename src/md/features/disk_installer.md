# Modus disk installer

## Purpose

A raw FAT32 volume boots in QEMU, but a real machine or persistent virtual disk needs a standard GUID Partition Table (GPT) layout. A single disk must carry a UEFI System Partition with A/B boot image slots, a dedicated Modus Store partition for persistent storage, and an optional Linux filesystem partition for `modus-linux`.

This feature adds a freestanding GPT layout and validation contract in `src/library/modus/contract/gpt_disk/gpt.fm` and a host disk-image installer command (`modustool install`) in `tools/modustool/commands/install.fm`.

## Constraints

- **Freestanding and zero-heap contract.** `modus:contract/gpt_disk` compiles `"contextless"` with no dynamic allocator and imports only `modus:contract/byte_order`. The kernel, storage service, and host tools share one GPT encoder and validator.
- **Standard UEFI GPT layout.** Every installed disk contains:
  - LBA 0: Protective MBR with one `0xEE` partition entry covering LBAs `1 .. min(total_sectors - 1, 0xFFFF_FFFF)` and boot signature `0xAA55`.
  - LBAs 1..33: Primary GPT Header (`"EFI PART"`, revision `0x00010000`, 92 bytes) and 128-entry Primary Partition Entry Array (128 bytes per entry, 32 sectors).
  - Partition 1 (EFI System Partition, `GUID_EFI_SYSTEM`, default 384 MiB, starting at LBA 2048): FAT32 filesystem containing `\EFI\BOOT\BOOTX64.EFI`, `boot.image`, `boot_a.image`, `boot_b.image`, and `boot_slot.txt` (`A\n`).
  - Partition 2 (Modus Store, `GUID_MODUS_STORE`): zero-initialized raw partition ready for the storage service to format on first boot.
  - Partition 3 (optional `modus-linux`, `GUID_LINUX_FILESYSTEM`): present when `--linux-rootfs=<path>` is given, holding the raw ext4 rootfs image.
  - Last 33 LBAs (`total_sectors - 33 .. total_sectors - 1`): Backup Partition Entry Array followed by Backup GPT Header at `total_sectors - 1`.
- **1 MiB alignment.** Every partition starts on a 2048-sector (1 MiB) boundary. Partition 1 starts at LBA 2048.
- **Strict fail-closed validation.** `gpt_validate` and `gpt_validate_regions` verify the protective MBR, primary and backup GPT signatures, header sizes, LBA cross-links (`my_lba` and `alternate_lba`), usable LBA bounds, IEEE 802.3 CRC32 checksums of both headers and both partition arrays, byte equality between primary and backup partition arrays, partition bounds, alignment, and non-overlap. Any violation returns a specific `Gpt_Problem` enum value.
- **Bounded memory for large disks.** Writing or validating a multi-gigabyte disk or block device must not map the whole disk into RAM.

## Chosen form

### Disk access in the desktop window

The installer test signs three resources: `install_target` is the exact 20-byte VirtIO identifier of a fresh disposable disk. `install_efi` is the EFI program of a separate desktop build. `install_image` gives the byte offset and length of its embedded signed image as two little-endian 64-bit words. The builder checks the complete byte sequence. A successful compiler exit without a new EFI program cannot reuse an old output. Embedding the installer image itself would be circular. Only the machine principal can use this test image. The ordinary desktop and the USB live image grant no target.

The EFI check reads the source image one page at a time. The native producer already holds its inputs and EFI program. A second full copy can exhaust the build arena even when the embedded bytes match.

The installer boots its own Lex profile. Its signed payload contains the
ordinary desktop once. The installer needs neither a second source catalog
nor the applications and assets that it installs. Size the ESP from the EFI
program and three image copies. Grow the default disk by the same amount
as the ESP so the store keeps its planned space.

Root reserves the test scratch slot for the installer, excludes bridges and the data disk, and starts only the built-in block driver there. The identifier follows the grant into the driver. Before matching the identifier, capacity, whole-disk access, write access and flush support, the driver refuses data transfers. A physical installer needs independent evidence of boot device identity. A signed virtual test target cannot establish that fact on an arbitrary computer.

The worker publishes the target list once. Selection plans an EFI partition and a store. Each review starts unchecked. Only a separate erase action submits the layout. The worker checks the same disk again, including its capacity, and requires every block of the disposable disk to be zero. The window defers close until the result arrives.

The window registers pending changes before submitting the layout. If a close arrives during installation, it answers immediately with Close_Not_Kept. The trusted dialog lets the principal return or force a close. A silent wait can exceed the compositor deadline. Flush the EFI files before writing either GPT copy, then flush again before verification.

The window starts at 384 MiB to match the host installer, clamped to the disk and payload. The lower bound includes directories, the selector, all files and FAT32 overhead. The upper bound leaves the store its minimum size and excludes reserved FAT cluster numbers. The 64 MiB buttons step by one sixth of the default and stop at either exact bound.

The window borrows an immutable list of granted targets. Its length is the only disk count. The window draws whole rows that fit in the card. A click uses the first row and geometry of the displayed frame, so scrolling never turns a gap into a target. Wheel input changes only the view. A new list clears the previous selection and confirmation.

The installation worker writes byte ranges through a single attached block buffer. GPT sectors and FAT clusters can share a 4096-byte block. Preserve both unmodified edges by reading partial blocks before writing them. Bound each request by the attached buffer, the device limit and the remaining bytes. After the last write, flush the disk and read every range again. Clear the transfer buffer before each verification read. A successful boot cannot prove that the two slot files match the source: the EFI program starts its embedded image.

On request, the block service reads the VirtIO identifier with GET_ID.
Ordinary Info requests need no identifier and cause no device access.
The installer must match the signed identifier byte for byte, including
the zero padding of the 20-byte field. Missing or incomplete evidence
cannot identify a target. Only a writable whole disk with nonzero capacity
and negotiated Flush qualifies. A partition window reports its own capacity
and never qualifies, even when its disk has the expected identifier.
This check neither grants access nor writes a test block.

A timeout during the partition probe stops the service. Reusing the page before the device returns its descriptor can mix the last probe and the first identifier. A read must return every requested byte and the status byte. A short read cannot supply the edges of a partial write.

The service takes ownership of a new region handle received through its ring, even on refusal. Detach releases the current region after the final completion. A client that loses a completion ends its session. Service exit releases any remaining handles.

### Freestanding contract (`src/library/modus/contract/gpt_disk/gpt.fm`)

- **Mixed-endian UEFI GUIDs.** `Gpt_Guid` is `[16]u8`. `gpt_guid_make` packs `(data1: u32, data2: u16, data3: u16, data4: [8]u8)` in UEFI mixed-endian order. Standard type constants are `GUID_EFI_SYSTEM` (`C12A7328-F81F-11D2-BA4B-00A0C93EB93B`), `GUID_MODUS_STORE` (`4D4F4455-5353-544F-5245-4449534B0001`), and `GUID_LINUX_FILESYSTEM` (`0FC63DAF-8483-4772-8E79-3D69D8477DE4`).
- **IEEE 802.3 CRC32.** `crc32_ieee` computes the standard reflected polynomial `0xEDB88320` checksum with no heap and no global mutable state.
- **Deterministic layout planner.** `gpt_plan_layout` takes total disk sectors, a disk GUID, and up to `GPT_MAX_PARTITIONS` partition specs. A spec with `sectors > 0` gets its exact sector count (rounded up to 2048 sectors for the next partition start). At most one trailing or explicitly sized flexible spec with `sectors == 0` claims the remaining usable sectors up to `last_usable_lba`.
- **Region-based and full-buffer I/O.** `gpt_write_table_regions` and `gpt_validate_regions` operate on two fixed slices: the 34-sector head (`GPT_HEAD_BYTES = 17408`) and the 33-sector tail (`GPT_TAIL_BYTES = 16896`). `gpt_write_tables` and `gpt_validate` wrap these for in-memory disk slices used by tests.

### NVMe store access

Controller startup permits reads of the partition tables only. It grants no blocks to the storage service.
The service can format an empty store, so a failed probe must never expose the namespace as a raw disk.
Require a protective MBR, matching primary and backup GPT copies and a `GUID_MODUS_STORE` partition with at least one complete block.
Expose only complete blocks within that partition. If any check or read fails, stop before announcing readiness.

### Installed FAT32 volume (`modus:install_esp`)

The host and the system use the same encoder. The caller supplies a planned
or validated GPT partition, immutable EFI and boot image bytes, and separate
scratch space. Preflight checks the partition type, sector range, FAT32 field
widths, file sizes and cluster budget before the installer truncates an image
or writes a GPT. The writer repeats these checks before the first callback.

One sector of scratch suffices. Larger buffers batch whole sectors. Contiguous
chains let the encoder derive both FAT copies from file boundaries without
storing either table. The callback consumes each extent synchronously at a
byte offset from the start of the disk. Partial file sectors have zero padding
so the caller never reads past a file. A refusal stops the stream
immediately. The caller owns disk access, synchronization and verification.

### Host disk installer (`tools/modustool/commands/install.fm`)

- **CLI interface.** `modustool install --out=<path> [--size-mib=N] [--boot-image=<path>] [--efi=<path>] [--linux-rootfs=<path>]`.
- **Default inputs.** When `--efi` or `--boot-image` are omitted, the installer locates the built `BOOTX64.EFI` and `boot.image` artifacts under `build/`.
- **FAT32 ESP with VFAT long file names.** Partition 1 is formatted as FAT32 sized to the exact ESP partition sector count with `HiddenSectors = 2048`. Pure 8.3 paths (`EFI/BOOT/BOOTX64.EFI`) use standard 32-byte directory entries. Long filenames (`boot.image`, `boot_a.image`, `boot_b.image`, `boot_slot.txt`) emit standard VFAT LFN entries paired with unique 8.3 short aliases and valid LFN checksums.
- **Direct file writes.** The installer creates or opens the target file, sets its size, writes the head and tail GPT regions, writes the FAT32 ESP at byte offset `esp.first_lba * 512`, leaves Partition 2 zeroed, streams `--linux-rootfs` into Partition 3 when given, and re-reads the head and tail regions through `gpt_validate_regions` before returning success.

### Update of the ESP (`--update-esp`)

`modustool install --out=<path> --update-esp` opens an existing disk with no create and no truncate, validates its GPT, requires a `GUID_EFI_SYSTEM` Partition 1 followed by a `GUID_MODUS_STORE` Partition 2, and formats only Partition 1 again. The GPT tables and Partition 2 are never written, so the kept settings survive. A plain `install` truncates the target and erases the store: use `--update-esp` to ship a new boot image.

## Refused forms

- **Shelling out to `sgdisk`, `parted`, or `mkfs.vfat`.** External partitioning tools break hermetic builds and duplicate logic that the OS itself needs in freestanding code.
- **Allocating the entire disk image in one arena buffer.** A 512 MiB or 4 GiB disk would exhaust or waste host memory and fail on block devices. Writing the GPT regions, ESP, and optional rootfs at their LBA offsets keeps memory usage bounded.
- **Shortening ESP filenames to 8.3-only names.** Keeping `boot.image`, `boot_a.image`, `boot_b.image`, and `boot_slot.txt` matches the A/B boot slot specification while remaining valid FAT32 for UEFI firmware and Linux mounts.

## Subtle points and hazards

The host checks a fresh virtual disk independently of the ESP writer. It reads both GPT regions and requires only the ESP followed by the Store. It checks the FAT32 geometry, both tables and the directory names, including the VFAT checksums. The installer allocates consecutive, disjoint chains. Checking each link and each end against the input sizes prevents two equal slots from sharing clusters. The host compares all three images, the EFI program and the slot selector in bounded chunks. A successful boot alone cannot prove that the inactive slot is intact.

- **FAT32 minimum cluster count.** A FAT32 volume must have at least 65,525 data clusters (about 33 MiB at 1 sector per cluster, or 256 MiB at 4 sectors per cluster). For a 256 MiB ESP, 1 sector per cluster yields ~516,000 clusters with two 4,096-sector FATs (4 MiB total), which keeps cluster addressing simple and matches `boot_volume.fm`.
- **Inclusive GPT `EndingLBA`.** GPT partition entries store `EndingLBA` inclusively (`sector_count = last_lba - first_lba + 1`), unlike half-open byte slices. Every overlap and size check must account for the `+ 1`.
- **Backup GPT array precedes Backup GPT header.** At the tail of the disk, LBAs `total_sectors - 33 .. total_sectors - 2` hold the 128 partition entries, and `total_sectors - 1` holds the Backup GPT Header. Swapping their order makes firmware reject the backup table.

## State

Built: freestanding contract `src/library/modus/contract/gpt_disk/gpt.fm` with unit tests in `src/library/modus/contract/gpt_disk/gpt_test.fm`, and `modustool install` in `tools/modustool/commands/install.fm` with unit tests in `tools/modustool/tests/` and end-to-end headless QEMU/OVMF boot verification.
