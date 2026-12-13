# Linux workstation guest

## Purpose

A principal runs interactive Linux terminal tools (`vim`, `htop`, `tmux`, `bash`) and graphical Linux applications (such as Chromium) inside an isolated Linux guest process on `modus`, with zero device drivers in the kernel. This intent file records the exact current capabilities, the concrete workstation gaps, and the bounded bridges that connect a Linux guest to `ghostty_vt`, the compositor surface model, and physical GPU passthrough.

## Constraints

- **Kernel boundary.** The kernel (`src/modulus/`) runs `Guest_Run` over the process's nested page table ([guest.md](guest.md)). Every virtual device, terminal parser, framebuffer bridge, and PCI/IOMMU validator runs in user space.
- **No ambient host paths or heap.** Guest images come from the process's private store verified by BLAKE3 (`Guest_Store_Image_Spec`). All runtime buffers are bounded and paid from the process's budget.
- **Copy-then-check across guest memory.** Every descriptor, framebuffer dimension, dirty rectangle, and virtio ring index from the guest is copied once and validated before use.
- **No silent drops.** Full input queues refuse whole keys instead of dropping bytes mid-sequence.

## Check the graphical path

A terminal login and a DRM device do not prove that the guest can present a window. Run a native Wayland client under Cage and inspect the desktop scanout. Foot needs neither X11 nor a network connection. Keep the graphical check separate from the shell check so that a text-only guest remains testable.

The scanout contains only client pixels. Let the desktop compositor supply the title bar and place the window according to the workspace layout. A floating override covers adjacent tiles. Client decoration leaves no title bar because Cage runs a full-screen client inside the scanout.

The guest launcher announces the application over hvc0 before Cage starts. Only known application names select titles. Keep the Linux origin visible. Never forward arbitrary guest text to the compositor as a title. The terminal needs a real fixed-width font in the guest image.

Pack the guest output into a fresh MODUSLNX disk. Copy each payload on a block boundary and publish the header last. Stream the root filesystem because the image exceeds the tool arena.

Cage keeps the mode it selected at startup even after a display change. Shift+Enter in the Linux terminal prepares the window before it submits the command. Ordinary Enter keeps shell commands in the terminal. The first scanout still opens a window for a client that starts independently.

The test switches to the terminal and back, then expands and restores the tile. Foot returns the typed digits and mouse reports over hvc0. The test removes the escape prefix before the console consumes it. It keeps the final letter to distinguish a press from a release.

Run Chromium with normal browser controls on a local page. The field changes the page background when it gains focus and again only when it contains exactly the expected text. This distinguishes a rendered page from a working input path. The page also changes color on press, drag across the tile, release and downward scroll. Each action waits for the preceding color.

## Current capabilities (audit)

1. **64-bit Linux boot and SMP (`src/modules/system/linux/`, `src/library/modus/contract/guest_os/`):**
   - Loads a 64-bit Linux bzImage and `newc` cpio `initial_archive` from the private store `linux`.
   - Prepares the Linux zero page, initial page tables, GDT, command line, and a budget-capped ACPI MADT (`APIC`) table at guest physical `0x1_0000` with round-robin multi-vCPU scheduling (`Guest_Smp_Runtime`).
   - Emulates legacy COM1 serial (kernel log -> system log), 8259 PIC, 8254 PIT timer, MSRs, debug registers, and self-modifying page writes under `W^X` switching mappings.
