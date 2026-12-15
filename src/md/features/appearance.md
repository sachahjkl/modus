# The appearance

The desktop has two appearances: dark and light. The principal chooses one, or `auto`, which takes the light appearance during the day and the dark one at night. This file records where the colors of the two appearances live, who decides the appearance in force, when it changes, and what a change redraws. The rules of the colors are in [`docs/DESIGN.md`](../../../docs/DESIGN.md), "4. Color".

## Composable themes

Settings serves the theme of the principal. It already owns the font,
appearance and contrast. A second writer or a separate preferences daemon
can split a frame between two revisions. Keep the owner worker, settings
page and Presentation event as the publication path.

A theme combines a palette, a font and an icon style. A preset copies all
three choices. The picker sends which components the principal edited.
The settings owner applies those edits to its latest choices at commit.
A component edit cannot restore a font from an earlier frame after
`settings.set` changes the font. A preset still replaces all three choices.
A custom palette starts from the visible colors and edits background, surface,
text, accent, title outline and prompt independently. Derive related
shades once when the choice changes. Keep semantic colors and high
contrast legible. The pointer theme is a separate device setting.

The default is the existing modus appearance and font. The i3 preset
uses a black terminal, a bright green prompt, a #285577 focused title
with a #4c7899 outline and #285577 side rails. Its lower hairline spans
only the space between the rails. The upper hairline spans the full width.
The title has no vertical borders. Tabs and stacks replace the client title.

The settings contract owns the integer WCAG contrast calculation. The picker,
renderer and stored palette validator must agree at the 4.5:1 threshold.

A module inherits the whole desktop choice until the principal overrides
one or more components. Clear a component to resume inheritance, including
future changes. Resolve by the module name supplied by root, never by the
window title. Each window receives only its effective presentation, not
another module's choices. Disk nicknames do not claim a built-in identity.
The console reads the same presentation as other applications. Color the
prompt separately from input and output.

Keep the selected components with the principal's other settings. Publish
a coherent revision only after validation. A diskless session uses the
same page without requiring a writable store. Preserve plan locks, the
day and night rule, and the final authority of high contrast. Do not copy
or rebuild a catalog on every frame.

The global palette and icon style share the chosen-values transaction
with the font. Module overrides use a separate object because one edit
changes either the desktop or one module. The packed directory uses the
remaining bytes of the settings page. A new entry that does not fit
changes neither the store nor the page. A page revision covers both the
desktop choice and the directory. A seat change hides the preceding
principal's theme until the settings owner publishes for the new seat.

## The chosen form

- **One table of color tokens.** A color token is a named color of the design rules: a surface, a concept, a part of the desktop. `graphics.Color_Tokens` holds each token, and `graphics.DARK_COLOR_TOKENS` and `graphics.LIGHT_COLOR_TOKENS` give its value in each appearance. The table is the one place of the values: the desktop, the processes and the light and dark forms of the site read it.
- **A drawer reads a token through the appearance in force.** `graphics.colors` is the record of the tokens of the appearance in force in this process: `graphics.colors.text`, `graphics.colors.card_top`. `graphics.appearance_use` copies the record of one appearance into it. No process holds a value of a token as its own constant.
- **The dark values stay as constants for what is always dark.** `graphics.DARK_KERNEL` and the other `DARK_` constants are the values of the dark appearance. The mark and the tables of the colors of code and of values read them as the accents of the concepts, because those tables are constant data. A process that draws a window never names a `DARK_` constant for what it draws: its window would stay dark in the light appearance. The one use is the pixels of a picture that the process computes, which keep their colors in both appearances.
- **The colors of code and of values follow.** `code_class_color` and `value_kind_color` take the appearance. In the light appearance a class or a kind takes the shade that the light form of the site takes. The scroll bar takes `scroll_bar_colors_of(appearance)`: the light form of the scroll bar is the one of the site.
- **The light appearance is the light form of the site.** The background is the light background of the mark, the cards are white, the text is the dark background of the rules. A concept takes its accent at the shade that keeps 4.5 to 1 on the light surfaces. The blue of the title bar, the chosen blue, the red of the close button and white on them do not change: white keeps its contrast on them in both appearances.

