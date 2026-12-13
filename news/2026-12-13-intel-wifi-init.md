title: Test Intel 7265 firmware startup
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/INSTALL.md

The development USB image can include the Intel 7265 firmware and a device service to test startup. The service requires a private IOMMU domain. It waits for the firmware to report ALIVE before it reports success. Association with a wireless network remains a separate step.
