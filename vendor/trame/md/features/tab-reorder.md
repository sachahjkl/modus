# Tabs reordered by dragging (`Tabs_Options.reorder`): intent

The code is `tabs_ex` (`src/ui/widgets_ext.fm`) on the pieces of `src/ui/reorder.fm` and one of the strip
(`strip_nudge`, `src/ui/strip.fm`). How a program uses it: [docs/widgets.md](../../../docs/widgets.md).

## The request

Tower asked for a row of `ui.tabs_ex` that a person reorders: a tab held and dragged along its strip takes another
place, the others slide out of its way, and the program hears one move. Before this, a program that wanted it built its
own strip of boxes with `tab_face` (classeur, Wren) and its own drag.

## What exists, and why there is no second implementation

- **The views' and the dock's strips do not reorder in place.** A drag of a view's tab lifts the view into an internal
  window (`view_panel_drag`); a dock's tab shows the drop targets (`docking.fm`), its menu moves it along the strip.
  Neither slides tabs inside the strip, so nothing was there to share.
- **`ui.Tab_Out` is a program's machine**, not `tabs_ex`'s: the program registers its bars, gives each tab's id and
  decides what a drop means (tab-drag-out.md). `tabs_ex` has labels and indices, no ids, no windows. The two do not
  meet: a program that drags tabs out of their window builds its own strip with `tab_face` and `Tab_Out`. A reorder
  starts only along the strip (`reorder_moved(…, .X, across = false)`), so a strip that later takes `Tab_Out` too keeps
  the move across the strip free for it.
- **The geometry and the press are `reorder.fm`'s**: `reorder_begin` (the threshold, the grab),
  `reorder_item_pos` (where the held tab is), `reorder_slot_sized` (tabs of different widths), `reorder_edge_scroll`,
  `reorder_index_after` (what `list_move` returns). Tabs needed three things the list did not have, added there for
  every list: a cancel (`reorder_cancel`), the release of a drag (`reorder_released`) and whether a press dragged at
  all (`reorder_dragged`).

## The irreducible constraints

1. **A tab's box is known by its index** (`<id>_<i>`), and `tabs_ex` has nothing else to name a tab by. A move during
   the drag (as a list of items with ids does, `list_move` at each slot) would give the held press to another tab's box.
   So the order does not change while the tab is held: the program hears one move, at the release.
2. **The tabs are laid out in flow** (their widths are their words', `children_sum`): a tab cannot be placed by a
   coordinate the build gives. The tabs keep their place in the layout and are drawn and hit a distance from it
   (`strip_nudge`, applied by the strip right after the layout, in the frame that is drawn).
3. **The release is read before the build**: the press and its data have ended when the build sees it.
   `reorder_item_pos` keeps the held position of the last build (`State.reorder_last`), and `reorder_released`
   gives it to the build of the release.

## The state machine of a held tab

| State | Event | Next | Effect |
|---|---|---|---|
| Rest | a left press on a tab | Pressed | none (a click is still possible) |
| Pressed | a move along the strip past `platform.drag_threshold` | Dragging | the grab kept (`reorder_begin`) |
| Pressed | the release | Rest | a click: the tab is chosen (as before) |
| Dragging | a move | Dragging | the tab follows the pointer; the slot (`reorder_slot_sized`); the others make room |
| Dragging | held past an edge of the strip's view | Dragging | the strip scrolls (`reorder_edge_scroll`), the tab stays under the pointer |
| Dragging | Escape | Cancelled | `reorder_cancel`: the tab glides back, nothing moves |
| Dragging | the release | Rest | `moved = {from, to}` when the slot changed; `selected` follows; the tab glides into its slot |
| Cancelled | the release | Rest | nothing: no click, no move |
| any | the press lost (the user left the window, the box went) | Rest | nothing moves |

A release that ends a drag, dropped or cancelled, is never a click: the tab under the pointer is the held one, and the
press did not mean to choose it.

## What the program sees

- `Tabs_Result.moved`: `{from, to}`, the index the tab had and the index it takes; `{-1, -1}` when nothing moved. The
  program moves the element of its list (`ui.list_move(tabs, from, to, 0)`) in that frame. The other indices shift by
  one, as `list_move` shifts them.
- **`selected` follows the chosen tab, not an index.** `tabs_ex` writes `selected^ = reorder_index_after(from, to,
  selected^)`: the chosen tab's index after the move. A drag does not choose the dragged tab, and `changed` stays false:
  the same tab is chosen. A program that keeps the chosen tab elsewhere reads the new index from `selected`.
- The keyboard: **Ctrl+Shift+Left / Right** on the focused tab move it one place, the same `moved`. The focus follows
  it to its new index; a screen reader hears the focus land on "tab, k of n" (its `position`).

## What the person sees

- The tab held follows the pointer, within the first and the last slot. The others slide (`anim`,
  `REORDER_ANIM_RATE`) to the places they take if the tab is let go there.
- A tab takes a neighbour's place once its edge is half into it (`reorder_slot_sized`, `into` 0.5): a narrow tab does
  not have to pass the whole of a wide one.
- Let go, the tab glides from where it was dropped into its slot, the others are already in theirs: at the release
  every offset is moved to the new indices (each tab's offset from its new place), so nothing jumps when the program
  reorders its list.
- Escape: the held tab and the others glide back.
- A strip held at its edge scrolls; its arrows' band counts as the edge, so the tab never sits hidden under an arrow.

## Subtle points

- The offsets need the last layout's places and widths of every tab (`rel_pos`, `size`): the strip's content, before
  the scroll and the nudge. A strip whose tabs changed since (a tab added) has no geometry for a frame and drags nothing
  in it.
- The chosen tab's index changes at a move: `strip_reveal` is given the new index's box in the same frame, or the strip
  took it for a new chosen tab and jumped to it.
- At rest a strip with `reorder` costs nothing more: an offset is asked (`anim`) only while a drag is under way or one
  is still gliding.
- **The held tab is drawn over every other tab**, while it is dragged and while it glides into its slot (after a drag
  or a key's move: its new index). Drawn in the tree's order, a tab built after it drew over it where they crossed. It
  is raised with the popups' mechanism (`box_raise`, last among its siblings: drawn last, first to take the pointer),
  through `strip_nudge`'s `over`, after the layout: before it, the move changed the flow. `State.tab_lifted` names it
  until its offset is under half a pixel. Refused: a layer or a deferred draw of its own, a second way to order what
  is drawn.
- While it is raised the tab is last in the tree, so last among the tab list's nodes for a screen reader; each tab's
  `position` still says its index. A test that reads the tabs by index reads `position`, not the tree's order.

## Refused

- **The order changed live during the drag** (the list's way): the boxes are known by index, the press would change
  tabs (constraint 1).
- **Ids for the tabs (`Tabs_Options.ids`)** to make the boxes follow their tabs: a second way to name a tab for one
  gesture; the offsets moved at the release give the same picture.
- **Floating boxes for every tab** so the build places them: the tabs' widths are their words', known after the
  layout; the strip would lose its size and its giving way.
- **`Tab_Out` inside `tabs_ex`**: it needs ids, windows and the program's answer; a program that drags tabs out
  builds its own strip.
