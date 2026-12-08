# Linux workstation guest

## Purpose

A principal runs interactive Linux terminal tools (`vim`, `htop`, `tmux`, `bash`) and graphical Linux applications (such as Chromium) inside an isolated Linux guest process on `modus`, with zero device drivers in the kernel. This intent file records the exact current capabilities, the concrete workstation gaps, and the bounded bridges that connect a Linux guest to `ghostty_vt`, the compositor surface model, and physical GPU passthrough.

## Constraints

- **Kernel boundary.** The kernel (`src/modulus/`) runs `Guest_Run` over the process's nested page table ([guest.md](guest.md)). Every virtual device, terminal parser, framebuffer bridge, and PCI/IOMMU validator runs in user space.
- **No ambient host paths or heap.** Guest images come from the process's private store verified by BLAKE3 (`Guest_Store_Image_Spec`). All runtime buffers are bounded and paid from the process's budget.
- **Copy-then-check across guest memory.** Every descriptor, framebuffer dimension, dirty rectangle, and virtio ring index from the guest is copied once and validated before use.
- **No silent drops.** Full input queues refuse whole keys instead of dropping bytes mid-sequence.

## Current capabilities (audit)

1. **64-bit Linux boot and SMP (`src/modules/system/linux/`, `src/library/modus/contract/guest_os/`):**
   - Loads a 64-bit Linux bzImage and `newc` cpio `initial_archive` from the private store `linux`.
   - Prepares the Linux zero page, initial page tables, GDT, command line, and a budget-capped ACPI MADT (`APIC`) table at guest physical `0x1_0000` with round-robin multi-vCPU scheduling (`Guest_Smp_Runtime`).
   - Emulates legacy COM1 serial (kernel log -> system log), 8259 PIC, 8254 PIT timer, MSRs, debug registers, and self-modifying page writes under `W^X` switching mappings.
2. **VirtIO-MMIO devices (`src/library/modus/contract/guest_os/virtio_mmio.fm`, `src/modules/system/linux/workstation_bus.fm`):**
   - `virtio-console` (`hvc0`, `0xD000_0000`, IRQ 5): interactive character I/O and `SIGWINCH` window resize notifications.
   - `virtio-blk` (`src/modules/system/linux/virtio_blk.fm`, `0xD000_3000`, IRQ 9): read-only or read-write 512-byte sector disk (`VIRTIO_ID_BLOCK = 2`, `IN`, `OUT`, `FLUSH`, `GET_ID`) with strict bounds checks and fail-closed descriptor validation.
   - `virtio-net` (`src/modules/system/linux/virtio_net.fm`, `0xD000_4000`, IRQ 12): VirtIO-Net 1.0 Ethernet device (`VIRTIO_ID_NET = 1`, `VIRTIO_NET_F_MAC`, `VIRTIO_NET_F_STATUS`, 12-byte `virtio_net_hdr_v1`, RX queue 0 + TX queue 1) with bounded host-side Ethernet frame rings (`linux_net_tx_pop` / `linux_net_rx_push`).
   - `virtio-gpu` 2D (`src/modules/system/linux/virtio_gpu.fm`, `0xD000_5000`, IRQ 14): VirtIO-GPU 2D device (`VIRTIO_ID_GPU = 16`, controlq 0 + cursorq 1) implementing `GET_DISPLAY_INFO`, `RESOURCE_CREATE_2D`, `RESOURCE_ATTACH_BACKING`, `RESOURCE_DETACH_BACKING`, `RESOURCE_UNREF`, `SET_SCANOUT`, `TRANSFER_TO_HOST_2D`, and `RESOURCE_FLUSH` wired directly into `Linux_Gui_Surface` with RGBA/BGRA pixel conversion.
3. **Interactive terminal bridge (`src/modules/system/linux/vt_bridge.fm`):**
   - Bridges raw `hvc0` bytes into `ghostty_vt.Vt_Emulator` ([ghostty_vt.md](ghostty_vt.md)) with 256-color and 24-bit RGB SGR, cursor movement, alternate screen buffer (`?1049h`/`?1049l`), scrollback, bracketed paste (`?2004h`/`?2004l`), UTF-8 decoding, and synchronized `SIGWINCH` resize.
