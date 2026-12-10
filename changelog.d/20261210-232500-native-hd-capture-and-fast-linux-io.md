type: Changed

**Native-resolution screen capture with live cursor and 500x faster Linuxulator file writes.** Upgraded the compositor capture portal and Linuxulator `/dev/modus/capture` to stream native 1:1 resolution (`1920x1080` desktop, native `W x H` unoccluded window) with live cursor compositing and zero staging buffer. Raised `SYSCALL_IO_CHUNK` in `linuxulator` to 16 KiB and deferred `storage.commit` to `close()` instead of every 512-byte write.