| Token | Dark | Light | Use |
|---|---|---|---|
| `background` | `0x0B1018` | `0xF4F6F8` | Under all cards |
| `point` | `0x18212D` | `0xDDE2E8` | The grid of points on the background |
| `card_top` | `0x17212E` | `0xFFFFFF` | The top of a card |
| `card_bottom` | `0x111822` | `0xF9FAFB` | The bottom of a card |
| `track` | `0x1C2633` | `0xD6DBE0` | The empty part of a bar, a band, a button |
| `shadow` | `0x06080D` | `0xC3CAD2` | The sharp shadow of a menu or a dialog over the desktop |
| `edge` | `0x05070B` | `0x808B99` | The outer line of a menu or a dialog: 3 to 1 on the light surfaces |
| `recess` | `0x0D131B` | `0xF4F6F8` | A list sunk into a card |
| `firmware` | `0x8E7CC3` | `0x7566A1` | The accent at 83 % in the light appearance |
| `boot_program` | `0xE0A040` | `0x906729` | At 65 % |
| `kernel` | `0x4A9CF0` | `0x3571AF` | At 73 % |
| `process` | `0x58D878` | `0x327C45` | At 58 % |
| `memory` | `0x38C0B0` | `0x247C71` | At 65 % |
| `machine` | `0xD070B0` | `0xA15688` | At 78 % |
| `no_entry` | `0xC8C058` | `0x6D6930` | At 55 % |
| `resource` | `0x9AA8C8` | `0x5C6478` | At 60 % |
| `failed` | `0xF06060` | `0xBA4A4A` | At 78 % |
| `not_usable` | `0x4A5563` | `0xA9B2BD` | Not a text: about 2.1 to 1 on a card in both |
| `text` | `0xDCE4EC` | `0x0B1018` | The text |
| `dim` | `0x7C8A99` | `0x4A525B` | The dim text: the dim color at 60 % in the light appearance |
| `text_strong` | `0xFFFFFF` | `0x000000` | The text that an input types, and the outline of the focus |
| `warning` | `0xF0C050` | `0x886D2D` | A state that asks for attention and is not a failure: a warning of the log, a full ring. At 57 % |
| `near_limit` | `0xF2843C` | `0xA85C29` | A measure near its limit: the very high intensity step of a gauge ([monitor_window.md](monitor_window.md)). At 70 % |
| `link` | `0x6CB4F0` | `0x3B6283` | A link of a page of `manual`. At 55 %: it keeps 4.5 to 1 on the track too, the band of a link with the focus |
| `series` | `0x4696FF`, `0xFF963C`, `0x5AE66E`, `0xDC64FA`, `0xE06890`, `0x60D8D0`, `0xD8D860`, `0x9CC040` | `0x3471C1`, `0xA35F26`, `0x32803D`, `0xA44ABB`, `0xB05171`, `0x367A76`, `0x747433`, `0x617828`: at 76, 64, 56, 75, 79, 57, 54, 63 % | Eight colors that tell apart the members of one series |
| `title` | `0x3F7CC4` | `0x3F7CC4` | The title bar of the window in front, at its left |
| `title_end` | `0x162C45` | `0x162C45` | At its right |
| `chosen` | `0x3C76BB` | `0x3C76BB` | A chosen row |
| `title_quiet` | `0x2A3442` | `0xE4E8ED` | The title bar of another window, at its left |
| `title_quiet_end` | `0x161D27` | `0xD3D9E0` | At its right |
| `stop_process` | `0xB82232` | `0xB82232` | The close button |
| `stop_process_pointer_over` | `0xE0343F` | `0xE0343F` | The close button under the pointer |
| `stop_process_quiet` | `0x4E2229` | `0xF2D5D9` | The close button of another window |
| `stop_process_quiet_mark` | `0xC09098` | `0x8E3A47` | Its `x` |

White (`COLOR_WHITE`) and black (`COLOR_BLACK`) are not tokens: white is a text on a fill of the blue or of the red in both appearances, and the pointer is black and white. White is never a text on a card: the title of a card over the desktop (a notification, the preview of a plate, the asker of the powerbox, the plate in front on the bar) is `text_strong`, white on the dark card and black on the white one.

The border of a card is not a token: it is its accent, through `graphics.card_border_colors`. The dark appearance takes the accent toward black (28 % then 14 %), the light one into the white of the card (40 % then 55 %).

## The contrast rules hold in both appearances

The host tests compute each pair that a rule of `docs/DESIGN.md` names, in each appearance (`src/library/modus/graphics`, `palette_colors_test.odin`, `value_colors_test.odin`):

