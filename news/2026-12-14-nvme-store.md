title: Protect other partitions on NVMe disks
date: 2026-12-14
release: next
picture: none
kind: Fixed
guide: docs/INSTALL.md

The block service now checks both GPT copies before it opens the modus store.
If it cannot verify the partition, it stops before the storage service can write to the disk.
