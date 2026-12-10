type: Added

**Layer-Shell protocol, standalone notifications service, and screen-capture session contract.** Added `modus.layer.v1` overlay/layer surfaces with click-through `Input_Region`, 5-band Z-ordering, exclusive-zone work-area subtraction, and crash-safe keyboard grab reclamation in the compositor. Added the standalone `notifications` service module rendering its own overlay toast stack and notification center, and integrated `Screen_Capture_Session` with `.Overlay` capture exclusion and a mandatory `SHARING · Stop` tray indicator.
