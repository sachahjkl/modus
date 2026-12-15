# The window of settings

The window of the process `settings` is where a principal reads and changes the choices of the settings page ([`docs/FONTS.md`](../../../docs/FONTS.md), "7. The setting"). This file records the form of the window: what it shows, how it reflows, and what it does not offer. The page, the store and the exports are in the guide; the time zone is in [time_zone.md](time_zone.md); the languages in [interface_language.md](interface_language.md); the appearance in [appearance.md](appearance.md).

## Keyboard choice in the desktop bar

The layout in the protected window belongs to the field, not the principal.
Both desktop bars show the current session layout. Open a menu at the
badge and select a layout without moving focus to another window.
Only the settings page confirms the change. Send the choice through
Keyboard_Layout_Set. Settings remains the only writer. An open Settings
window consumes the request itself. Otherwise a single pass applies it.
Keep browser hints separate from explicit choices in an open window.
Tag each menu with the seat generation when it opens. A delayed request
cannot follow a principal switch. If the control ring fills, keep the
latest selection until there is room. Clear the worker request only
after applying it so a closing window cannot lose it.

## Purpose

A principal who opens the window must see each choice, what it does, the value in force, and change it with one press or one key. The window is also the first window that a principal resizes to fit a small screen at a large scale, so it must reflow cleanly down to 400 × 320 logical pixels.

## Constraints

- **One piece of information once.** A title, a line and a control do not repeat one fact. The value in force is the selected segment or stop, not a text beside it.
- **The window is the preview.** Each window draws again in the new font, appearance and scale at the next frame.
- **The scale is the whole range.** Each member of `scale_factor.Scale`, from 1 to 2, is a value that a principal sets ([desktop_to_browser.md](desktop_to_browser.md), "The reference screen"). The window of settings fits the least work area at 2, so the principal can always set the scale back.
- **The time zone is a fixed offset.** The contract holds minutes from UTC, with no summer time ([time_zone.md](time_zone.md)).
- **The frame of the window is drawn at the scale of its surface.** The records are logical; a pointer event is logical.

## The chosen form

- **Sidebar navigation and live search.** From 580 logical pixels wide, a left sidebar (`SIDEBAR_WIDTH :: 176`) shows a live search filter (`interface.text_input`) and category rows (`All`, `Display`, `Pointer`, `Keyboard`, `Region and language`, plus `Modules` when dynamic module settings are discovered). Below 580 logical pixels, the sidebar collapses into a compact horizontal `tab_bar` above the content pane so narrow windows down to 400 px keep full width for controls. `All` is selected on open so every core section and all 7 act names (`settings.set:*`) are active immediately.
- **Rich native controls.** Enum settings (`Appearance`, `Color stripes`, `Grid fit`) use `interface.segmented_control`, keeping distinct clickable labels for each option while registering each setting's act name for palette navigation. `Scale` uses the 9-stop interactive track (`100 %` to `200 %`) with machined gradient fills and hover states.
- **Keyboard layout.** A press selects the layout of the visible row, even before the list has focus. The list owns Enter only while focused. The active mark follows the settings page. The picker reports a lock, a refused change or a session-only choice beside the list, where the principal made the choice. A refusal lasts until a new picker result, a reload or a change of the committed layout through `settings.set`. Unrelated calls keep the refusal.
- **Searchable lists.** Font and pointer previews start on the active choice. Hover previews a row without applying it. Only the list whose search field has focus handles navigation and Enter. This keeps one list from changing a setting while the user types in another field. The pointer preview uses the same logical sizes as the compositor.
- **Pointer resources.** Settings reads the same two immutable theme files as the compositor. It uses their arrow, text and hand pictures for the current appearance. A missing file gets no substitute drawing. The desktop test checks the preview against the signed assets and checks text outside the picker after each selection.
- **Dynamic module settings cards.** Alongside the four core sections, the window reads the boot image and discovers every other module that declares a `set` export with optional parameters, rendering one card per discovered module via `modus:layout` with off-thread service calls.
- **Right-click context menu and `Ctrl+K` command palette.** Right-clicking opens a compact section menu; `Ctrl+K` or `Ctrl+Shift+P` (or clicking the `Ctrl+K` footer pill) opens `interface.Command_Palette_State` for instant fuzzy jump to any section or direct toggle of appearance, font, and scale.
- **Slim status footer.** A 24 px footer bar replaces the static keyboard action bar: a status badge on the left (`Kept in store` or `Session only`), and an interactive `Ctrl+K` pill on the right cleared by 22 px from the bottom-right resize grip.
- **The window is resizable** from 400 × 320 to 1024 × 800 logical pixels, opening at 784 × 624 logical pixels so the sidebar and content split shows immediately on the desktop.

## Theme picker

A keyboard activation ends the input batch so the next Tab uses the
updated focus order. If Enter waits for a search result, Tab can move
focus without cancelling the selection. Theme controls cannot submit
changes until the result for that query selects the scope or shows no
match. Enter in the preset gallery keeps the selected preset while it
waits. Apply that preset to the scope selected by the result. If the
module query changes or has no match, discard both pending selections.

Appearance has its own category. The narrow sidebar uses icons. At low
heights the sidebar reduces row spacing to keep every category in view.

