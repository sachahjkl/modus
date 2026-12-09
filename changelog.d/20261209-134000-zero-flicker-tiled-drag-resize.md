type: Fixed

**Zero-flicker tiled drag resize (`compositor`).** Restricted `client_hides_stale_tiled_surface` to initial startup resizes (`surface_serial <= 1`) so live divider/Mod+Right drags keep displaying each tiled window's current surface cropped 1:1 instead of blanking the text to background color on every drag step.
