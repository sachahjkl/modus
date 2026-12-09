type: Added

**Single-disk GPT boot, production `modustool install`, and in-OS Install Modus wizard.** Added freestanding stdlib-ready `Partition_Window` slicing in `gpt_disk`, live GPT `GUID_MODUS_STORE` auto-slicing in VirtIO-blk and NVMe `block` drivers, single-disk discovery in `root`, real block-device support (`S_ISBLK`/`BLKGETSIZE64`, `/proc/mounts` & `--yes-wipe-device` safety guards, 4 MiB streaming copy) in `modustool install`, and the 4-step Lucide-icon `Install Modus` desktop wizard (`Alt+D` → `installer`).
