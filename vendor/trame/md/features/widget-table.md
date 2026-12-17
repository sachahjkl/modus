# The table of widgets and their behaviours: intent

Every widget of one concept must behave alike: a person who learned the wheel on one number knows it on every number.
This table writes each widget's behaviours down, so that an empty cell between two widgets of one concept shows. An
empty cell is a bug to fix or a decision written below. How a program uses the widgets is in
[docs/widgets.md](../../../docs/widgets.md).

## The table

Read from the code of `src/ui` (widgets.fm, widgets_ext.fm, line_edit.fm, text_edit.fm, color_picker.fm,
hotkey_field.fm, split.fm). "gen." is the rule every box has: a tooltip is the program's from the box's signal
(`hover_tip`, `label_tip`), and `push_disabled` fades any widget and takes its presses.

| Widget | Wheel | Keys | Tab stop | Screen reader | Context menu | Disabled | Tooltip | Shift step | Typed value | Reset (double click) |
|---|---|---|---|---|---|---|---|---|---|---|
| `button` | — | Space, Enter | yes | button | program's | `o.disabled`, gen. | gen. | — | — | — |
| `checkbox` | — | Space | yes | check box | program's | gen. | gen. | — | — | — |
| `radio` | — | Space, arrows, Home, End | the chosen one | radio | program's | gen. | gen. | — | — | — |
| `toggle` | — | Space | yes | switch | program's | gen. | gen. | — | — | — |
| `segmented` | a step (D1) | Space, arrows, Home, End | the chosen one | radio group | program's | gen. | `tips` | — | — | — |
| `tabs` | its strip | Space, Left, Right, Home, End | the chosen one | tab list | program's | gen. | gen. | — | — | — |
| `dropdown` | a step (D1) | Down, Alt+Down, F4 open | yes | combo box | program's | gen. | gen. | — | — | — |
| `font_picker` | a step (D1) | Down, Alt+Down, F4 open | yes | combo box | program's | gen. | gen. | — | — | — |
| `slider` | a step | arrows, Home, End, Page | yes | slider | program's | gen. | gen., or a tick index | yes | — (D2) | `default`: double click |
| `range_slider` | a step, active thumb | arrows, Home, End, Page | yes, each thumb | two sliders | program's | gen. | gen. | yes | — (D2) | `default`: double click, both ends |
| `number` | a step | Up, Down, Page; Ctrl, Alt | the field | spin button | Reset (with `default`) | `disabled`, gen. | gen. | yes | yes | `default`: menu, track |
| `drag_number`, `drag_vector` | a step, even in a view that scrolls (debug-panel.md) | Up, Down, Page; Ctrl, Alt; Enter types | the field | spin button | — | `o.disabled`, gen. | gen. | yes (drag: slower) | double click, Ctrl+click, Enter | — |
| `tree_header` | — | Space, Enter, Left, Right | yes | button, expanded | program's | gen. | gen. | — | — | — |
| `sat_val_picker`, `hue_picker`, `alpha_picker`, `hue_sat_picker`, `color_bar` | — | arrows (a bar: Home, End) | yes | slider | program's | gen. | gen. | yes | — | — |
| `color_picker` | its text's component, while the text has the keyboard (color-picker.md) | its parts'; in its text Up, Down, Page step the component at the caret; Shift, Ctrl, Alt | its parts | its parts | program's | gen. | gen. | yes | hex, rgb(), hsl(), oklch(); the pro look's numbers | — |
| `hotkey_field` | — | records the keys | yes | its text | program's | gen. | gen. | — | the keys | — |
| `line_edit` | — | editing | yes | text field | edit menu | `.Read_Only`, gen. | gen. | — | yes | — |
| `text_edit` | scrolls | editing | yes | text area | edit menu | gen. | gen. | — | yes | — |
| `splitter` | — | arrows | yes | splitter | program's | gen. | gen. | — | — | `default_size` |

## Gaps

