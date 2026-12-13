title: Simulate both stages of Intel 7265 startup
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/INSTALL.md

The simulated adapter checks the bytes of both firmware stages. It supplies calibration records during INIT. The driver restores them after a separate runtime ALIVE notification. The physical diagnostic still stops after INIT.
