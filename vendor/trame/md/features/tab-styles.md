# The tabs' styles and the surface they frame: intent

A drop preview reserves a place without claiming focus. Fill the visible tab shape with the
opaque panel colour. A second outline or focus mark makes the preview look like a selected panel.

A flush Folder strip sits in a window caption. Use straight sides and short separators between inactive neighbours.
The first flush tab starts at the content edge. It has no foot, so any leading space belongs to the caller.
Square a top corner only where it meets the window edge. A sidebar divider or a scroll clip is not a window edge.
Use the same contour for keyboard focus.
The selected tab opens onto the panel below. The same surface also paints a drag preview.
An unsplit dock can put its strip in another box. Use that box for keys, focus, layout and drop coordinates.
Keep the body in the dock so a split can reclaim its own strips without moving either editor.

The code is `src/ui/tab_style.fm` (`Tab_Style`, `Tab_Surface`, `tabs_over`, every style's draw), `tab_face.fm` (the
face of a tab, a Folder's chosen silhouette: [tabs.md](tabs.md)), `tab_panel.fm` (`ui.tab_panel`) and `ui.tabs_ex`
(`widgets_ext.fm`). How a program uses them: [docs/widgets.md](../../../docs/widgets.md) ("Tabs over a surface of their
own"), [docs/docking.md](../../../docs/docking.md).

## The fault

"The tabs do not integrate with what they frame." Three captures showed it:

- ardoise: the chosen tab was the page's colour over a terminal of another colour, and the strip's line ran under a
  terminal that drew its own border: a double border, a tab pasted on top. The unchosen tabs' outlines read as boxes.
- feuille's signature panel: a cut between the card and its tabs.
- the dock editor: every pane the page's colour, so the fault did not show; it shows as soon as a panel has its own
  ground (an editor's, a terminal's).

The cause is one missing fact: nothing told the strip the surface under it. The chosen tab took "tab_on background",
the page; the strip drew its line in the border's colour; the content drew its own frame. Three parties, three
colours, two borders.

## The rule

- **The content names its surface once** (`Tab_Surface{ground, edge}`): `Dock_Options.surface` per panel,
  `View_Options.surface` per kind of view, `Tab_Panel_Options.surface`, `tabs_over` round a program's own strip.
  Every part of the strip reads it: the chosen tab's fill, the strip's ground, a Folder's line, a Header's band, and
  the panel's body (a dock's, a view's) is painted with it. A zero ground is the page's, a zero edge the border.
- **One party draws the frame.** `tab_panel` builds the strip and the page in one box and draws one outline: the
  content inside draws none. A dock's or a view's body is painted by the toolkit, so a program paints no ground of its
  own under a stack's strip.
- **A style per strip, chosen by its context, never global.** The owner chose among four proposals, each drawn with
  the real renderer in a dock, a card and a terminal, dark and light:

| Context | Style | Why |
|---|---|---|
| A dock's stacks, a stack of views (Tower's terminals), an editor, a terminal | `.Underline` | The calmest: no border can double, whatever the panel's ground, a near-black terminal included |
| A small panel's modes (feuille's signature) | `.Segmented` (asked) | Not tabs glued to an edge: a control inside the panel's one frame |
| Documents (`ui.tabs`, `tab_panel`, a program's own strip) | `.Folder` | The tab is the page's surface, one outline round both |
| A panel with a header band | `.Header` (asked) | Kept: the owner keeps it available |

  The defaults: `Dock_Options.tab_style` and `View_Dock_Options.tab_style` nil: `.Underline`; `Tabs_Options.style`
  nil: `.Folder` (in a `tab_panel` too); a program's own strip with no `tabs_over` round it: `.Folder`, as the
  look it had. The debug window's dense strip: `.Underline`, in its dense scope.

- **Tones are steps off the surface, measured in sRGB lightness** (`tab_lightness`; the theme's colours are linear):
  a step in linear luminance vanished on a light card and was huge on a dark one. The band (Header) moves from the
  surface toward the page, the chrome around it: a card lighter than the page gets a darker band, a terminal darker
  than it a lighter one. The track (Segmented) is a step lighter than the surface on a dark palette (darker vanished on
  a near black), darker on a light one; the chosen key lighter again, white on a light palette.
- **Colours are read in the build, once per scope** (`Tab_Scope`, `Tab_Draw`, `Tab_Panel_Draw`): a draw has no tags,
  and `color` there did not give the page. `tabs_over` resolves the surface, the strip's ground and the accent when it
  opens; a tab copies them, so a strip of many tabs does not read the theme for each.

## The four styles

- **Folder.** The chosen tab is the silhouette ([tabs.md](tabs.md)) filled with the surface's ground and stroked with
  its edge, without the finish's light (its top would no longer be its panel's colour). The line is the frame's top
  edge. Unchosen tabs: words on the strip, a fill in the tab's shape under the pointer, no outline (outlines read as
  boxes). In a `tab_panel` the first tab stands a corner's radius in, so its foot does not land on the frame's curve.