- **G1, arrows in a group of choices.** A group of choices is one Tab stop, and the arrows move the choice in it (the
  radio group's and the tab list's rule of every desktop). `segmented` and `tabs` do it (`choice_group_step`: the chosen
  one the Tab stop, the arrows, Home and End move the choice and the keyboard, no wrap; a row of tabs takes Left and
  Right alone, Down being the way into its page). `radio` too: each is built alone, so its group is the caller's
  `selected` (the pointer), and the state keeps the radios of each group as the last build had them, in their order
  (`State.radios_last`): a radio knows its siblings from there. A group the last build did not have is each a Tab stop
  for one build. A box that is no Tab stop after its build leaves the Tab order too (`not_a_tab_stop`).
- **G2, a value's reset.** A `splitter` given its `default_size` comes back to it on a double click. `slider` and
  `number` take an optional `default`: a double click on a slider's track sets it (after the press that moved the knob:
  the default wins), and a number's field has a right-click menu, "Reset to 10" (its only way when it has no track; a
  double click on the field selects a word, as in every field). `range_slider` takes a range: a double click on its
  track sets both ends (a range is one value; one thumb alone would have had to say which).

## Decisions

- **D1, the wheel on every control with a previous and a next value.** `dropdown` (closed), `segmented` (both looks),
  `font_picker` (closed), and `prefs_page`'s numeric fields (`Size`, unbounded `Int` and `Float`, plus Up/Down keys) all
  step on the wheel through `wheel_steps(b, focused)`, just as `slider`, `range_slider`, `number` and `parts_field` do.
  An earlier decision refused the wheel on a closed drop-down because scrolling a page would change controls passed
  under the pointer; `wheel_steps` already solves that by requiring focus inside any scrolling view (and accepting hover
  outside one). Wheel down steps to the next choice (down the list), wheel up to the previous choice; on a numeric field
  wheel up increases the value and Shift multiplies by `feel.step_shift`. On a `Size` field (`4 MiB`), one step is one
  unit of the shown binary unit (`5 MiB`), dropping one unit down when stepping below 1 of that unit (down to the stored
  unit).
- **D3, `.Row` buttons stay one sleek line; collapsed rail icons show tooltips immediately; wrapped buttons keep vertical
  padding.** A navigation or list row (`face = .Row`) stays one line, truncates with `…` when narrower than its label,
  and shows the full label in a tooltip on hover (in addition to `text_reveal` on clicking the `…`). An icon-only `.Row`
  button (a collapsed sidebar rail item, or a folded view-zone rail item) shows its tooltip with zero delay on hover,
  since the tooltip is its only label (`Button_Options.tip_now` exposes the same for any other button). Non-`.Row`
  buttons that wrap in a narrow dialog keep single-line vertical padding (`pad_y`) above and below their lines, so
  wrapped text never sits flush against the pill's top and bottom edges.
- **D2, a slider types no value.** A slider is the track alone, the lowest widget; `number` with `slider = true` is
  the track with a typed field. One widget types a number, not two.
- **Slider ticks follow the thumb's centers.** Interior ticks follow the existing step grid, which is anchored at zero.
  The bounds are stops even off that grid. Tick indices count from the lower bound. Keep both bounds when interior ticks
  cannot fit. Omit interior ticks too close to a bound without renumbering the other ticks.
  A hover reads the same positions and excludes the value text. The program supplies tooltip text and can read the
  index without drawing the ticks. A hover does not move the thumb. Sliders without either option keep their rounding.
  Keys and the wheel count stops in order, even when the gap at a bound is shorter than one step.
- **The context menu of a value is the program's** (from `prev_box`'s signal), but for the text fields, whose edit
  menu (Undo, Cut, Copy, Paste) is the toolkit's: a value widget has no act that every program shares, until G2's
  Reset.
- **Shift multiplies a step by `Feel.step_shift`** wherever a step is taken (keys, wheel, buttons): the number, the
  slider, the range slider. The others have no step.
