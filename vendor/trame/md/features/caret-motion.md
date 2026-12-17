# The caret's motion

A caret that moves (a key, a click, a search that lands) glides to its new place instead of jumping, in the style and
the time the person chose: `ui.Feel.caret_motion` and `caret_ms`, from the standard preferences
`appearance.caret.motion` and `appearance.caret.duration`. The toolkit's `line_edit` and `text_edit` use it; a
program that draws its own caret (plume's editor, a terminal's cursor) uses the same `caret_glide`.

## Decisions

- **One pure function.** `caret_glide(g, target, now, feel) -> (shape, moving)`: the shape drawn depends only on where
  the run set off, where it goes, the time and the feel. The program keeps one `Caret_Glide` per caret. A test gives
  the time; nothing reads a clock inside.
- **The content's coordinates, never the window's.** A scroll moves the text under a caret that stays at its index. In
  window coordinates every scroll would be a glide. The caller gives the caret's rectangle relative to its content and
  draws the shape at the content's origin.
- **A new target turns from what is drawn.** A key held down moves the caret faster than its motion: each run sets off
  from where the last one was drawn, so it never jumps back.
- **Four motions.** None (a jump); Glide (ease out); Spring (ease out with a small overshoot, smaller than CSS's
  `easeOutBack`, which on a bar two pixels wide looked like a mistake); Trail (the front reaches the place in 45 % of the
  time, the back in all of it: the caret stretches along its way, a quadrilateral when it moves both ways).
- **Bounded time.** `caret_ms` is 0 to `CARET_MS_MAX` (400 ms): longer, the caret lags the typing. Default Glide, 90 ms.
- **Animations off is a jump.** `caret_feel(s)` gives None when the window does not animate (the setting, or the desktop
  that asks for less motion). Test sessions start so: their pixels never catch a caret on its way.
- **A draw cannot ask for frames.** `line_edit` and `text_edit` compute the caret when they draw. The build asks for a
  frame when the caret's index changed or when it was still moving at the last draw (`gliding`).
- **Focus loss ends the motion.** An unfocused editor never draws its caret, so no draw can clear `gliding`.
  The build cancels the run. On return, the caret starts at its current position.
- **Solid while it moves.** A caret on its way is drawn even in the off half of its blink.

## Refused

- **Window coordinates with a scroll compensation.** Every caller would subtract its own scroll; one that forgot would
  glide at each scroll.
- **The tween table (`ui.tween`) per coordinate.** Four tweens give a glide, not a trail, whose two ends run on
  different times; and a draw does not run in a build, where tweens live.