4. **Shared-framebuffer GUI surface bridge (`src/modules/system/linux/gui_surface.fm`):**
   - Validates guest-supplied linear framebuffer geometry (`BGRA8888`/`XRGB8888`, page-aligned backing size, overflow-safe stride) and tracks clamped dirty-rectangle damage with a monotonic present generation counter for presenting Linux GUI windows into a `modus` surface.

## Identified gaps for a full Linux workstation

1. **Live `network` service pump for `virtio-net`:** `virtio_net.fm` provides the VirtIO-Net 1.0 MMIO device and host Ethernet frame rings (`linux_net_tx_pop` / `linux_net_rx_push`); connecting those rings to Modus's `network` service under an explicit network grant remains to be wired at runtime.
2. **Compositor window surface pump for `virtio-gpu`:** `virtio_gpu.fm` renders into `Linux_Gui_Surface` and commits damage rectangles; connecting `Linux_Gui_Surface` to a dedicated Modus compositor window surface for graphical Linux tiles remains to be wired at runtime.
3. **Store-backed persistent disk object in `linux`:** `virtio_blk.fm` supports read-write disk images; attaching a persistent private-store disk object (`rootfs`) at boot in `linux/main.fm` remains to be wired.
4. **Live PCIe GPU passthrough to Linux guest:** Physical GPU assignment requires VFIO-style BAR/MSI-X validation and AMD-Vi IOMMU DMA domain binding (validated by `gpu_device/passthrough.fm`) wired to kernel nested page table MMIO mappings and interrupt injection.

## Chosen form

- **VT bridge in `linux`.** `Linux_Vt_Bridge` owns a fixed-arena `ghostty_vt.Vt_Emulator` alongside `linux`'s `Pending_Input` queue so full-screen TUIs (`vim`, `htop`) preserve screen state, colors, alternate screen, and bracketed paste without changing the minimal bootstrap `terminal` module.
- **Shared-framebuffer surface descriptor in `linux`.** `Linux_Gui_Surface` validates guest framebuffer geometry and accumulates clamped dirty rectangles in a double-buffered present protocol so either a guest `virtio-gpu` scanout or a Wayland/X11 shared-memory proxy can present frames into a `modus` window without per-frame allocation.

## Refused forms

- **Putting a Wayland or X11 server in the kernel.** Display protocols belong in user-space processes; the kernel provides only memory objects and `Guest_Run`.
- **Stripping escape sequences in `Console_Line` for TUI workloads.** Line-oriented stripping breaks full-screen editors and monitors (`vim`, `htop`).
- **Implicit network or host filesystem access for the guest.** Every disk, network endpoint, or GPU device assigned to a Linux guest requires an explicit grant.

## Subtle points

- A resize of the `linux` window updates both `ghostty_vt.vt_resize` and `guest_os.linux_machine_console_resize` so the emulator grid and Linux's `TIOCGWINSZ` / `SIGWINCH` stay in lockstep.
- A paste when the guest enabled bracketed paste (`?2004h`) must be framed atomically with `\x1b[200~` and `\x1b[201~`; if the pending input queue lacks room for the whole framed sequence, it is refused whole without partial emission.
- Framebuffer stride and total byte size are checked with 64-bit overflow guards before computing any pixel offset from guest-supplied damage rectangles.

## State

Built: 64-bit Linux boot, multi-vCPU SMP with ACPI MADT, `virtio-console` (`hvc0`), `virtio-blk` (`virtio_blk.fm`), `virtio-net` 1.0 (`virtio_net.fm`), `virtio-gpu` 2D (`virtio_gpu.fm`), `Linux_Workstation_Bus` MMIO dispatch + IRQ routing + cmdline registration (`workstation_bus.fm`), `Linux_Vt_Bridge` over `ghostty_vt`, and `Linux_Gui_Surface` shared-framebuffer/damage bridge with adversarial host tests. Left: runtime wiring of `linux_net_tx_pop`/`linux_net_rx_push` to Modus's `network` service, runtime binding of `Linux_Gui_Surface` to a compositor tile surface, attaching a store-backed `rootfs` object to `virtio-blk`, and live kernel-wired PCIe GPU passthrough.
