# Modal bounds

The panel owns the boundary for its contents. A toolbar's clip covers only the toolbar's own contents.
The dialog clips all descendants to its panel rectangle for paint and pointer input. This includes floating
children, while menus and popovers remain separate children of the window root.

The panel uses the normal box clip: its own face and outside shadow are drawn separately from its contents.
Tab overhang can widen a strip's clip within the panel. It cannot widen the panel's clip.
Resize grips stay inside the panel and keep priority over its contents.

The window caps the panel size on both axes. If the usual margins leave no room, the margins give way.
The configured minimum size applies up to the available size. A temporary window constraint does not
change the saved size. A dialog that fits its content applies the height limit after measurement and uses
the resulting height for placement in the same layout.

A resize gesture keeps a positive size when the window has room. A gesture that reaches the center
keeps the fixed-size layout, even if the caller did not set a minimum.