- **Underline.** The strip stands on the surface; no line, no border between them. The chosen tab: its words in the
  text's colour over a 2 px accent bar at the strip's bottom (a `mark`, the focused panel's, colours the bar); the
  others weak, a rounded fill under the pointer. The first tab at the edge: its words over the panel's first column
  (`dock_content_inset`). A stack of views pads its tabs' words as a dock does (`DOCK_TAB_PAD_EM`): twice that stood
  its first words 2.4 em in, far right of its content. The keyboard's ring goes round the hover's shape, inside the
  strip (Header too): round the tab's box it covered the accent bar and read as a box.
- **Segmented.** A track a step off the surface, the chosen key on it with a faint edge. Each tab paints its part of
  the track, its ends rounded at the first and the last; the strip's clip lets the track's pad out. The owner: "the
  pills less, but they can serve": it is for small panels that switch modes, not for a dock.
- **Header.** The strip is the panel's header band; the chosen tab is a hole in it onto the surface (its exact ground,
  the strip's height, an accent along its top); the others weak words, a short separator between two unchosen tabs.
  Not a raised tab of another colour: that was the pasted look again.

## The compact size

A row of tabs has two sizes. The normal one is the strip's own (a Folder's tab rises out of the line). The compact one
(`Tabs_Options.compact`, `tabs_over(style, sf, compact = true)`) fits a slim head: the strip `TAB_COMPACT_EM` high,
words at `DENSE_FONT_SCALE` of the page's, the chosen tab marked inside the strip, the line whole under every tab. The
docked views' heads use it (views.md, rule 1): a title and a row of tabs side by side then share one height and one
line.

- **Each style's mark inside the head.** Underline and Segmented are already inside it. A Folder draws its chosen tab
  as an Underline's accent bar and its hover as an Underline's: its silhouette needs room above the words and covers
  the line, the two things a compact strip has not. A Header's hole stops one hairline above the line.
- **The line is the strip's** in the compact size, in every style: `tabs_ex` draws it under its strip unless `framed`,
  a views' head with its ground. A Folder's first tab keeps its inset: a view's content, outside its head's compact
  scope, reads the same `dock_content_inset`, and its words stay over the content's first column.
- Refused: a second style (`.Compact` beside the four): a size is not a look, and each look has its compact form;
  a size in ems the program gives (the views' heads must agree with each other, and one constant says it).

## Subtle points

- `tabs_over` is a scope: `tab_face`, `tab_body`, `tab_strip_start` and `tab_strip_look` read the innermost. A
  `dock_panel` and a view's panel open their stack's, so `dock_content_inset` inside them gives the stack's inset (a
  view's content read a Folder's, 8 px off its Underline tab) and a row of tabs in them frames their surface; `ui.tabs_ex` opens its
  own style on the surface of the scope around it (a `tab_panel`'s).
- A Folder's frame draws its outline before the tabs (the chosen tab covers the line under it and strokes its own
  outline onto it, the same pixels, opaque). The other styles draw their outline after the tabs, over what reaches a
  rounded corner, inside a rounded clip.
- `tabs_ex` draws a Folder's line under its strip unless `framed` (a `tab_panel` owns it); the other styles stand on
  what is under them, and a line there was the double border. A Folder's strip asks its arrows to leave that line
  showing (`Strip_Options.edge`): where the tabs overflowed, an arrow cut the frame.
- The toolkit opens its scopes with `tab_scope_push` and closes them itself. `tabs_over`'s deferred end runs at the end
  of the caller's scope even when its result is discarded: `dock_panel`'s scope closed before the panel's content was
  built, and each explicit end after it closed the scope around it (`tests/scenarios`, `tabs_over_scopes_nest`).
- The edged finish lit a dock's strip as a window's title where the focus was (`dock_strip_draw`). Gone: a strip on
  its panel's surface is not a caption, and the lit strip drew a band over the panel's colour.
- A dock keeps each tab's close-button room; under Segmented the key is that wide.

## Tower's asks

- **A tab's own content**: `Tabs_Options.content` builds in the tab's body (index, chosen, hot, the box, the label);
  `tab_face` stays public for a strip a program builds itself.
- **A right click**: `Tabs_Result.menu` is the tab whose menu was asked (a right click, the Menu key, Shift+F10) and
  `menu_at` where (the pointer, or under the tab); `menu_keyboard` says a key asked it, for `menu_open`'s
  `from_keyboard` (its first item lit, as a dock's tab menu and a tree's); `closed` a middle click. Neither chooses
  the tab.
- `Tabs_Options.after` builds after the last tab (a "+"), across the words' height.

## Refused

- **A global style** (`set_tab_style`, the proposals' switch): a dock and a card's switcher in one program want two
  styles. Not kept as a program-wide default either: each strip's context decides, and a program changes one strip
  with one option.
- **The silhouette with outlined unchosen tabs and the finish's light** (0.366): the outlines read as boxes, the light
  made the tab another colour than its panel.
- **A fixed tone step for every surface**: it vanished on a near-black terminal and on a white card.
- **A raised chosen tab (Header as first briefed)**: a fill other than the panel's is what read as pasted.
- **Letting the content keep its own border under a strip**: the double border.
