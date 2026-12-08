type: Fixed

**Vector font outlines (`b612`, `paper_mono`, `noto_sans`) active at runtime.** Fixed `parse_export_signature` in `tools/modustool/commands/build.fm` to parse multi-line `proc "c"` signatures and `Bytes_To_Read`/`Bytes_To_Change`/`Bytes_To_Append` directions so `storage.map_object("fonts/font_outlines")` succeeds across `compositor`, `terminal`, `unlock`, and `clock`.
