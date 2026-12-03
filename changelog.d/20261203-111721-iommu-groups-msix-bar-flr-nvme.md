type: Added

**An NVMe controller whose interrupt table shares its registers.** The root service grants page-granularity BAR sub-ranges excluding MSI-X table and PBA pages, runs PCIe Function-Level Reset with bounded restart backoff on teardown, and recognizes Samsung SM981/PM981 NVMe (`144d:a808`); the kernel parses AMD-Vi IVMD `0x20`/`0x22` multi-device reserved ranges, computes PCIe ACS (`0x000D`) hardware IOMMU groups, resolves BAR sub-ranges in `Device_Create`, and enforces single-process ownership of each hardware IOMMU group without adding a kernel operation.
