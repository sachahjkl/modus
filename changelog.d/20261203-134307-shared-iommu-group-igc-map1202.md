type: Added

**Shared IOMMU group grants, MAXIO MAP1202 NVMe support, and Intel I225-V/IGB/e1000e Ethernet.** Devices in a shared hardware IOMMU group are refused by default unless an explicit shared-group grant records shared trust, badges the group in the Grants window, and tears down every bound device in the group on revocation; MAXIO MAP1202 NVMe controllers run with conservative queue depth, a 128 KiB transfer cap, and Host Memory Buffer disabled, and the frame service drives Intel I225-V, 82576, and 82574L Ethernet controllers over a freestanding hardware state machine.
