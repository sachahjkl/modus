type: Fixed

**Directional drag-location resize and preserved window geometry across workspace and layout mode switches.** `Alt+Right-drag` now selects resize edges from the 3×3 grab zone of the window (pulling the left/top edge grows leftward/upward while anchoring the opposite edge, for both floating and tiled windows), eliminated dual-authority `wm` geometry overwrites when switching workspaces, and saved/restored floating rectangles cleanly across `Tiling` ↔ `Tabbed` ↔ `Stacked` ↔ `Floating` transitions.
