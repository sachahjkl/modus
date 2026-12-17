# Small graphical tools

Put the nonblocking contract on a frame callback, not every drawing helper.
The checker can then reject a known blocking call several helpers away. The contract does not
bound CPU work or prove that unmarked foreign calls return promptly. A modal event loop
can wait for input. Mark its drawing callback, not the procedure that opens the loop.

The host combines monitor scale and user zoom once. Use that scale for both
physical rendering and pointer conversion. Keep the physical window size
when zoom changes. Give the hovered control its cursor each frame. Capture
keeps the drag cursor until release. Let native window borders take priority.

On Windows an opt-in client title bar keeps the native resize frame and
system commands. Hit-test only the drag region and caption buttons as
non-client space. Keep the maximize hit target for the system snap menu.
Register the caption before its controls. Exclude their painted bounds
from dragging, including disabled controls and open menus. Keep those
pixel bounds through input passes until the next paint.
Tab overflow uses the same measured widths for drawing and hit testing.
Reserve the selected tab and the overflow button before filling the row.

A form, debug menu or inspector needs a keyboard contract more than a scene graph.
Keep application values in ordinary variables. A frame describes the visible controls in tab order.
Drop focus and capture before a fully clipped control can consume input. Use the same
integer boundaries for tab painting and selection. Translate only unconsumed keys to text.
Stable nonzero IDs survive label changes and conditional rows. No tree, global context or retained
callbacks are needed. A vertical layout can supply rectangles, but explicit rectangles remain useful
for overlays. The host owns the pixels. Each editor can start with a borrowed text buffer.

Feed one event per pass in delivery order. A paint pass has no event. A host can process events
without painting by passing a null renderer. Paint only when state changes. Tab uses the previous
pass's enabled controls. Focus, pointer capture and open menus have separate lifetimes. Losing
window focus cancels transient interaction. A popup takes input before underlying controls.
Draw it while the menu labels are alive. Clip later controls around it instead of retaining a
slice into a callback's stack. Dismissal must not activate a control underneath.

Keep committed UTF-8 separate from physical keys. The editor owns byte offsets at grapheme
boundaries. Selection, word movement, deletion and clipboard shortcuts belong to the editor.
The host transports clipboard data. Drawing and hit testing use the same cell advances.
X11 and Wayland decode different wire events into the same key symbols. Dispatch the key
before composing text. Consumption, closing a window or opening a modal cancels the accent.
Keep clipboard transport specific to the protocol. Use the system socket definitions for
both protocols and the process environment API for display and authority lookup.
Unix stream clients supply path fragments. The system layer owns the terminator, address
length, close-on-exec flag and cleanup on failure. Reject truncation before opening a socket.
For monospaced ASCII lines, use byte offsets as cell positions. Keep the grapheme path
for combining marks, emoji and CRLF. Appending a character must not decode the entire line.
Choose a typeface per window and inherit it in dialogs. Use the same glyph advances for
painting, selection and pointer input. Default to Selawik for controls. Use Cascadia Mono
for fixed columns and code, and Literata for long passages.
Size text by the outline height of lowercase x, not the font's ascent and descent.
Those include different amounts of whitespace in different fonts. If x is missing,
estimate the height from the em. Set the distance between baselines independently.
Center the lowercase body in the line. Use the same metrics for cached characters,
caret height, scrolling and hit testing. Keep only the coverage each glyph needs.
The source distribution contains the original TrueType files and the OFL. No system font lookup
or download can change the result. Rasterize the common glyphs once at compile time with
`std:media/font`. Keep the TrueType sources available to clients that need other sizes or scripts.
Use coverage masks for anti-aliasing. A desaturated blue marks the focused title or control.
Title bars have a one-pixel outline on all four sides. Tabs keep their outline when keyboard
focus moves into the panel. The outline communicates selection independently of focus.
Keep controls and hit testing in logical coordinates. Request server decorations for
top-level Wayland windows. Size the buffer for the compositor's preferred scale instead
of stretching a fixed bitmap into a tile. Convert shared edges once at the paint boundary.
Rasterize text at the physical size and keep logical advances for selection and input.
Cache the resulting masks per window and release them when the scale changes.

