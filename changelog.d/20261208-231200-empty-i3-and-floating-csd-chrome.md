type: Changed

**Empty `i3` session start and floating CSD Chromium**: suppressed auto-opening `console` on initial `i3` login, added `.Client` CSD and floating hints (`WINDOW_HINT_CSD_HASH`/`WINDOW_HINT_FLOATING_HASH`) with strict work-area clamping on move and resize, matched `virtio-gpu` scanout 1:1 to physical surface pixels at any display scale, and wired live `virtio_gpu_set_scanout_size` (`VIRTIO_GPU_EVENT_DISPLAY` + config IRQ 14) with intersection pixel preservation.