2. **VirtIO-MMIO devices (`src/library/modus/contract/guest_os/virtio_mmio.fm`, `src/modules/system/linux/workstation_bus.fm`):**
   - `virtio-console` (`hvc0`, `0xD000_0000`, IRQ 5): interactive character I/O and `SIGWINCH` window resize notifications.
   - `virtio-blk` (`src/modules/system/linux/virtio_blk.fm`, `0xD000_3000`, IRQ 9): read-only or read-write 512-byte sector disk (`VIRTIO_ID_BLOCK = 2`, `IN`, `OUT`, `FLUSH`, `GET_ID`) with strict bounds checks and fail-closed descriptor validation.
   - `virtio-net` (`src/modules/system/linux/virtio_net.fm`, `src/modules/system/linux/guest_net.fm`, `0xD000_4000`, IRQ 12): VirtIO-Net 1.0 Ethernet device (`VIRTIO_ID_NET = 1`, `VIRTIO_NET_F_MAC`, `VIRTIO_NET_F_STATUS`, 12-byte `virtio_net_hdr_v1`, RX queue 0 + TX queue 1) with bounded host-side Ethernet frame rings (`linux_net_tx_pop` / `linux_net_rx_push`) wired at runtime to Modus's L2 `frame` service (`guest_net_open` / `guest_net_pump`), including `guest_wait` completion wakeups and IRQ 12 assertion.
   - `virtio-gpu` 2D (`src/modules/system/linux/virtio_gpu.fm`, `0xD000_5000`, IRQ 14): VirtIO-GPU 2D device (`VIRTIO_ID_GPU = 16`, controlq 0 + cursorq 1) implementing `GET_DISPLAY_INFO`, `RESOURCE_CREATE_2D`, `RESOURCE_ATTACH_BACKING`, `RESOURCE_DETACH_BACKING`, `RESOURCE_UNREF`, `SET_SCANOUT`, `TRANSFER_TO_HOST_2D`, and `RESOURCE_FLUSH` wired directly into `Linux_Gui_Surface` with RGBA/BGRA pixel conversion.
3. **Composited `ghostty_vt` PTY terminal window (`src/modules/system/linux/vt_bridge.fm`, `main.fm`):**
   - Feeds raw `hvc0` bytes into `ghostty_vt.Vt_Emulator` ([ghostty_vt.md](ghostty_vt.md)) with 256-color and 24-bit RGB SGR, cursor movement, alternate screen buffer (`?1049h`/`?1049l`), scrollback, bracketed paste (`?2004h`/`?2004l`), UTF-8 decoding, and synchronized `SIGWINCH` resize.
   - Renders dirty `ghostty_vt` frames directly into Modus's composited `terminal` window (`vt_bridge_render_to_terminal` -> `vt_bridge_build_terminal_batch` -> `vt_terminal_commit_batch` with `Flag.Color` 24-bit RGB, `Flag.Reverse`, `Tone.Strong`/`Tone.Dim`, and cursor highlight), publishing `Clear` + `Edit` + all visible rows in a single atomic ring write-counter release (bounded to `terminal`'s 1024-record batch) so keystrokes never flash a blank intermediate frame, while forwarding interactive keystrokes and window resize events back to `hvc0` + `SIGWINCH`.
4. **Composited Linux GUI window & shared-framebuffer bridge (`src/modules/system/linux/gui_surface.fm`, `gui_window.fm`):**
   - `Linux_Gui_Surface` validates guest-supplied linear framebuffer geometry (`BGRA8888`/`XRGB8888`, page-aligned backing size, overflow-safe stride) and tracks clamped dirty-rectangle damage with a monotonic present generation counter.
   - `Linux_Gui_Window` opens a titled tile on a launcher announcement or the first scanout. Unannounced applications use the title `Modus Linux`. Only damaged pixels need a new presentation.
5. **WSL-style background mode & FreeDesktop `.desktop` app catalog (`src/modules/system/linux/desktop_entries.fm`):**
   - `Linux_Guest_Mode` supports `.Terminal` (interactive `ghostty_vt` terminal window at start) and `.Background` (WSL-style silent background VM with zero terminal window when started without a terminal grant).
   - Freestanding, zero-heap parser for `[Desktop Entry]` files (`Type=Application`, `Name=`, `Exec=` with `%u/%U/%f/%F/%i/%c/%k` field-code stripping, `Comment=`, `Terminal=`, `NoDisplay=`, `Hidden=`) populating a 64-entry `Linux_Desktop_Catalog` with case-insensitive lookup/filter and on-demand `linux_open_terminal` / `linux_launch_app` dispatch (TUI apps -> `ghostty_vt` terminal window; GUI apps -> detached guest process rendered in `Linux_Gui_Window`).

## Identified gaps for a full Linux workstation

1. **Root start-grant wiring for `guest_net`:** `guest_net.fm` attaches to Modus's `frame` ring on slot 12 (`GRANT_NETWORK_CONTROL`, service on slot 13) alongside `.Terminal` and `guest_disk` (or standard slot 6 in background mode); enabling `guest_net = true` in `root/start_grant_sets.fm` and `root/start.fm` wires the physical NIC frame ring into `linux` at launch.

