# A box dragged out

The code is `src/ui/drag_out.fm`; a program's author reads [docs/dragdrop.md](../../../docs/dragdrop.md).

## Why

galerie drags a picture's file out of its strip, its grid and its picture to another program. It wrote the steps
itself (`Drag_Out`: the threshold, one drag a press, a record in its tests), as the file tree had written its own. A
third program would write them again: they belong here.

## Decisions

- **The host starts a box drag after drawing.** The system can run a nested event loop.
  Keep the payload on the heap until that loop returns. Either owner can cancel an unstarted drag.
  Deliver the effect on the source box's next visit, even when the button is already up.

- **File names are literal.** A row or preview that uses a box label must keep every hash sign.
  Separate adjacent hashes, including the boundary between a trailing hash and the box ID.
  A single replacement of non-overlapping pairs leaves a delimiter inside three consecutive hashes.

- **Make the file preview at the threshold.** The compositor needs the image when the drag starts.
  Waiting for a screenshot can lose the only motion into the next window. Compose one small card
  from the active theme, a cached thumbnail or Lucide glyph, the pressed name and a selection count.
  Preserve the extension when space runs out. Keep the pointer clear of the card and the destination visible.
  The caller owns the pixels across nested frames. Rendering must not load a file, wait for the GPU,
  or allocate an image in proportion to the length of the name or the selection.
  Shape the name with fonts already in memory. A missing glyph cannot trigger a system font lookup
  or an emoji file read on this path. Keep these results separate from normal fallback decisions.
- **One image per gesture.** The file tree and file manager use the same image. During a native drag,
  the tree shows the destination, not a second preview. Free the image on cancellation and teardown too.
- **Scripts follow native image lifetime.** Expose the fitted size and hot spot before the first
  scripted callback. Clear the previous image when the next gesture has none. On Wayland, mark the
  icon surface as damaged on first attachment and when restoring it after a local preview.

- **The threshold is the system's** (`platform.drag_threshold`), measured from the press (`Signal.drag_delta`):
  a click's wobble is no drag. `drag_past_threshold` is the one test; the tree's rows use it too.
- **One drag a press.** `Drag_Out` keeps the box whose press started a drag until that press is let go. The system's
  drag holds the thread until the drop, so a working drag ends with the button up; a drag the system refuses
  (Wayland without a serial) or an offscreen window's returns at once, with the button still down. Without the rule,
  the next build started it again, every frame: the file tree did (seven drags in one gesture in its test).
- **An offscreen window records.** `platform.drag_start` refuses there (no script); the files go to
  `Drag_Out.recorded` so a test checks what would have gone, with no system's drag. A scripted drag
  (`drag_script`) still runs as before: it is a drag that succeeds. Refused: a `headless` flag that the program sets
  (it is the window's to know), a callback (a test reads a list).
- **The data is made at the start only** (`drag_out_files`): a strip builds every cell each frame; a `Drag_Data` for
  each would be made for nothing.
- **A program that decides when the drag leaves** calls `drag_out_start` itself and keeps the press rule
  (`Tree.drag_spent`). On Wayland the file tree starts at the threshold. If it waits for the window edge,
  the compositor can miss the motion that enters the destination. Other backends keep the edge rule.
- **The tree owns its own rows.** During a native drag, temporarily route drops back on the tree through a
  synchronous handler. Record the destination and copy or move choice. Schedule the operation once after
  the drag returns. Restore the previous handler on all exits. `no_system_drops` leaves incoming files to
  the application, but a tree rearranging its own files must not also open them in the editor.
- **Keep the destination visible.** A native drag started inside a row build freezes the layout until release.
  A host starts the queued drag after the picture, before it waits for input. Its drag frames update the
  highlight, scroll at the edge and open a folder after a pause. Never reenter an unfinished build.
  Keep the source paths alive across frames and resolve the destination against the current tree.
  A disappearing tree must not leave the host with a stale pointer or a pending move.

## The state machine

Idle -> Pressed (`sig.dragging`, under the threshold) -> Out (`key`, `started`: the drag ran or was recorded) -> Idle
when that press is let go.
