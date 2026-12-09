type: Added

**VirtIO-GPU 3D / Venus GPU sharing (`virtio_gpu`, `gpu_device`, `linux`)**: extended `modus:contract/virtio_gpu` with `Venus_Capset_Config` and `Set_Scanout_Blob_Request` wire codecs, added per-client isolated `Venus_Context_Table` and `Venus_Blob_Table` with `HOST_VISIBLE` offset allocation and `venus_owner_cleanup` in `gpu_device`, and wired `FEATURE_RESOURCE_BLOB`, `FEATURE_CONTEXT_INIT`, `Capset_Id.Venus`, `Submit_3D`, and `Set_Scanout_Blob` into `src/modules/system/linux/virtio_gpu_venus.fm`.