2. **Live PCIe GPU passthrough to Linux guest:** Physical GPU assignment requires VFIO-style BAR/MSI-X validation and AMD-Vi IOMMU DMA domain binding (validated by `gpu_device/passthrough.fm`) wired to kernel nested page table MMIO mappings and interrupt injection.

## Chosen form

The keyboard uses IRQ 15. The absolute pointer uses the next MMIO slot
and IRQ 7, free on the primary PIC. Separate event rings let the keyboard
make progress when the pointer has no descriptors. A keyboard cannot
advertise the tablet axes without changing how Linux classifies it.

The window converts logical positions to the full 0 through 32767 range
of a VirtIO tablet when it receives each event. This preserves the scale
of queued positions across a resize. A report contains both axes, button
changes, any wheel movement and one synchronization event. The device
keeps its place in a partial report when Linux runs out of descriptors.
The wheel has the opposite sign in evdev: positive moves toward the start.

- **Composited VT bridge in `linux`.** `Linux_Vt_Bridge` owns a fixed-arena `ghostty_vt.Vt_Emulator` alongside `linux`'s `Pending_Input` queue and renders styled 24-bit RGB / reverse / bold / dim runs directly into Modus's `terminal` ring so full-screen TUIs (`vim`, `htop`, `tmux`) work cleanly inside a tiled `i3` terminal window without changing the minimal `terminal` service.
- **On-demand Linux window.** The compositor gives the graphical window the same placement and decoration as a native application.
- **WSL-style background VM + `.desktop` catalog.** Running `linux` without a terminal grant enters `.Background` mode silently; `Linux_Desktop_Catalog` parses standard `.desktop` files with zero heap and routes launches to either `Linux_Gui_Window` or a `ghostty_vt` terminal window.

## Refused forms

- **Putting a Wayland or X11 server in the kernel.** Display protocols belong in user-space processes; the kernel provides only memory objects and `Guest_Run`.
- **Fullscreen takeover for Linux GUI apps.** Graphical Linux apps present as normal composited Modus windows tiled by `i3`, never seizing the physical display.
- **Stripping escape sequences in `Console_Line` for TUI workloads.** Line-oriented stripping breaks full-screen editors and monitors (`vim`, `htop`); `Console_Line` is kept only for `Shell_Line` system logs while `ghostty_vt` drives the terminal window.
- **Implicit network or host filesystem access for the guest.** Every disk, network endpoint, or GPU device assigned to a Linux guest requires an explicit grant.

## Subtle points

- A resize of the `linux` window updates both `ghostty_vt.vt_resize` and `guest_os.linux_machine_console_resize` so the emulator grid and Linux's `TIOCGWINSZ` / `SIGWINCH` stay in lockstep, then immediately re-renders the grid.
- A paste when the guest enabled bracketed paste (`?2004h`) must be framed atomically with `\x1b[200~` and `\x1b[201~`; if the pending input queue lacks room for the whole framed sequence, it is refused whole without partial emission.
- Framebuffer stride and total byte size are checked with 64-bit overflow guards before computing any pixel offset from guest-supplied damage rectangles, and `gui_window_blit_damage` clamps to both surface and canvas dimensions so pixels outside the dirty rect are never touched.

## State

Built: 64-bit Linux boot, multi-vCPU SMP with ACPI MADT, `virtio-console` (`hvc0`), `virtio-blk` (`virtio_blk.fm`) + `guest_disk.fm` (`Scratch_Disk` / `MODUSLNX` boot pack), `virtio-net` 1.0 (`virtio_net.fm`) + `guest_net.fm` runtime Modus `frame`-ring TX/RX pump with IRQ 12 delivery, `virtio-gpu` 2D (`virtio_gpu.fm`), `Linux_Workstation_Bus` MMIO dispatch + IRQ routing + cmdline registration (`workstation_bus.fm`), atomic batch-committed composited `ghostty_vt` PTY rendering (`vt_bridge.fm`) with zero blank-frame keystroke flashes, composited `Linux_Gui_Window` dirty-rect presentation and keyboard and absolute pointer input (`gui_window.fm`), WSL-style `Linux_Guest_Mode` background/on-demand launching and FreeDesktop `.desktop` parser/catalog (`desktop_entries.fm`), with host unit tests. Left: `guest_net = true` grant wiring in `root`, and live kernel-wired PCIe GPU passthrough.