- the text and the dim color on the background and on both colors of a card, and the text on the track, at 4.5 to 1;
- each concept that is drawn as a text (the firmware, the boot program, the kernel, a process, memory, the machine, a module with no entry, a resource, a failure, a warning, a measure near its limit, a link) on the background and on both colors of a card, at 4.5 to 1;
- each color of each intensity step of a gauge on the track and on the background, as a graphic, at 3 to 1 (`intensity_test.odin`);
- a link on the track, at 4.5 to 1;
- each series color on the background and on both colors of a card, at 4.5 to 1, and on the track as a graphic, at 3 to 1;
- white on the chosen blue and on the red of the close button, at 4.5 to 1;
- the strong text on the track, at 4.5 to 1; the dim text on the track as a large text, at 3 to 1;
- each class of code on the track and on both colors of a card, at 4.5 to 1;
- each value kind on the background and on both colors of a card, at 4.5 to 1;
- each color of an icon of the palette on both colors of a card, at 3 to 1;
- the `x` of a quiet close button on its quiet red, at 3 to 1.

A concept is not a text on the track: the track holds the label of a button in the text color, and the typed text in the strong text color.

## The setting and the appearance in force

- **The setting `appearance`**: `auto`, the default, `dark` or `light`. The principal changes it as each other setting: the process `settings`, `settings.set(appearance = .light)` in the console, or the palette.
- **The appearance in force** is `dark` or `light`: the appearance that each process draws now. It is one word of the settings page, `appearance_in_force`, beside the values. With the setting `dark` or `light` it is that value. With `auto` it follows the rule of the day.
- **The rule of the day.** The light appearance from 07:00 to 19:00 of the local time, the dark one from 19:00 to 07:00. At 07:00:00 the light appearance holds; at 19:00:00 the dark one. A system with no date is dark. The rule is one pure procedure in one package (`src/library/internal/settings/appearance`): the process `settings` and the modus tool call it, and host tests check it at each edge. A second package held a copy of the two hours and of the rule; it left, so the hours are one fact.
- **The local time** is the date of the date page and its time zone (`zone_offset_seconds`). The principal chooses the zone with the setting `time_zone`, and the process `date` copies it into the date page ([time_zone.md](time_zone.md)). The default zone is 0: UTC.

## Who writes the appearance in force, and when

- **The process `settings` is the sole writer of the settings page.** The root service creates the page, writes the initial defaults before any process starts, and unmaps its writable mapping right away. No second writer exists.
- **At each change of a setting, at its boot pass, at each date-page change, and at each edge of the day.** The process `settings` evaluates the rule through `appearance.in_force_of` and writes both the values and `appearance_in_force` in one single-writer `settings.write` change, advancing `change_count` and waking waiters. Its loop arms a wait on `date_page.change_count` and sets its wait deadline to `appearance.next_edge` (the next 07:00 or 19:00 of the local time). The setting `dark` or `light`, and a system with no date, give no deadline.
- **No polling.** The process `settings` wakes at a date-page change or at the next day edge, and the compositor wakes only when `change_count` moves.

## What a change redraws

- **Each window once.** The compositor reads the page after each wake. When the values or the appearance in force differ from what it told the windows last, it sends `Presentation` to each window, draws its whole screen again, and writes one line on the log. `display.next_event` gives the new appearance to the process before the event, as it gives the new font.
- **Each frame reads the appearance.** `interface.window_frame_begin` reads the appearance in force from the page. When the appearance or the font changed since the last frame of the window, the next frame of each picture is a whole frame. So a window that the interface package draws never shows two appearances, also when it draws a frame before the event.
- **A change is a number, not an answer.** `display.text_settings_apply` moves `display.text_settings_generation` at each change, and each window keeps the number of its last frame (`interface.text_settings_follow`). The answer `true` of the call goes to its caller only: `next_event` applies the page at the event, before the frame, so a frame that asked for the answer saw no change. A window that reads its events with `next_event` (`rings`, `monitor`) then drew only the records that changed, and each part of its surface that no record covers kept the background of the old appearance: dark bands and blocks around a light content.
- **One line at the first frame of a new appearance.** A window of the interface package writes `interface: <title>: a frame in the light appearance` when it presents its first frame in another appearance than its frame before. A machine test waits for that line before it takes a picture of the window: the picture then holds the new colors. The first frame of a window writes nothing, so the line is one for each window at each change.
- **A window that draws its canvas whole.** `log` draws again at the event `Presentation`, also with no new record. `pages` draws its whole canvas at each read of its reports, each 500 ms.
- **The compositor** draws the background again with its grid of points, the bar, the title bars and the frames of the windows, the menus and the palette, in the tokens of the new appearance. The mark of the bar is drawn again over the new color of the bar, in the colors of the light background in the light appearance.
- **The terminal, the console and the results of the console** draw their cells in the tokens: the text, the dim color, the colors of code, the colors of values, the completion list.

