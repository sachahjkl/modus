type: Changed

**Native Formula user-space modules**: One hundred forty-two additional modules under `src/modules/` (including `root`, `compositor`, `storage`, `network`, `input`, `sound`, `c_compiler`, and every module without host Odin unit tests or DWARF debug test fixtures) now live permanently as `.fm` sources compiled in parallel by Formula during default builds, with their replaced `.odin` files removed.
