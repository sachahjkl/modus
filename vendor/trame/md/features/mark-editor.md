# Marks on a picture (`trame:marks`, `ui.Mark_Editor`, `ui.mark_editor_dialog`)

## Purpose

A person draws on a picture before they send it: a box around a button, an arrow to a line, a word, a hidden
password. cliche had such an editor, for its screenshots. opencode native needs one for the pictures of its image
viewer and of its composer's attachments: the picture with its marks replaces the attachment. One editor serves both:
the model and the widget are the toolkit's; a program keeps its words around it and what it does with the result.

## Layers

- **`trame:marks` (package `tk_marks`): the model, pure.** The document (the picture's size, the shapes, the selection,
  the crop, the undo steps), the view (zoom and pan), the tools and their styles, the interaction as one state machine
  (`step`), the geometry of each shape as figures, and the flattening. No window, no renderer, no font: its tests run
  with no window. It imports `trame:undo`, `trame:ink` and `trame:paint`, all pure Formula.
- **`ui.Mark_Editor`: the widget.** It builds the tool bar, the canvas and the end buttons in the box the program
  gives. It turns the pointer and the keys into the model's events, draws the figures with `trame:draw`, and runs the
  flattening on the chores. A program embeds it in a panel, a view or a dialog.
- **`ui.mark_editor_dialog`: the dialog.** The widget in a view of its own, one per window, as `ui.file_dialog` shows
  the file picker. Its answer comes once, to a procedure.

## The state machines

The model's interaction (`Mode`):

```
Idle --press--> Drawing | Moving | Resizing | Panning | Cropping | Selecting | Typing
Idle --Shift+press on a shape, Select--> Idle (the shape added to the selection, or taken from it)
Drawing, Moving, Resizing, Panning, Cropping, Selecting --release--> Idle
Typing --text end, press--> Idle
```

A gesture is one undo step: the document is copied when it starts, and the copy goes on the undo stack when it ends,
unless the gesture changed nothing. A click on a shape selects it and leaves no step.

The widget has two more machines of its own:

- The flattening: `Idle --Done--> Flattening (a chore) --pixels--> Idle (.Done, the result held)`. A second Done
  during a flattening does nothing. The result stays the editor's until `mark_editor_result` takes it.
