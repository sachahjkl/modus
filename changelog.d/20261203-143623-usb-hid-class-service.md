type: Added

**USB HID boot-protocol class device service.** A user-space USB HID service binds an enumerated USB boot keyboard or mouse strictly through an isolated `modus:contract/usb` endpoint grant with zero PCI, MMIO, or IOMMU access, decoding boot reports through a freestanding HID state machine over EP0 and non-blocking Interrupt-IN polling.
