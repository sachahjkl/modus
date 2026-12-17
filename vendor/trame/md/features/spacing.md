# One spacing scale: intent

Every gap and every inset of a program's page is a step of one scale, given by the toolkit. A program names the role
of a gap (a card's inset, the gap between two groups) and the role gives its step. Atelier had this alone, in its
`view.fm`; the toolkit takes it, with the blocks that use it: the card, the list card and its rows, the well.

## The problem

- **Scattered values.** `ui.card` puts 0.9 em above and below its content, 1.1 em at its sides and 1 em after itself;
  programs add 0.3, 0.45, 0.6 em of their own around it. Two places next to each other look a little off, and nobody
  can say which value is right.
- **A card that adds a gap after itself.** The gap between two cards belongs to the page, not to the first card: a
  card at the end of a column left a gap under it, and a page that wanted cards closer could not have them.
- **Each program keeps a scale.** Atelier's `SPACE_*` and its roles, its card, list and list rows are written again by
  the next program that wants the same look.

## Decisions

### The steps

`ui.SPACE_1 .. ui.SPACE_6` are font sizes: 0.25, 0.5, 0.75, 1 and 1.5 em (`SPACE_5` does not exist: 1.25 em was never
used and would invite the in-between values the scale removes). `ui.space(step)` is a spacer of that many font sizes
along the parent's axis, on whole pixels.

Refused: pixels. A scale in em follows the zoom and the density, as every size of the toolkit does.

### The roles

The toolkit names the roles a page has, each with one step:

| Role | Step | Where |
|---|---|---|
| `PAGE_MARGIN` | `SPACE_6` | the page's left, right and bottom edges |
| `CARD_PAD` | `SPACE_4` | a card's inset, the same on its four sides |
| `ROW_PAD` | `SPACE_3` | a list row's inset above and below (its sides: `CARD_PAD`) |
| `GROUP_GAP` | `SPACE_6` | between two groups of a page |
| `ITEM_GAP` | `SPACE_4` | between two items of one group |
| `LINE_GAP` | `SPACE_2` | between two lines of a group, between a group's head and its card |
| `ICON_GAP` | `SPACE_2` | between an icon and its words |
| `CONTROL_GAP` | `SPACE_2` | between two buttons, between words and their button |
| `TOOL_GAP` | `SPACE_1` | between two icon buttons of a bar |
| `INNER_PAD` | `SPACE_3` | inside a well: its content's inset from its edge |

A program uses the roles; a step alone is for a place no role names. A program that needs a role the toolkit lacks
asks for it here rather than keep its own.

### The card

`ui.card(title, icon, id, o)`. Its content sits `CARD_PAD` from each of its four edges, its title
included. It adds nothing after itself: the page puts `GROUP_GAP` or `ITEM_GAP` between two cards.

A card may have its own look (`Card_Options`: a radius, and a `Plate_Look`: its face from a top colour to a bottom one,
its edge, its rim, its shadow; a zero field is the theme's). opencode native draws its permission and question cards as
raised plates of their own colours with an accent edge; without this it kept a copy of the plate (a custom draw, its
own gradient, rim and shadow) beside `ui.card`. `id` is for the cards without a title: two of them in one list had the
same key.

- The look is the `.Plate` box's (`Box.plate`, this build's arena), not the card's: every raised panel draws through
  `machined_box` and `machined_plate_over`, so the face goes under the children and the rim and the edge over them, as
  for a theme's card.
- It holds in every finish. In the machined and edged finishes it is `machined_plate` with its colours; in the flat
  forms its face is the mean of its two colours and its edge is its own colour (else the theme's line). A face that
  kept the theme's colour in the flat finish would make a permission card a plain card there.
- `list_card` takes the same options: it is the same panel.
- The edge is a `Maybe(Color)`: nil is the finish's, a colour of alpha 0 is none. A zero colour meant the finish's
  before, so `Color{}` could not say "no edge", and a program that gave the theme's border made transparent got an edge
  or none by whether its colour happened to be zero. Two meanings need two values; the same holds for
  `machined_plate`'s `border`, which drew the same rule. Refused: a `no_border` flag beside the colour, a second field
  that could disagree with the first.
- `card_box()` is the card's own box from anywhere in its scope: the innermost card being built (a stack in the
  window's `State`, as the lists and the strips keep theirs), nil outside a card. A program focused its card or read
  its rect through `parent_box().parent.parent`, which counts the card's inner boxes (its padded row, its body) and
  breaks when they change. Refused: an id to look up, which a card without a title would have to be given, and a card
  that returns its box, which would make `if card(...)` two values at every call.
- Refused: a `bg` and a `border` through `next`. They are one colour each, a box's animated targets from the theme;
  a gradient, a rim and a shadow have no place there.

### The list card

`if ui.list_card(id) { for ... { if ui.card_row(id) { ... } } }`: one card whose rows are split by hairlines. Each row
has `ROW_PAD` above and below; the card's own inset above and below is `CARD_PAD - ROW_PAD`, so its first and last
rows sit `CARD_PAD` from its edges, as the content of any card. A row draws its hairline above itself when it is not
the first: the program does not count its rows.

### The well

`ui.well(id, axis, flags, pad = 0, edge = true)`: `pad` is an inset of that many font sizes on its four sides
(`INNER_PAD` for a text in it); `edge = false` leaves its border out (a tinted area inside a card, where a second edge
would be one line too many).

### The wireframe

`ui.set_wireframe(s, on)` draws every box of the window as its outline, over the page, each gap filled with the colour
of its step (`SPACE_1` blue, `SPACE_2` green, `SPACE_3` yellow, `SPACE_4` orange, `SPACE_6` violet), a gap off the
scale in red, and the innermost box under the pointer named with its size. A gap knows its step because `space` writes
it on the spacer it makes (`Box.gap_step`); a spacer made by hand (`spacer(px(...))`) has none, and shows red: the
places that still leave the scale are seen at a glance.

It is the author's, not the users': Ctrl+Alt+Shift+W toggles it, in a build with the debug window
(`TRAME_DEBUG_WINDOW`, every build by default, debug-panel.md), and Chrome DevTools' Rendering panel turns it on with "Layer borders"
(`Overlay.setShowDebugBorders`). A gap is drawn across its whole parent: it has no size across the parent's axis, and
the room it makes is the parent's width (or height).

## Rounded ends

A control rounded at its ends (a button, a pill) loses room at them: its end cap eats into what sits there. Three rules,
from a study of pill buttons (Diego Haz), keep its contents where the eye expects them. They apply when the control's
padding is the toolkit's own; a width or padding the caller gives is kept as given.

- **An icon at an end is concentric with it** (`concentric_end_inset`): the icon is as far from the end as from the top
  and the bottom. With the pad px and the glyph's cell, the icon's side gets `(height - cell) / 2` instead of px. The
  rule of nested corners (`concentric_radius`: inner radius = outer radius - padding) applied to a round end.
- **Text at an end gets back what the round end takes** (`round_end_edge`): `r * (1 - pi/4) * r / (height / 2)` more
  than px. A quarter circle of radius r leaves `r * (1 - pi/4)` of the width out on average over the height; the factor
  `r / (height / 2)` brings it to almost nothing for a square-ish theme, whose corners take nothing.
- **The gap between an icon and its words is what is seen** (`icon_gap`): `max(py, px - (line - cap) / 2)`. A line
  of text has blank above and below its capitals; the gap counts the capitals' height, not the line's, and is never
  less than the vertical padding py.

Refused from the same study: a height of `2 py + 1 line` and an icon of one line's height. `CONTROL_HEIGHT_EM` keeps every
control of a row as tall as the others, and the glyph's cell is the toolkit's. The badge is a count: one digit is a
circle, its ends are its whole shape.

The rounded ends scenario also runs as a standalone optimized test on Linux and Windows. An optimizer regression
gave the Save button zero width while the debug scenario passed. Use the same scenario in both builds so they check
the same layout. Read the box width from the tree because session lookups skip zero-width boxes.

## Subtle points

- The steps are rounded to whole pixels where they are used (`space`), never in the constants: a scale multiplied
  before rounding stays a scale at every zoom.
- A list row's hairline is the theme's (`hline`), as wide as the card's content: it does not touch the card's edges.
- The settings' pages (`prefs_page`) and the setup use the roles too. Their framed boxes of facts (the setup's panels,
  the Diagnostics rows) are wells: `INNER_PAD` inside. The changelog's version card has `ui.card`'s inset. A few gaps are
  no role and stay a bare step: the page's top (`SPACE_4`, under the window's bar), the sidebar's insets, the gap
  between two theme cards and between a key and its value. The sidebar's heading lead aligns with its rows' words; it
  is not a gap.
