# The dropdown and its list

`ui.dropdown`: a button that shows the current item, and a list that opens under it. Its rules are about room: the
button and the list show their words whole and spend no width on nothing.

## Decisions

- **One button, one focus target.** The eyebrow names the choice above its value. Both lines share the wider
  line's space. Reserve a separate cell for the item icon so changing the selection never moves the arrow.
  In a narrow row, compact mode shows only the icon. Keep the name and value in the tooltip and accessible node.
  The menu retains its labels and a separate check column: a check must never replace the selected item's icon.

- **Keep the glyphs inside the bevel.** A text label already has an inset. The leading icon and trailing
  arrow need their own edge space. Measure those gaps with the cells so a natural width keeps the
  longest choice whole. A compact button centres one glyph and has no separate edge cells.
- **The list's rows, tight.** A row: a hair, the check (or the item's icon) in a column at its left, the label, its
  shortcut, a submenu's arrow, a hair (`MENU_ROW_LEAD_EM` 0.3, `MENU_ICON_EM` 1.2, `MENU_ROW_TRAIL_EM` 0.35; the dense
  ones a quarter em and a column of 1 em). The check stays at the left in every density: at the right end it sat on
  the row's edge and spilled past the list.
- **The list is a dense list under a dense button** (`Menu_Level.dense`): the scope's text and inset, rows a dense row
  high, no least width. Elsewhere a menu is a menu: the window's style (popups.fm).
- **Never narrower than what it holds.** The list is as wide as its widest row and its field's hint
  (`search_band_width`), and at least as wide as its button; wider than the button when they need it. A list cut to
  its button's width cut its hint to "Type t…".
- **In its button's room.** A list wider than its button, opened near the right edge of the room its button is shown
  in (the nearest box that clips the button: a floating view's body), moves left to stay in it (`Menu_Level.inside`),
  and inside the window. A list that ran past a floating view's edge read as cut by it. A list wider than that room
  keeps its place by its button: pinned to the room's left edge, a list aligned to its button's end ran the other way.

- **A row's measure has a pixel of slack.** The rows' columns have fractional widths (ems at 120 dpi); placed, each
  edge is rounded, and the label could get up to a pixel less than its share. A label a fraction short is cut: socle's
  language list showed "English (United Kingdo…" at the window's right edge and at its left one alike (it read as a
  list clamped by the edge; the list did move left). `menu_row_width` adds the pixel. Refused: a tolerance in the
  text's cut (a text a pixel wider than its box would draw past it).

## Not here

- The list's filter, keys and placement above or below: popups.fm's menus, shared by every menu.
