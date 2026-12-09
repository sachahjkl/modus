type: Changed

**Desktop, terminal, disk CRC, and software CPU optimizations**: replaced per-pixel divisions in `wallpaper_render_gradient` with 32.32 fixed-point stepping (5.6x faster at 1080p), added fast printable-ASCII bulk runs and overlap-safe `copy()` scrolling to `ghostty_vt` (5.4x faster, 55.5 MiB/s), upgraded `gpt_disk.crc32_ieee` to Slice-by-4 (17.0x faster, 1,530 MiB/s), and expanded `software_machine` `Fast_Decoded_Op` with binary-split dispatch (reaching 86–116 MIPS on real GCC/Clang/Formula ELF64 binaries).
