type: Fixed

**Single-stream Linux boot, no TTY flash on GUI window, and faster 2D blit**: detached `fbcon` from `virtio-gpu` (`fbcon=map:9` and disabled `getty@tty1`) so `"Modus Linux"` only opens when Wayland/Chromium paints its first frame, suppressed duplicate COM1 boot text when booting a `MODUSLNX` disk pack, switched `gui_window_blit_damage` to 32-bit word copies, and skipped redundant back-buffer mirroring on full-surface flushes.
