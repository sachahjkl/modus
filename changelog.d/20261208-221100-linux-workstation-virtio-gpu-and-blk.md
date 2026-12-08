type: Added

**Live in-Modus Linux workstation (`virtio-gpu` tiled window + `virtio-blk` DMA)**: wired `virtio-gpu` 2D into `linux` so Wayland/Chromium guests open as native tiled Modus windows alongside the `linux` terminal, added Modus `block`-ring DMA (`guest_disk.fm`) with `MODUSLNX` boot-pack parsing and streaming `virtio-blk`, added `AuthenticAMD` x86-64-v2 CPUID support for `glibc-2.44`/Chromium, and removed the 3px blue line at the top of the unlock backdrop.
