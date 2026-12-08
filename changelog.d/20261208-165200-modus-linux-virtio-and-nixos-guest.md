type: Added

**`modus-linux` NixOS workstation guest and VirtIO-Blk/Net/GPU 2D VMM devices.** Added `virtio-blk`, `virtio-net`, and `virtio-gpu` 2D MMIO v2 device models (wired to `Linux_Gui_Surface`) in `src/modules/system/linux/`, plus the `packages.x86_64-linux.modus-linux-guest` NixOS 26.05 workstation guest image (`/etc/os-release` `ID=modus-linux`, `nix`, `fastfetch` with Modus logo, `chromium`, `cage` Wayland).