- The filters of the screen: per Pixelate cell and per Blur radius, `asked (a chore) --pixels--> made (a texture)`.
  They are asked when the shapes change (the model's `changes` counter), never at each frame.

## Decisions

- **One geometry for the screen and the file.** `figures(doc, shape)` gives each shape as polylines to stroke and
  polygons to fill, in the picture's pixels: a rectangle's outline (its corners rounded by its radius), an ellipse's,
  a line, an arrow's shaft and heads, the dashes, a highlighter's box, a text's background box, a pen's ink. The screen
  draws them with `trame:draw` at the view's zoom; the flattening fills them with `trame:paint`. The file looks as the canvas
  did, and a new shape is written once. Refused: cliche's single painter over `trame:draw`, flattened by an offscreen
  target read back from the GPU. A test with no renderer could not check a pixel, and the readback takes frames of the
  interface's thread.
- **The flattening runs on the chores, with `trame:paint`.** Each shape is painted on a canvas of its own bounds only,
  then laid over the picture's bytes (source over). A canvas of the whole picture holds 16 bytes a pixel: 130 MB for a
  4K screenshot. Pixelate and Blur read the picture as it came, as the screen shows them: a shape under a blurred box
  is hidden by it, not blurred into it.
- **Text: the preview uses prepared faces and widths.** A first frame can precede the bold face.
  Look it up again on each build. At Done, the flattening worker takes the outlines from the copied shapes.
  It holds the window's font state until the paths are complete. It never reads the live editor.
  The editor and the task each own a reference. A dropped reply can run on a worker during window teardown.
  It releases the task reference without looking at the editor.
- **The pen is `trame:ink`.** A pen shape keeps its samples (position, time, pressure, tilt). The model keeps its ink
  outline as a polygon and as triangles, made again only when its samples or its width change; a move shifts them.
  The screen draws the triangles (`draw.triangle`: a long stroke passes the points that `trame:draw` takes in one fill);
  the flattening fills the polygon with the non-zero rule. The pen's look is the program's (`Options.pen`, a
  `tk_ink.Pen`); its width is the style's. cliche's pen was a polyline of constant width with an optional head: the
  head is left out, the Arrow tool draws an arrow (a freehand one too, below).
- **An arrow is a path with heads: straight, bent or freehand.** One kind (`Arrow`), one tool (A), one style (colour,
  width, dash, heads). Its path is kept flattened in `Shape.curve` (picture pixels, owned), made again only when its
  ends, its bend or its points change; a move shifts it. The figures, the box, the hit test and the flattening read
  it: the hit test follows the curve, not its box. A head points along the path's tangent at its end, computed from
  the curve's own control points (not from the last piece of the polyline); the shaft is cut back along the curve
  under the head.
- **A bend is a handle in the middle of the arrow.** A straight arrow selected alone has a third handle, round, on
  its middle (`Handle.Bend`). Dragging it bends the arrow into the quadratic Bézier that passes through the handle at
  its middle (`c = 2 h - (a + b) / 2`). Shift keeps the handle on the perpendicular of the chord: a symmetric arc. A
  double click on it makes the arrow straight again. The bend (`Shape.bend`) is kept in the chord's frame (along,
  across, in chord lengths): when an end moves, the curve turns and stretches with the chord instead of pulling
  towards a fixed point. This is the gesture of Excalidraw, tldraw and Figma: an arrow is drawn in one drag as
  before, and its curve is set, seen and changed later. Refused: a modifier while drawing. One drag gives two ends,
  not a third point, and Shift (45°) and Alt (a window manager's move) are taken.
- **A freehand arrow is a choice of the Arrow tool, not a tool.** The bar of the Arrow tool shows its path: Straight
  or Freehand (`Style.path`, kept with the tool's style, so a program that saves the styles keeps it). A freehand
  arrow keeps the pointer's points while it is drawn (one per window pixel moved, drawn as they come). At the release,
  Ramer–Douglas–Peucker drops the points within `SIMPLIFY_PX` window pixels of the path, and a centripetal
  Catmull–Rom spline through the points left, as cubic Béziers, gives its curve: smooth, without the hand's jitter,
  and through the points kept. Its one handle is the scale's, as a pen's. Refused: a tool of its own, a twelfth
  button and a second arrow style for a shape that is an arrow; a modifier held for the whole drag, unseen. The path
  is the tool's: the bar shows it while the Arrow tool is chosen, with a selection too (an arrow just drawn is
  selected), and a change of it goes to the next arrow, with no undo step. A drawn arrow is not turned from one path
  to the other.
- **The curves are flattened finer than a box's corners.** `CURVE_FINE` (0.02 picture pixels) keeps the polyline
  within a third of a window pixel of the curve at the largest zoom: the screen and the file draw the same points, so
  the curve is not made again at each zoom. The pieces of each Bézier come from Wang's bound (no recursion).
- **trame:marks has no file of its own.** The marks live in the model (its undo steps copy the shapes) and leave it
  flattened in the picture. The new fields are copied, compared and freed with the shape (`shape_clone`,
  `shapes_equal`, `shape_free`): an undo step, a copy for the flattening and a duplicate keep them. A zero bend and
  no points is a straight arrow, as before.
- **The picture is shared, counted.** The pixels are copied once, at `mark_editor_init`, into a counted buffer. Each
  chore (a filter, the flattening) takes a count, and the last one out frees it. The editor never waits for a chore:
  destroyed during a flattening, it lets go of its count, and the chore's answer finds no editor.
- **The tools are the program's choice.** `Options.tools` says which show, `Options.tool` which is chosen first,
  `Options.styles` each tool's first style (a zero style: the toolkit's), `Options.colors` the swatches. The bar shows
  what the chosen tool or the selection can change (`props`).
- **Styles are in logical pixels.** `Options.scale` is the picture's pixels per logical pixel: on a screenshot taken at
  200 %, a stroke of 4 is 8 of its pixels.
