# The colour picker (`ui.color_picker`)

One widget picks a colour in three looks that the program chooses (`Color_Picker_Look`): the square, the wheel and the
pro look. The state is the program's `Color_Pick`, the same in every look. A colour written as text (hex, rgb(), hsl(),
oklch()) steps its components from the keyboard, as a number in a text steps by `num_step`.

## The state

- **One canonical colour: sRGB HSV and an alpha** (`hue`, `sat`, `val`, `alpha`). The square and the wheel edit these
  values directly. A grey keeps the hue it had, so a drag to the bottom of the square and back finds the same hue.
- **Where the last change came from is one value** (`Color_Pick.edit`: `Picked`, `Typed`, `Slid`), not two flags.
  - `Typed`: the field has the keyboard and its text is the colour as the person wrote it. The picker does not write
    the text again until the keyboard leaves the field.
  - `Slid`: a slider or a number of the pro look made the change. `parts` holds the model's components as they were
    set. An HSL lightness of 100 % has no saturation and an OKLCH chroma past sRGB is clipped: computed again from
    the colour, the other sliders would jump. While `edit` is `Slid`, the sliders read `parts`; any other change makes
    them read the colour again.
- **The recent colours are the picker's** (`recent`, at most `COLOR_RECENT_MOST`, the newest first, no two equal). The
  program says when a colour counts as used (`color_pick_keep`): when its popover closes or it applies the colour. A
  drag passes through hundreds of colours and only the program knows which one was chosen. The program saves the list
  (`color_pick_recent`) and gives it back at its next start (`color_pick_recent_set`). The row shows only when the
  list is not empty, in every look.

## The looks

| Look | The area | Under it |
|---|---|---|
| `Square` | saturation and value | old and new, hue and opacity bars, the format switch, the text |
| `Wheel` | hue and saturation on a disc | old and new, brightness and opacity bars, the format switch, the text |
| `Pro` | saturation and value, the hue bar and the old colour over the new one beside it | the model switch, the text, a slider and a number per component, the opacity |

- **The wheel is an HSV disc**: the hue is the angle (red at the top, clockwise), the saturation is the distance from
  the centre, the brightness is a bar under it. One area shows every hue and every saturation at once, at the
  brightness chosen: what most people know as a colour wheel (macOS, Windows, paint programs).
  - Refused: a hue ring round a triangle (GIMP, Krita). The triangle turns with the hue, so a colour moves under a
    pointer that stays still, and its corners are hard to hit.
  - Refused: a hue ring round a square. The square repeats the square look, and the ring's corners are dead room.
- **The pro look's model** (`Color_Model`: RGB, HSL, HSV, OKLCH) gives the sliders. Each component has a track and a
  number. The track shows the colour across its component, the other components fixed, so the track tells where
  each value goes before a press. The number is a `drag_number`: a drag, the wheel, Up and Down with `num_step`'s
  modifiers, a double click types it.
  - The model and the text's format are one choice. RGB writes `rgb()`, HSL writes `hsl()`, OKLCH writes `oklch()`,
    and HSV, which CSS has not, writes hex. A text typed in a format switches the model to it (hex keeps the model).
    Two switches of four words, one for the sliders and one for the text, said the same thing twice.
  - A hue's number wraps (359 + 2 is 1). The other numbers stop at their bounds. The numbers take no bounds from
    `drag_number` because its bounded fill would say again what the track says.
- **Each track is a gradient of stops computed by the toolkit's own conversions**, interpolated in sRGB values. A
  component that is linear in sRGB needs two stops (R, G, B, an HSV saturation or value, an HSL saturation). A hue
  needs seven (each sixth of a turn is linear). An HSL lightness needs three. OKLCH is sampled at 24 stops. The track
  then shows what a press there gives, the sRGB clip of an OKLCH included. Refused: the renderer's OKLCH gradient
  space, whose clip to sRGB is not the picker's.
- **No eyedropper.** The platform layer reads no pixel of the screen and has no pointer grab outside the window.
  `trame:capture` can take a picture of an output, but on a chore, through a portal on some desktops, and without a
  click elsewhere on the screen. A screen pick belongs in `platform` (a grab, a magnifier, then a pixel), not in a
  widget. It is in the roadmap.