## What does not change

- **The pictures.** A Picture record shows pixels that a process holds: a portrait of the hall of fame, the stage of the process `heron`, the pictures of `paint`. The mark of the bar is the one picture that follows: the compositor draws it again in the colors of the light background of the mark (its darker neck), as the bar of the light page of the site shows it.
- **The pointer.** It is black and white, and its themes are pictures: [../../../docs/POINTERS.md](../../../docs/POINTERS.md).
- **The boot display.** The boot program has no settings page: it draws before the root service exists. The root service draws the boot display again before the boot pass of `settings` reads the store. Both are dark. The process `boot` shows the same display in a window, dark too: the display is the model of the rules, and its colors are its facts.
- **The stage of `heron`.** It is a picture of the process: the mark in its dark variant, on the dark background of the mark, drawn in pixels that the process keeps between frames. A light stage is a second set of pixels of the light variant, drawn again at each change: the stage is the model of the dark mark, and it stays dark. The band under it follows the tokens.
- **A picture that a process computes.** The pictures of `processors` and `workers` are in the series color of each thread in the dark appearance (`graphics.DARK_SERIES`). The legend of a thread takes its series color of the appearance in force: the same hue at another shade.

## The colors of the processes

Each window takes each of its colors from the tokens: no process holds a color value of its own. Where a process drew a color of its own, the color became the token of its meaning:

- **An expected answer and a check that did not pass.** The expected answer is `process`, a refusal that the process expects too: the words of the answer say that it is a refusal (`budget`, `rights`, `origin`, `frames`, `imports`, `limits`). Another answer is `failed`, as the token says: a check that did not pass. A lost addition of `workers` is `failed`.
- **The concepts of a measure.** The records that a process moves are `process`, the kernel entries `kernel` (`clock`, `crowd`, `disk`, `flow`); the time page of `clock` is `memory`. The pages of `budget` and of `monitor` are `memory`; the share of the processor of a process is `process`; a gauge of `monitor` takes the color of its intensity step, `warning` from 60 % and `near_limit` from 85 % ([monitor_window.md](monitor_window.md)); the load of a processor is `machine`; the waits of a lock are waits in the kernel, `kernel` (`processors`, `workers`). The run of `crowd` with one lock is the comparison: `dim`.
- **Values.** A value is in the text color, or in the color of its value kind: the count of `tally` and of `notes` is memory, a generation of `notes` is a version (the color of the boot program). The amounts of `tally` are values in the text color: the sign says whether an amount adds. The mark of a limit of `limits` says the number of the limit: the text color.
- **States.** A warning of the log and a full ring of `rings` are `warning`. A stopped node of `rings` is there and cannot be used: its border is `not_usable`, and its word, which is a text, is `dim`. The word "stopped" of `threads` is `text`: more weight than the dim count of frames of a thread that runs. A guard page of `pages` is a place where an access fails: `failed`.
- **The surfaces.** A band of a row of the log, a card of the count of a process in the log and a node of `rings` are `card_top`, as a band of a table and a card. A line of a ring is `dim`; the empty part of the work of a node is `track`; the line under the counts of `tally` is `track`.
- **`manual`.** A module has one color in the list, in the overview and in the title of its page: `process` for a module that serves calls or that runs, `no_entry` for a library, `failed` for a module that breaks a rule. A heading names the part under it: `dim`, as a name and the title of a column. An export is a procedure, `kernel`; a record is a type, `firmware`; an import is a module, `process`; a replacement is a fact of the machine, `machine`. Code is in the font of the cells and in the text color. A link is `link`. The chosen module of the list is a chosen row: `chosen`, its texts in white. The link with the focus is on a band of the track, with the line of the focus in `text_strong`.
- **Members of a series.** The threads of `limits`, `processors` and `workers`, the processes of the log, the records of `rings` and the three protections of a run of `pages` (execute, write, read) take the series color of their number. A record of `rings` carries its series number, not a color, so it keeps its identity when the appearance changes; `rings` takes the number modulo the count of the series, because a node, another process, writes it.

