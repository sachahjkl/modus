type: Changed

**Separated the public app SDK from hardware drivers and Lex.** Hardware and platform support packages (`pci`, `virtio`, `tpm2`, `bochs_display`, `bootscreen`, `guest_regions`, `keyboard_layout`, `principals`, `screen_presence`, and `storage_port`) moved to `driver:` and the self-contained Lex language packages moved to `lex:`, keeping the `modus:` SDK focused on public contracts and application libraries.