- **Two frames of reference, one conversion each.** The model works in window pixels (`to_window`, `to_picture`):
  the pointer's events and the painter are in them. A box placed in the layout is placed against its parent: the
  text field is a child of the canvas, at `to_canvas` (the picture's point by the zoom and the pan, without the
  canvas's place in the window). Refused: the field placed in window pixels outside the canvas. The layout read them
  against its parent (the dialog's body), so in a dialog away from the window's corner the field opened that far from
  the click.
- **The dialog opens at the picture's size.** Its first size is the picture at 100 % with the editor's bars around it,
  held between its least (`MARK_DIALOG_MIN_*_EM`) and 90 % of the owner window. Its unseen builds (views.md 3.4)
  measure the bars in the layout: what the bars take depends on the width, so an estimate in ems is not enough. A
  program gives another first size with `size_em`. The size the person gives it is remembered per program by the
  views' memory (`dialog=`), and wins over both at the next opening. Refused: a fixed size in ems. A screenshot
  showed at 40 %, and a small picture sat in a large grey well.
- **A run of one field is one undo step.** The values that a slider runs through on one selection merge into the step
  that its first value made, as in cliche.

## Subtle points

- The text field follows its picture point while the person types: the canvas is its parent, and it is placed after
  this build's zoom and pan. A zoom, a pan or a move of the dialog keeps it on the point. The canvas clips it: near
  the canvas's right or bottom edge, the field stops at the edge and scrolls, so its caret stays seen. Refused: the
  field moved inside the canvas as a whole, because its letters then leave the text's place.
- The editor's icons are Lucide's constants. Each bar, button and menu item names `lucide_icons()`: the program's icon
  font (`State.icon_font`) may be another set, where those characters are other glyphs.
- The selection is a flag on each shape (`Shape.picked`): it moves with the shape when the order changes. `selected` is
  the picked shape whose style the bar shows. The handles show when one shape is picked.
- A shape drawn smaller than 4 window pixels was a click: it is dropped, and no undo step remains. A pen's dot stays:
  a dot is a mark.
- A text emptied, or left blank, is no text: its end removes it.
- The bend handle is after the ends in the handles' order: on a short arrow where they meet, an end wins.
- A freehand arrow's box is its curve's: a Catmull–Rom spline may pass a little outside its points.
- An undo snapshot holds the shapes and the crop, nothing else: an undo selects nothing.
- `changes` counts every change that the screen must show (a gesture's move too); the undo stack counts the kept ones.
- Pixelate's cells are on one grid for the whole picture: two boxes side by side make one mosaic.

## What cliche keeps, and the migration

cliche keeps its words, its window (the title bar, the palette, the sheet of keys, the menus), and what it does with
the picture: Copy, Save, Save as, Upload, Pin, Print, the workflow's Done, the files dropped, the history. These are
the parts of a screenshot tool, not of an annotator.

`trame:marks` does not have these parts of cliche's editor: speech balloons, step numbers, the smart eraser, the
magnifier, the pictures pasted or inserted, the mouse pointer, the stickers, the shadows, the picture's own operations
(turn, mirror, resize, margins, cut out a band), the auto crop and the pen's head. A program that needs one adds it to
`trame:marks` first, with its figures and its tests; then cliche uses it there.

| cliche | The toolkit |
|---|---|
| `editor_model.fm` (`Edit_Model`, `edit_step`, the undo) | `trame:marks` (`Model`, `step`, `undo`, `redo`) |
| `editor_model_test.fm` | `src/marks/marks_test.fm` (ported); cliche keeps the tests of what it adds |
| `editor_export.fm` (the painting, the GPU export, the mosaics, the blurred copies) | `marks.figures`, `marks.flatten`, `marks.mosaic_make`, `marks.blur_make`; the screen's painting is the widget's |
| `editor.fm` (the canvas, its input, the text field, the tool and property bars) | `ui.mark_editor` in cliche's window; cliche keeps its title bar, palette, menus and actions bar |
| `editor_output.fm` (Save as, Upload, Print, the files dropped) | cliche's own: it starts from the result of `.Done` |

The steps:

1. cliche builds its window around `ui.mark_editor` with `hide_end_buttons`. Its own actions (Copy, Save, Done...)
   call `mark_editor_done` and remember which action asked; the result of `.Done` goes to that action.
2. Its saved tool and styles (`edit_choices_*`) read and write `Mark_Editor.model.tool` and `.styles`.
3. It deletes `editor_model.fm`, `editor_model_test.fm`, `editor_export.fm` and the canvas parts of
   `editor.fm`. What it gives up (the list above) waits for `trame:marks` to have it.

## Refused

- **The widget as a window of its own.** A program embeds it where its picture is (a view, a panel, a dialog); a
  window of its own is a view shown as a window.
- **A callback per change.** The build returns its events (`.Changed`, `.Done`, `.Cancelled`, `.Failed`), as the other
  widgets do. The dialog alone answers to a procedure, as `ui.file_dialog` does.
- **The flattened picture encoded by the editor.** The program wants RGBA (a texture, an upload, a PNG): it encodes
  what it needs on its own chore.