Three tokens came with this work, each because no token had the meaning: `warning` (the log had the color of the boot program for a warning, a second meaning of one color), `link` (the color of a link is a rule of [`docs/DESIGN.md`](../../../docs/DESIGN.md), "5. Text", and had no token), and `series` (the threads, the processes of the log and the records of a ring each had their own list of hues). A fourth came with the gauges of `monitor`, for the same reason: `near_limit`, because a load near its limit is not a failure, and "one color is one concept" forbids `failed` for it.

## The refused forms

- **The sunrise and the sunset.** They need the place of the machine on the earth, and the system has no such fact. A setting of the place would be a fact of the principal that only this rule reads, and the hours of the light change each day. Fixed hours give the principal a rule that one sentence says.
- **The process `settings` as a service that stays.** It would need a second instance with no window beside the instance of the window, and two writers of the values. The root service already runs, and holds both pages.
- **A wake each minute.** A wake each minute is a polling loop: 1 440 wakes a day for two changes. The root service waits for the next edge.
- **The appearance in force computed by each reader.** Each process would need the date page and the rule, and two processes could draw two appearances at one moment. One word on the page is one answer for all.
- **The appearance as a second set of constants that each process chooses.** A process would hold an `if` for each color, and a process that forgot one would draw a dark part in the light appearance with no fault of the build. The tokens are one record that one procedure changes; the `DARK_` constants are the one exception, and their name says that they do not follow.
- **A remap of each pixel by its color.** A table from each dark value to its light value, applied to the pixels of a surface, misses each color that `mix`, `shade` or a gradient computed, and changes the colors of a picture. The tokens change the colors before the draw.
- **A shade of the background or of the title for a shadow and a border.** `shade(colors.background, 50)` is near black in both appearances: on the light desktop it drew a black box around each menu and dialog. A shadow, an edge and a recess are tokens, so the light appearance gives each its own value.
- **A dark and a light value for each color that a process owns.** Twenty modules held about sixty colors. Each with two values in its process is sixty pairs that no host test reads, and two processes could give one meaning two colors. Each became the token of its meaning, and only three meanings needed a new token.
- **A token named by its module.** A token `rings_blocked` or `manual_heading` holds a color for one window, and a second process with the same meaning takes another. A token is named by its meaning.
- **A color of the rules by its value.** The kernel entries had the value of the boot program, `0xE0A040`. A token by value is a color with a wrong meaning: the kernel entries take the kernel blue.
- **The light series as the dark series at one shade.** At one shade the darkest hue fails on white, or the lightest hue is far darker than it must be. Each member has the shade that keeps 4.5 to 1.

## Subtle points

- **The test machines have a fixed hour.** The tool gives each machine a real-time clock at 01:00 UTC of the day of the host (`-rtc base=`), and keeps the difference to the clock of the host: a check of a date of the machine takes the difference off before it compares by order. So the default `auto` gives the dark appearance in each picture of a test, whatever the hour of the host, and a run of six hours stays in the night.
- **The test of `auto` cannot choose the hour, and need not.** The process `settings` writes the time that the rule read with the appearance that it gave: "the appearance in force is dark: auto, light from 07:00 to 19:00 of the local time; the local time is 01:04 with a zone of 0 s, at 1794791040 s since 1970". The step `Appearance_Auto` of the tool checks the date by order against the clock that it gave the machine, then calls the same rule over that date and that zone, and compares the two appearances. A zone of `+08:00` moves the local time of the test machine into the day: the same step then checks the light appearance in the line of `settings` ([time_zone.md](time_zone.md)).
- **A frame and the event.** A window can draw a frame between the new page and the event `Presentation`. The read of each frame makes that frame whole, so the event then draws a whole frame of the same appearance: one more frame, never a mix.
- **Two readers of one change.** The event and the frame both apply the page; whichever comes first makes the change. The number of the changes, compared at each frame, gives one whole frame whatever the order. Several changes between two frames are one whole frame.
- **The track is not a surface for a concept.** In the light appearance a concept at its light shade has about 3.6 to 1 on the track. No rule draws a concept as a text there; a process that did would fail the contrast.

## State

Built: the two appearances as one table of tokens, the setting and the appearance in force on the settings page, the rule of the day with its host tests, the sole writer and edge timer in `settings`, the compositor, the interface package, the palette, the terminal and the results of the console in the tokens, each window of a process in the tokens, the host tests of the contrast in both appearances, and the machine test that sets `light`, `dark` and `auto` and takes `desktop_light.png`, `console_light.png`, `monitor_light.png`, `rings_light.png` and `time_page_light.png`.

Left: none of the work of this design.
