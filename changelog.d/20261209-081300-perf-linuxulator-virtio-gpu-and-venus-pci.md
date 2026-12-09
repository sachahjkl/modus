type: Changed

**Linuxulator 11x–13x speedup, `virtio_gpu` linear backing cursor, and PCI Venus host backend**: wired `software_machine.Block_Cache`, packed 32-byte `Tlb_Entry`, and pre-decoded `Fast_Decoded_Op` (5.52–6.56 MIPS to 62.6–81.7 MIPS on real GCC/Clang/Formula ELF64 binaries); replaced quadratic `O(rows * pages)` scatter-gather scans and `row_scratch` bounces in `virtio_gpu` with `O(rows + pages)` monotonic cursor direct copies; and wired `Venus_Pci_Backend` over live PCI VirtIO-GPU `control_exchange` in `gpu_device`.