The picker starts with the desktop scope. Search the module list by name.
Use bounded lists for modules, palettes and icon styles. The theme gallery
uses the same search and scroll model with a row of cards as its unit.
The layout depends on the viewport, not the number of choices.

Display and Appearance share the font picker and specimen viewer. A separate
button for each font makes the settings page grow with the catalog.
Each picker keeps its own search and scroll position. The owner worker
builds the matching row index in an inactive buffer. The window exchanges
buffers at a frame boundary. It never waits for a search to finish.
Each result belongs to one query and active font.
Other modules use the stable module name. Preview cards show window
chrome, console text, and the colors of the preset before it is applied.
Selecting a preset replaces all components. Font, icon style and palette
can also be selected independently. A module can return each component
to the desktop choice without changing its other overrides.

The custom palette is a draft seeded from the effective colors.
Apply sends one complete palette after all six values pass validation.
Cancel drops the draft. Changing scope drops the draft as well.

## Key repeat

The Keyboard card keeps the initial delay and the repeat rate separately.
The default is 200 ms, then 50 presses per second, for short holds while editing.
The input service waits in whole milliseconds. One millisecond is the
shortest delay and sets the fastest rate at 1,000 repeats per second.
Zero disables repeat without losing the delay. The page holds the delay
in a 32-bit unsigned word. The store and plan use `repeat_delay_ms` and
`repeats_per_second`. New names prevent a stored preset index from
becoming a delay or rate.
The delay slider covers the first second for easy pointing. A longer
typed delay extends the track. Its range stays fixed during a drag. Enter commits a complete number so intermediate
digits never change the rate of a held key. Escape discards the edit.

## Saved settings in System

An open store says nothing about the last read. A refused read of either
object blocks writes until both reads succeed. A missing object clears
its cached length. Otherwise the next edit can restore deleted choices
from the read buffer. A malformed record and a malformed language list
have separate states. Replacing one cannot repair the other.

## Window startup

The window opens with the settings page and the built-in font. It draws
before starting the store owner. The owner maps the fonts and pointer
pictures into a private result. The mappings stay read-only for the life
of the process. The owner publishes the result under the queue lock and
wakes the window. Only the window installs fonts and picture memories,
between frames. A full redraw replaces text even in unchanged records.

The result has its own pending flag. A later choice publication cannot
replace it. The owner drains edits queued during startup after reading
saved choices. Until the owner publishes the result of a write, the
window uses the latest edit of each field for the next input. Taking a
write from the queue is not an acknowledgement. Only the owner merges
edits into the committed page. A refused thread start stops the process.

The discovery worker scans the boot image after the first frame. The
window sees an empty list until the worker publishes the complete scan.
The store owner validates both font objects before publication. Layout
and drawing receive the same accepted bytes. Missing or refused outlines
leave the built-in font in use. Only the final result warrants a warning.

## Live services

The bar can request a tab while the settings window is idle. After
storing the category, root wakes the waiter on that word before it
unmaps the page. A new window reads the word on startup. A running
window needs no other event to notice it.

Settings keeps service calls on the discovery worker. The sound, network
and compositor services can answer at different times. The interface reads
the last complete snapshot and queues actions. A slow reply must not stall
input or window resizing.

Only a successful inventory can supply rows. A failed poll clears the
snapshot, including its controls. An empty inventory and an unavailable
service have different captions. The master volume remains a session
setting even without an audio graph. No device name, address or speed
is inferred from the virtual machine used for development.

A quiet tab stays open. It cannot depend on a redraw to renew a polling
deadline: the network interval equalled the old expiry, so the first
unchanged sample could stop updates. The window publishes which panels
it drew. Only the worker owns the poll deadlines.

## Refused forms

- **A sample card of the text of the system.** The live desktop and the window itself are the preview.
- **A static bottom action bar listing `Tab`, `Shift+Tab`, `Enter`.** Standard desktop focus keys need no permanent footer bar; the slim status footer gives real store status and command-palette access.
- **Named zones with rules of summer time.** The contract holds a fixed UTC offset.

## Subtle points

- **One writer, the store first when present.** When `settings` has a private store, a change is written to the store first, then to the page (`change_decision`).
- **A storage connection does not imply a private store.** Even without a data disk, the window maps fonts and pointer themes from read-only image trees. The root service names the storage mode in the context of each settings pass. In session mode the page carries choices across passes. A refused read in private store mode never selects session mode.
- **One process settings at a time.** The root service raises the running window on a second start.
- **The act names.** Each of the seven core settings registers `settings.set:<setting>` on its active control when visible, so the Super palette jumps directly to it.
- **The element names are the labels.** Each option segment, scale stop, and language button keeps its distinct label as its element name.

The frame input holds only one press. A release ends the input batch so
that a click on Keyboard and a click on French reach different frames.
Otherwise the second press replaces the first before the sidebar sees it.

## State

Built: sidebar navigation with collapsible narrow tab bar, live search filter, segmented controls, machined scale track, dynamic module cards, right-click menu, `Ctrl+K` command palette, slim status footer, resize from 400 × 320 to 1024 × 800, and host layout tests. Left: named zones with summer time.
