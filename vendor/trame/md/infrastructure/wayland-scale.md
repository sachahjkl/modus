# A Wayland window's scale before the compositor says it

A window with \`wp_fractional_scale_v1\` and \`wp_viewporter\` has the scale the compositor prefers for it
(\`preferred_scale\`, in 120ths). Many compositors send it only once the surface is on an output, after its first
buffer. Until then the window had the first output's integer \`wl_output\` scale. On a 4K screen at 1.875 (integer 2) the
first frame was drawn at 2 and the next at 1.875: the content of every program shrank a moment after the start. On a
desktop whose first output is a 1440p screen at 1, a window on the 4K screen grew instead.

## The constraint, reduced

The first frame needs a scale before the compositor's answer. The toolkit cannot know it. It can know the scale of each
output and, sometimes, where the window will appear. The guess is right when both are right. The compositor's word
replaces it when it comes, as before (\`fractional_preferred\` is the authority, \`Wl_Window_State.scale_given\`).

## Decisions

- **An output's scale is its mode over its logical size** (\`wl_output_scale_guess\`): the current mode's width (turned for
  a quarter-turn transform) over zxdg_output_v1's logical width, rounded to 1/120, the protocol's step. A compositor makes
  the logical size from the scale it then prefers. Without xdg-output: the integer scale.
- **The output, from the strongest sign to the weakest** (\`wl_scale_guess\`):
  1. the one the compositor named before the first buffer: a \`wl_surface.enter\`, else the integer
     \`wl_surface.preferred_buffer_scale\` (wl_surface v6) when the outputs of that integer scale share one fractional scale;
  2. the output of the program's window under the pointer, then of the one with the keyboard: a compositor opens a
     window where the focus is;
  3. the last scale the compositor preferred for one of the program's windows: a second window opens beside the first;
  4. else the scale of the most of the program's windows that are on an output, a tie or none going to the first
     output's. Outputs of one scale need no sign: every step gives it.
- **The guess is taken again on each sign while no preferred scale came** (\`wl_scale_assume\`): at the open, at an enter,
  at a preferred buffer scale, at each output's \`done\`. Not after: the compositor's word stays.
- **Without a viewport the guess is the first output's integer scale**, as before: the buffer scale is an integer, set on
  the surface, and that path keeps its one rule.
- **No roundtrip is added.** \`wl_connect\`'s second roundtrip already brings each output's mode and its xdg-output's
  logical size: their requests go out while the first roundtrip's globals are dispatched, whatever the order of the
  globals (the manager after the outputs: \`wl_xdg_output_of\` asks for those already bound).
- **wl_compositor v6**, capped at the version the loaded libwayland knows: an event the library has no entry for ends
  the connection. From v5 an offset in `attach` is a protocol error: the drag icon's offset goes in `wl_surface.offset`.
  The offset is relative. When a local preview replaces the icon, detach its buffer. Restore the buffer
  with zero displacement so repeated crossings keep the initial grip.

## What ShojiWM gives

ShojiWM (Smithay) sends \`preferred_scale\` as soon as the \`wp_fractional_scale_v1\` is made (its \`new_fractional_scale\`):
the surface's output, else its window's, else the output of the window with the keyboard, else its first output. That
is during \`wl_open\`'s roundtrip, before any frame: there the guess is replaced at once. It sends no \`enter\` and no
\`preferred_buffer_scale\` before the first buffer (Smithay's \`output_update\` sends them with a mapped surface's enter).

## Subtle points

- The first configure's wait (\`wl_first_configure_wait\`) dispatches what came with it: an enter or a preferred scale sent
  before the configure is applied before the first frame. The CPU stage's first picture (\`wl_show_pixels\`) has the size
  the scale gives then.
- An overlay keeps its own output's scale (\`wl_open_overlay\`, with the same rounding); its preferred scale is not "the
  last one" for the next window: an overlay is where it chose, not where windows open.
- The pointer's window is the program's: the compositor tells a client nothing of the pointer over other clients.

## The test that breaks it

\`src/platform/scale_wl_linux_test.fm\`: a fake compositor with one output of 3000×1800 pixels, 1600×960 logical (integer
scale 2), that sends 225 only after the first attach: the first buffer is 800×600 × 1.875, and stays. With two outputs
(1440p at 1 first, 4K at 1.875 second): an enter, a preferred buffer scale, the pointer on a window of the second output
(two other windows on the first), the last preferred scale, the most windows: each gives 1.875. Before this rule: 1600×1200
and 800×600.