## Stepping in the text (`color_step_text`, `line_edit_color_step`)

Up / Down on a component of a colour's text step that component, with `num_step_delta`'s keys and modifiers (Page Up
and Page Down ten, Shift ten, Ctrl a hundred, Alt a tenth). The wheel over the field, while the field has the keyboard,
steps it too, as `line_edit_num_step` does.

- **The component** is the one under the caret: the caret inside a number or its unit, or at its end. Else it is the
  next one after the caret (the caret in `rgb(`), else the last one before it. The rule is `num_step`'s.
- **A step is one unit of the component**:

| Component | Unit | Range | Written |
|---|---|---|---|
| rgb() byte | 1 | 0–255 | integer |
| a percentage (rgb, hsl's saturation and lightness, oklch's L or C in %, alpha in %) | 1 | 0–100 | one decimal |
| hue, deg or bare (hsl, oklch) | 1 | wraps in 0–360 | one decimal |
| hue in grad | 1 | wraps in 0–400 | one decimal |
| hue in turn, rad | 0.01 | wraps in 0–1, 0–2π | three decimals |
| oklch L | 0.01 | 0–1 | three decimals |
| oklch C | 0.01 | 0–0.4 | three decimals |
| alpha | 0.01 | 0–1 | three decimals |
| hex pair | 1 | 0–255 | two hex digits |

- **An integer component steps by at least 1**: Alt on a byte or a hex pair steps by 1. A tenth of a byte cannot be
  written.
- **Ctrl's hundred is clamped to the range**, and a hue wraps. A step never writes a colour that does not parse.
- **Hex**: the pair under the caret steps as a byte. A short form (`#f80`) becomes the long form first, so a byte can
  hold every value; the digit under the caret is its pair then. The case of the digits is kept.
- **Only the number changes**: its unit and the text around it are kept. The number is selected after the step and
  the caret is at its end, so the next press steps the same component.
- **A text that does not parse as a colour does not step.** A text that is half typed stays as typed.
- **One function for every colour field**: `line_edit_color_step(f, box)`. The picker's field calls it in every look.
  The palette's run mode does not call it: there, Up and Down move in the list.

## Subtle points

- The width is the look's own (17 em, the pro look 21 em) or what its switch needs to show every word whole
  (`segmented_width`), whichever is larger. At 17 em the format switch cut "OKLCH" in the machined finish. The pro
  look's text has the whole width: `oklch()` with an alpha is the longest text, and the old and new colours stand
  beside the area instead.
- The sliders read `parts` only while `edit` is `Slid` and the model is the same. A model switch reads the colour
  again.
- An HSL hue is the HSV hue. The picker sets `hue` from the HSL slider directly, so a grey keeps its hue there too.
- The disc's press must start inside the disc. A press in the corners of its box does nothing; a drag that leaves the
  disc keeps the hue and stays at full saturation.
- The checkerboard under a bar with transparency is cut to the bar's rounded ends.
- Every coloured part is drawn in one layer whose content mixes in sRGB values (`srgb_layer`: `Layer_Effects.space =
  .Srgb`, and `set_interpolation(.Srgb)`, because the layer's space alone leaves `rect_corners` interpolating in the
  window's): the disc (the hues of a conic gradient, the white of the saturation, the black of the value), the square
  (its white and black over the hue), the hue bar, the opacity bar and the tracks (a colour over the checkerboard), the
  old and new swatches. Each pixel is then exactly the colour of its place, as CSS shows it. The markers are drawn
  after the layer, in the window's mixing, as every other ring. Mixed in the window's linear light, the white flattened the low channels near
  the primaries: red at half saturation was (255, 187, 187), and the plateaus read as a "Y" of light seams. Refused:
  an application shader (a WGSL and a compiled DXBC to keep for one disc) and sectors (their antialiased edges).
- The opacity's number is 0 to 1, as the text writes it (`/ 0.85`); its track's screen reader says the same.
