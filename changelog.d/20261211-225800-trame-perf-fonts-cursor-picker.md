type: Changed

**Trame resize performance, real OS-wide font families, and live Cursor Picker**:
- Coalesced burst `.Resized` events in `modus:trame_host`, added a bit-exact run fast-path to Trame's `cpu_encode_bgra`, and bumped `trame_demo` thread budget to 8 for faster resize and rendering.
- Extended `settings.Font` and `graphics.Text_Font` with `Paper_Mono` so switching between `B612 Sans`, `Paper Mono`, and `Spleen 8x16` in Settings changes the live font across all windows and persists to disk.
- Replaced the 2-option Pointer Theme switch in Settings with a dedicated Cursor Picker showing live scaled arrow, I-beam, and crosshair previews for each theme.
