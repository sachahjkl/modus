type: Fixed

**Include `gpu_device` in desktop machine boot images.** `modustool machine desktop` now includes `gpu_device` in `desktop_filter` so the desktop volume binds VirtIO-GPU scanout automatically instead of falling back to linear UEFI GOP VRAM.
