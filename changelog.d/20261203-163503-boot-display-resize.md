type: Fixed

**A resize of the window during the boot**: a change of the size of the display while the system starts no longer stops the start; the compositor allocates mandatory canvases before optional GPU scanout, defers early browser resize requests until startup layout is ready, preserves active canvases when budget is tight, and acknowledges virtio-gpu display change events.