On Windows, opt the host thread into per-monitor DPI awareness for the lifetime
of its windows. Use the actual client pixels for the renderer and the same scale
for layout, glyphs and pointer events. Never stretch a completed frame for DPI.
The system owns the message loop during an interactive resize. Service paint
requests there with the window's saved context. Keep owned dialogs fixed in
logical units and ignore empty client areas during minimization.
Gradients follow the same clip and popup rules as images. Clip writes, not the domain
of interpolation: otherwise each visible region restarts the gradient.

The renderer clips each control. Grow storage on demand and reuse it across passes.
Do not truncate the focus order or clip stack.

The source tree must suffice to build a desktop tool. Dynamic loading of a toolkit breaks that
contract just as linking one does. The optional window adapter uses native Wayland, X11 or
Win32. Display protocols belong under `std:windowing`, independent of system call bindings.
Prefer a configured Wayland socket. Keep an explicit backend choice for reproducible tests.
Present only complete frames. Do not reuse a shared Wayland buffer before its release.
The visualiser and the window adapter share X11 transport.
Keep the adapter outside the widget module so another host can supply its own event loop.

## Input and composition

The host sets one modifier bit set per input. Match a shortcut by exact equality so that
Ctrl+Shift+S cannot also trigger Ctrl+S. Key repeat belongs to editing and navigation, not commands.
An idle window waits for events. A caller can request a periodic tick to display external frames.
Keep controls in logical coordinates. A fractional zoom rounds the surface size up.
Map the pointer and the displayed pixels through the same inverse transform.

Rows, columns and grids distribute integer remainders without gaps. Resizable splits use pointer
capture. A scroll viewport clips painting and hit testing together. Large lists draw only visible
rows. A modal dialog or context menu owns input until dismissed and restores focus. A tooltip
never takes focus. Menus and tooltips share the surface. A modal dialog has its own native
window, renderer and focus order. Link it to the owner in the window system. Keep servicing
the owner's window while suppressing its input. Closing the child restores the owner's focus.
Some compositors omit window decorations. Paint a contrasting two-pixel frame inside every
modal surface after the controls so it stays visible over a panel of the same color.
Request creation during an input pass. The host owns the child until dismissal or shutdown.

Tables, trees and folding sections borrow the caller's data and expansion state. Numeric controls
and color pickers report changes like sliders. A multiline editor uses the same grapheme and
selection rules as a field. Grow edit records and history bytes with the document. Discard
redo on a new edit. The application can dedicate an allocator and a byte budget to history.
Count record metadata and saved text against the budget. Zero means no explicit budget.
When growth fails or reaches the budget, reuse storage from the oldest complete records first.
Keep the newest contiguous sequence: if a single edit cannot fit, clear the undo chain and
apply that edit anyway. Reserve document space first so a failed text allocation preserves
the selection and both branches. Release owned storage when the editor closes. Keep partial decimal
and exponent input separate from the last valid value. Parse floats at the destination precision.
Prepare glyphs outside the built-in Latin tables before drawing. Grow the cache with the
distinct characters in the text. Keep the actual bitmap sizes for application fonts.
The cache owns this storage until the caller rebuilds or destroys it.

## Vector icons

Use Material Symbols Filled for legibility at 16 px. Keep the SVG paths from Iconify in the source tree.
The paths use a 24-unit square and quadratic curves. Share the signed-area rasterizer with TrueType so text
and symbols use the same coverage convention. A path is data, not an SVG document: do not
interpret styles, scripts, references or external resources.

Keep icon layout in logical units. Rasterize named symbols at the physical
size and share the window's glyph cache across rows. The atlas supplies
the default physical size directly. A custom mask already has pixel dimensions.
Keep the standard set in a separate
module so applications can choose individual paths or supply a different collection.
An icon button uses the same focus, activation and clipping rules as a text button.
Use icons for actions and disclosure state, not as decoration next to titles.

## Other applications

A panel can show a borrowed BGRA image without knowing where it came from. A cooperating
producer can publish frames in shared memory. The consumer must own a complete frame while
drawing it. Never read an in-progress frame or wait for the producer on the UI thread.
This is not access to arbitrary windows. Native window capture needs a separate source.
