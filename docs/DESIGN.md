# The design rules

These rules say how a process of this system looks. They are taken from the boot display (`src/library/modus/bootscreen/`). The boot display is the model.

A new graphical module follows these rules. The modules of the desktop that came before do not follow all of them yet: see "State" at the end.

**Why rules.** One look across the system lets a reader trust what a screen says: a value always has the font of the cells and the color of its kind, a concept always has its color, and each number on a screen names the record that it comes from. The rules live as one table of color tokens (`src/library/modus/graphics/rules.odin`), with a value in the dark and in the light appearance, so a change of a color changes every process and the site at once.

**For whom.** A reader who writes a graphical module, and a reader who changes the desktop or the site.

**Read before.** Nothing. `INTERFACE.md` gives the package that draws the elements; `FONTS.md` the fonts.

**The map of this guide.** Sections 1 to 8: what is on the screen, forms, surfaces, color, text, spacing, cost, decoration. Section 9: the desktop. Section 10: the elements. Section 11: the mark. Section 12: the card of the boot image. "State": which modules follow the rules.

![The boot display, the model of the rules: the stages of the start on a line of time, the memory, the machine, the boot image, the processes](screenshots/boot.png)

The rules live as one table in `src/library/modus/graphics/rules.odin`: the spacing tokens, the text size tokens, and the color tokens (the surfaces, the colors of the concepts and the colors of the desktop) in the dark and the light appearance, with `mix`, `shade`, `block` and `gradient`. The compositor and the processes read a token through the appearance in force (`graphics.colors.text`); the boot display reads the dark values (`graphics.DARK_TEXT`). A process does not repeat a color of the rules as its own constant. The tables of this guide name a token `colors.text`.

## 1. What is on the screen

- Each thing on the screen is a fact of a record. A display invents nothing.
- Each card has a caption that names its record, for example `Boot_Report.stages`. A reader can find the source of each number.
- A record that is all zero is valid. Its card says "not known yet", in the dim color. A card never shows a zero as if it was a measure.
- A size on the screen carries a fact when it can: the width of a stage is its duration, the width of a part of a size strip is the size of its file. A form has a least width, so that it stays visible.
- A name is whole or absent: a form that is too narrow for its name shows no name, and the name is said elsewhere when a reader needs it. A name is never cut.
- A step is an interface, not a printed line: a list of steps shows each step with its state ("done", "now", "failed").

## 2. Forms

Forms are rectangles by preference, because a rectangle can carry a measure (its width or its height) and lines up with its neighbours. Other forms are allowed where they say more.

- Rectangular forms are the preference of the design, not an absolute rule. A form is a rectangle unless another form says more. Any geometry can be drawn, sparingly; a round form can be right in some cases. The look to avoid: everything is a rounded blob.
- A point or a mark is a square.
- A line is a rectangle that is 1 or 2 pixels thick.
- Lines at an angle are allowed. The boot display keeps its own use of them: a part that has no measure on this scale (the firmware before the line of time).
- The look is sober by choice. A shadow is sharp, with no blur. Transparency is used only where it informs, as a menu over the window that it acts on. An animation is short, and only says a change of state. A blur comes later, with the GPU.
- These rules are the look of the desktop of the system. They are not limits of the draw table: a process can draw any form, alpha, paths and effects (`PROPERTIES.md`, "18. One 2D interface: the draw table").

## 3. Surfaces

A surface is a level of depth: the background, a card on it, and a track inside a card. The sign of depth of these levels is a gradient from lighter at the top to darker at the bottom. A surface that lies over another one, as a menu or a window over the desktop, can also have a sharp shadow (section 2).

There are three levels. Each is a color token of the package, with a value in each appearance (section 4, "The appearances").

| Level | Token | Dark | Light | Use |
|---|---|---|---|---|
| Background | `colors.background` | `0x0B1018` | `0xF4F6F8` | Under all cards. A grid of points of 2 pixels, each 24 pixels, lies on it, in `colors.point` (`0x18212D`; `0xDDE2E8`) |
| Card | `colors.card_top`, `colors.card_bottom` | `0x17212E` at the top to `0x111822` at the bottom | `0xFFFFFF` to `0xF9FAFB` | The frame of one subject |
| Track | `colors.track` | `0x1C2633` | `0xD6DBE0` | The empty part of a bar, a band or a tube |

A surface that lies over the desktop, as a menu or a dialog, takes three more tokens. Each is darker than a card in both appearances. A shade of the background in the light appearance is near black: a black box around a light card, not a depth.

| Part | Token | Dark | Light | Use |
|---|---|---|---|---|
| Shadow | `colors.shadow` | `0x06080D` | `0xC3CAD2` | The sharp shadow of a menu or a dialog; under 2 to 1 on the light background |
| Edge | `colors.edge` | `0x05070B` | `0x808B99` | The outer line of a menu or a dialog; 3 to 1 on the light background and cards |
| Recess | `colors.recess` | `0x0D131B` | `0xF4F6F8` | A list sunk into a card: the stores of the dialog of the powerbox |

- A surface has a color that goes from lighter at the top to darker at the bottom. This is the sign of depth of the three levels.
- A card has a border of 1 pixel in its accent, darker at the bottom (`graphics.card_border_colors`). In the dark appearance it is the accent at 28 % at the top and 14 % at the bottom. In the light appearance it is the accent mixed into white, 40 % at the top and 55 % at the bottom: the dark rule on a white card is a black frame.
- A full part of a bar goes from 120 to 130 % of its color at the top to 78 % at the bottom.

## 4. Color

Color carries meaning, so each color names one concept of the system: the kernel is always blue, a process always green, a failure always coral. The table is in `src/library/modus/graphics/rules.odin`, and every process reads it.

One color is one concept, as one term is one concept.

| Concept | Token | Dark | Light |
|---|---|---|---|
| Firmware | `colors.firmware` | `0x8E7CC3` | `0x7566A1` |
| Boot program | `colors.boot_program` | `0xE0A040` | `0x906729` |
| Kernel | `colors.kernel` | `0x4A9CF0` | `0x3571AF` |
| Process | `colors.process` | `0x58D878` | `0x327C45` |
| Memory | `colors.memory` | `0x38C0B0` | `0x247C71` |
| Machine | `colors.machine` | `0xD070B0` | `0xA15688` |
| A module with no entry export | `colors.no_entry` | `0xC8C058` | `0x6D6930` |
| A resource of the boot image | `colors.resource` | `0x9AA8C8` | `0x5C6478` |
| Failed | `colors.failed` | `0xF06060` | `0xBA4A4A` |
| Stop a process | `colors.stop_process` | `0xB82232`: a rich red, the color of the close button of a window | `0xB82232` |
| Not usable | `colors.not_usable` | `0x4A5563` | `0xA9B2BD` |
| Text | `colors.text` | `0xDCE4EC` | `0x0B1018` |
| Dim text | `colors.dim` | `0x7C8A99` | `0x4A525B` |
| Strong text: the text that an input types, the outline of the focus | `colors.text_strong` | `0xFFFFFF` | `0x000000` |
| Warning: a state that asks for attention and is not a failure (a warning of the log, a full ring) | `colors.warning` | `0xF0C050` | `0x886D2D` |
| Near its limit: a measure near its limit, the very high intensity step of a gauge | `colors.near_limit` | `0xF2843C` | `0xA85C29` |
| Link | `colors.link` | `0x6CB4F0` | `0x3B6283` |

- The state of a thing has three colors: the color of the boot program while it starts, the color of a process when it runs, the color "failed" when it failed. A state that asks for attention is a warning; a thing that is stopped and cannot be used is "not usable".
- Two neighbours of one concept take two shades of its color, so that their limit is visible.
- If a thing has an identity (a hash), its color can come from the hash. A thing that changes takes a new color.
- **The series colors** (`colors.series`) tell apart the members of one series: several things of one kind that no concept tells apart, as the threads of a process, the processes of the log, the records of a ring, the protections of a page. A member takes the series color of its number; a ninth member takes the first color again. A member is never the only sign: a number or a word names it.

| Number | Dark | Light |
|---|---|---|
| 0 | `0x4696FF` | `0x3471C1` |
| 1 | `0xFF963C` | `0xA35F26` |
| 2 | `0x5AE66E` | `0x32803D` |
| 3 | `0xDC64FA` | `0xA44ABB` |
| 4 | `0xE06890` | `0xB05171` |
| 5 | `0x60D8D0` | `0x367A76` |
| 6 | `0xD8D860` | `0x747433` |
| 7 | `0x9CC040` | `0x617828` |

- A process takes each color from the tokens, by its meaning: no window holds a color value of its own. A picture that a process computes keeps its pixels: its legend takes the token.
- A color never stands alone for a fact: a text or a place says the same fact.

### The intensity of a gauge

A gauge is a bar on the track whose length is a share: the memory in use, the processor share of a process. A gauge takes the color of its intensity step (`glossary/text.md`), from `graphics.intensity_of` and `graphics.intensity_color`:

| Step | From | Color |
|---|---|---|
| Normal | 0 % | The concept that the gauge measures: `memory`, `process` |
| High | 60 % (`INTENSITY_HIGH_PERCENT`) | `warning` |
| Very high | 85 % (`INTENSITY_VERY_HIGH_PERCENT`) | `near_limit` |

- A share at a threshold is in the higher step. A share past 100 % is very high.
- Three steps, never a continuous hue: each color keeps one meaning, and the number beside the gauge says the value.
- Each color of each step keeps 3 to 1 as a graphic on the track and on the background, in both appearances; host tests compute each pair (`src/library/modus/graphics/intensity_test.odin`).
- The design: `src/md/features/monitor_window.md`.

### The appearances

The desktop has two appearances: dark and light. The setting `appearance` chooses one: `auto`, the default, `dark` or `light` (`docs/FONTS.md`, "7. The setting"). With `auto` the light appearance holds from 07:00 to 19:00 of the local time, and the dark one at night; a system with no date is dark. The settings page holds the appearance in force, and each window draws once at a change. The design: `src/md/features/appearance.md`.

- **One table.** Each color of the rules is a color token, with one value in each appearance: the tables of sections 3 and 4. `graphics.colors` holds the tokens of the appearance in force of a process; `display` gives it the appearance of the settings page, and the interface package reads it at each frame.
- **The light appearance is the light form of the site.** The background is the light background of the mark, a card is white, the text is the dark background of the dark appearance. A concept is its accent at the shade that its value kind has on the light page of the site: the same color in a window and on a page.
- **What does not change.** The blue of the title bar, the chosen blue, the red of the close button, and white on them: white keeps its contrast on them in both. The pointer is black and white. The boot display is dark: the boot program draws before any setting is read, and the display is the model of the rules. A picture keeps its pixels; the heron button stays night blue, and its heron keeps the colors of the dark background.
- **The colors of code, of values and of the scroll bar** have a value in each appearance: `code_class_color`, `value_kind_color` and `scroll_bar_colors_of` take the appearance.
- **The contrast.** Each pair that a rule of this guide names keeps its bound in both appearances: a text 4.5 to 1, a large text and a graphic 3 to 1. A series color is a text on the background and on a card, and a graphic on the track; a link keeps 4.5 to 1 on the track, the band of a link with the focus. Host tests compute each pair from the table (`src/library/modus/graphics/appearance_test.odin`, `palette_colors_test.odin`, `value_colors_test.odin`). A concept is never a text on the track: in the light appearance it has about 3.6 to 1 there.
- **The windows of the processes** take each color from the tokens, so each follows the appearance. Two things stay dark: the boot display, and the stage of `heron`, a picture of the dark mark on its dark background.

### The colors of code

Code has one set of colors wherever it is shown: on the site, and in the console of the system. The table is `src/library/modus/graphics/code_colors.odin` (`Code_Class`, `code_class_colors`); the site (`tools/modustool/site/site_code.odin`) and the terminal (`src/library/modus/terminal/code_runs.odin`) read it. Each class is an accent of the concepts, moved toward white on a dark surface and toward black on the light page of the site.

| Class | What | Accent | Dark: shade, color | Light: shade |
|---|---|---|---|---|
| Keyword | A word of the language | Kernel | 115 %, `0x64AAF2` | 55 % |
| Type | A type, or a name in the place of a type | Firmware | 115 %, `0x9E8FCB` | 60 % |
| Literal | A number, a text, a constant, a member | Memory | 100 %, `0x38C0B0` | 50 % |
| Name | The name of a function or of a declaration | Process | 100 %, `0x58D878` | 45 % |
| Directive | A directive or an attribute | Machine | 115 %, `0xD785BB` | 55 % |
| Comment | A comment, or words that are not code: quiet | Dim | 125 %, `0x9CA6B2` | 60 % |
| Punctuation | An operator or punctuation: quiet | Dim | 140 %, `0xB0B8C1` | 50 % |

- A part with no class has the color of the text around it.
- Each class has at least 4.5 to 1 on each surface that shows code: the block of code of the site in both forms, and the background and the card in the terminal. Host tests compute each contrast.
- On a chosen row (`colors.chosen`, section 10), no class keeps that contrast: the row is white.

### The colors of values

A technical value has one color wherever it is shown: on the site, and in the processes of the system that show values of mixed kinds, as the log does. The kinds are the value kinds (`glossary/project.md`, `src/library/modus/contract/value_kinds`), one enumeration for the site and the system. The colors are one table, `src/library/modus/graphics/value_colors.odin` (`value_kind_colors`); the site (`tools/modustool/site/site_values.odin`), the process `log` and the drawers of the console read it. The console gives a field of a record the kind that its description states (`CONSOLE.md`, "The drawers"). The site keeps only what is its own: the title and the meaning of each kind (`docs/SITE.md`, "The kinds of values"). The icon of each kind is one table too ("The icons of the kinds"). No kind and no color is new: the log uses the kinds of the site, so no new decoration exists.

The kinds that the log writes, on a dark surface (contrast on the background `0x0B1018`, the top of a card `0x17212E`; a band of a row of the log is the top of a card):

| Kind | Accent | Color | Contrast |
|---|---|---|---|
| Number | Memory | `0x38C0B0` | 8.47 / 7.22 |
| Size | Memory | `0x38C0B0` | 8.47 / 7.22 |
| Time | Boot program | `0xE0A040` | 8.42 / 7.17 |
| Module | Process | `0x58D878` | 10.45 / 8.90 |
| Version | Boot program | `0xE0A040` | 8.42 / 7.17 |
| Status | Failed | `0xF06060` | 5.94 / 5.06 |

- A part with no kind has the color of the text around it.
- Each kind has at least 4.5 to 1 on the background and on both colors of a card, in both appearances (`src/library/modus/graphics/value_colors_test.odin`), and on both surfaces of a table of the site in both forms (`tools/modustool/site/site_values_test.odin`).
- A color is never the only sign: the text of the value and its unit say the same fact.

### The icons of the kinds

A kind has one icon wherever it is shown: on the site, and in a list of the desktop whose rows are of several kinds. The kind icons (`glossary/desktop.md`) are one table of cells, `src/library/modus/kind_icons`, as the heron of the mark is one table of cells (section 11). The site draws the cells as the rectangles of an SVG picture (`docs/SITE.md`, "The kinds of values"); the system draws them as rectangles of whole pixels (`interface.draw_kind_icon`). No second set of icons exists.

- **The grid** is 12 by 12 square cells (`kind_icons.ICON_SIZE`). A cell is one pixel in a row of a list: the icon is 12 pixels, in the middle of the 24 pixels of the row. A larger icon has cells of 2 or 3 pixels: 24 or 36 pixels. No icon is scaled by a filter, so each edge is on a whole pixel.
- **The form** is cells only: rectangles, and lines at an angle as steps of cells. An icon has no curve, no shade and no second color.
- **The color** is given by the display that draws the icon: the color of the value kind, or the color of one fact of the thing (the palette, section 9). The table of the icons holds no color.
- **The contrast** of an icon on its surface is at least 3 to 1, the bound of a graphic that carries a fact. On a chosen row an icon is white, as the text is.
- **An icon never stands alone**: the row says the kind in words too. A reader who sees an icon for the first time reads the word.
- **The cost**: an icon is at most 20 rectangles (`kind_icons.RECTANGLE_LIMIT`): a run of cells of a row is one rectangle, and a run that the rows under it repeat exactly is one rectangle with them. The icons of the palette take 3 to 16.

The icon of each value kind:

| Kind | Icon |
|---|---|
| Number | A hash sign |
| Size | Three stacked bars, each wider than the one above |
| Time | A square with two hands |
| Handle | A square ring on a stem |
| Value | One small square |
| Grant | A check mark in steps |
| Status | A flag on its pole |
| Type | Two angle brackets, `< >` |
| Operation | A line into a box |
| Command | The prompt of a console, `>_` |
| Module | A block with a notch in its top |
| File | A page with a corner of steps |
| Guide | A page with three lines of text |
| Term | The capital letter T |
| Version | A tag with a hole |
| Yes | A filled square |
| No | An empty square |
| Procedure | Two parentheses |
| Constant | A lock |
| Variable | A cross of two diagonals |

The desktop lists four kinds of things that are not values (`kind_icons.Desktop_Kind`):

| Kind | Icon |
|---|---|
| Window | A frame under a title bar of three rows |
| Setting | Two sliders: a line with a knob at the left, a line with a knob at the right |
| Export | An arrow out of a box: the reverse of the icon of an operation |
| Stop: an act that destroys | A full block with a cross cut out of it, as the close button of a window |

- **Where the icons show**: the site; the rows of the palette and the candidates of a field of its form (section 9).
- **Where they do not show**: a list whose rows are all of one kind and of one state (a menu of the bar), a heading of a group, a text grid of cells (the console and the completion list of the terminal: an icon is not a character of the font).
- A host test draws each icon as text in its log, and checks that each icon is 12 by 12 cells, has at least 12 cells, differs from each other icon, and that its rectangles cover each of its cells once (`src/library/modus/kind_icons/kind_icons_test.odin`).

## 5. Text

- **Two fonts** (`docs/FONTS.md`, section 12.6):
  - **The interface font, B612** (proportional): each text that names or explains: the title and the caption of a card, a label, the name of a button, a line of a list or a menu, the title of a column, a sentence of help.
  - **The font of the cells, Paper Mono** (monospace): each value, and each text that a reader compares character by character or copies: a number in a column, a hash, an address, a text that is typed, code, the console, the terminal, a text grid.
  - Both draw at one text size: the height of a line. A label and its value at one text size share one line.
  - A text is measured in the font that draws it, and an element cuts a text to its box: no text passes its element in either font.
  - With no interface font (absent, refused, or the setting `font` is Spleen 8x16), each text is in the font of the cells, with the same layout rules.
  - The compositor follows the same rule: the buttons of the bar, the lines of its menus, the titles of the windows, the names, the sentences and the hints of the palette are in the interface font; the clock, the date, the text that is typed in the palette and the counts of the menus and of the palette are in the font of the cells. The mark and its name in square cells do not change. The places of the buttons and of the lines come from the widths of their texts in the font that draws them (the bar layout).
  - **The boot display, by design, in Spleen only**: the boot program holds no glyph cache, so the display is in Spleen, a bitmap font drawn for several sizes, as a text grid is, and the root service and the process `boot` draw the same pixels. Its titles, its names and its values are in that one font. It is laid out in logical pixels, a panel of 976 x 708, and its scale is one of the sizes of Spleen, as the console of Linux takes a font by the resolution: 1 (8x16), 1.5 (12x24), 2 (16x32) or 4 (32x64), the largest whose panel fits the screen with a margin of 8 pixels, in the middle of the screen; on the reference screen, 1.5. Each letter fills its cell (`src/md/features/boot_display_scale.md`).
- The font of the cells: the vector font by default, drawn with a coverage for each subpixel band; Spleen 8x16 as the fallback and as the other value of the setting `font` (`docs/FONTS.md`).
- **The text sizes of the desktop are tokens**, in logical pixels:

| Token | Text size | Use |
|---|---|---|
| `text_caption` | 14 | A caption: the caption of a card, a label under a value, the help line of the chosen row of the palette, the hash prefix after a nickname in the menu of the windows and in `monitor` |
| `text_body` | 16 | Each other text, the heading of a group of a list too |
| `text_heading` | 24 | The page heading: the title of a page of `manual` |
| `text_large` | 32 | The one number of a card |
| `text_largest` | 48 | The one number that a whole window or panel is about: the result of the palette |

- A process can draw a text at any size from 4 to 128 logical pixels (`src/md/features/text_rendering.md`). The desktop and the elements of the interface package use the tokens only, so the texts of two windows line up.
- 14 is the smallest size at which both fonts keep an x-height of 6 whole rows; 24 is a whole count of pixels at each scale factor.
- **Each element is sized from the measure of its text at its size.** Its height is the line of its size times its lines, never a line of 16.
- **Two sizes on one line share one baseline**: the caption of a card is on the baseline of its title, the hash prefix on the baseline of the nickname.
- **A label under a value starts at the line of the value**, with no gap: the line holds its descent. A caption is in the dim color, and keeps 4.5 to 1 on each surface of a card; on a chosen row it is white.
- **A page heading is over the content of the page** and stays when the content scrolls. A heading or a caption wider than its box goes on more lines.
- The font of the cells is monospace: its advance is half the text size, a half up to a whole pixel, the width of a cell, so a layout in cells holds with the vector font and with Spleen. A line is two cells high: 16 at the body, 14 at the caption. A glyph of the font of the cells stays inside its cell.
- The boot display takes no text size token and is not drawn by the text rendering module: its text is Spleen in cells of 8 x 16 logical pixels, at the size of Spleen of its scale (above).
- An enlarged picture of the screen shows colored edges on each letter: the subpixel bands, not a fault. The setting `subpixel_order` `none` gives gray edges.
- The title of a card is in capital letters, in the bold weight of the interface font, in the accent of the card, after a bar of 4 x 16 pixels in the same accent.
- The system has no italic face. Where a text has italics (the documentation of a module in `manual`), the words have a line of 1 pixel under them, in the dim color, and keep their color. A link in such a text is a name in the color of a link; a link that a click opens also has a line of 1 pixel under it, in its color.
- A name is in the dim color. A value is in the text color. A measure of a concept is in the color of that concept. Where values of mixed kinds follow one another, as in a line of the log or a table of the site, each value is in the color of its value kind (section 4, "The colors of values").
- A card has at most one number in the large size: the number that the card is about. What it counts is a caption under it.
- Numbers of one column are aligned on the right, each with its unit.
- A sentence follows the language rules of the project: short, exact, one term for one concept.

## 6. Spacing

The spaces between the elements come from a few named lengths, the spacing tokens, so that the elements of different processes line up and a reader's eye can follow a column. A place and a size are any count of logical pixels; no grid binds them.

| Token | Length | Use |
|---|---|---|
| `gap` | 8 | The space between two cards, between two buttons, between a name and its value |
| `margin` | 16 | The space inside a card, from its border to its content |
| `title` | 40 | The height of the title of a card |

- The tokens are the constants `graphics.GAP`, `graphics.MARGIN` and `graphics.TITLE` of `src/library/modus/graphics/rules.odin`, beside the text size tokens `graphics.TEXT_CAPTION` to `graphics.TEXT_LARGEST`.
- A space between two elements of the desktop is a token, or a sum of tokens. A size that a content gives (the width of a text, of a picture, of a column of values) is that size, with no round up.
- A line of text is its text size (section 5). The height of a text is its lines times its line: 14 for a caption, 24 for a page heading, 32 for the number of a card.
- A label under its value takes no token: it starts at the line of the value. A space between two elements that say two things is a token.
- The tokens are in logical pixels. At a scale factor in eighths, each token is a whole count of pixels of the screen (`docs/glossary/desktop.md`, "Scale factor").
- A window is placed where the principal puts it, to the pixel, and a drag of an edge gives the size that the pointer gives, to the pixel. The compositor places a new window at steps of tokens (section 9).
- The fixed sizes of an element are not tokens: the bar of 32 pixels, a button and a line of a list of 24, the scroll bar of 17.

## 7. Cost

Drawing must stay cheap and the same on every machine: integers, rectangles, and no image file to decode.

- Drawing is `fill` of rectangles with integer arithmetic. No floating point and no image file. The glyphs of the vector font are drawn by each process from the font outlines, in integers, into its private glyph cache, and a text draw blends their words (`docs/FONTS.md`).
- A photograph is not a form of the design. The one place of photographs is the hall of fame: each portrait is pixels that the command `modustool portraits` made from a picture of `resources/hall_of_fame`, shown as one Picture record, with its credit under it. The process decodes no file.
- A display does not wait so that a reader can see it. A display that fails stays.
- Each display has a measured draw time.

## 8. Decoration

Four things carry no fact: the grid of points on the background, the blue of the head of the boot display, which goes darker toward the right, the same blue on the title bar of the window in front (section 9), and the look of the scroll bar (section 10, "The scroll bar"): its gradients across the bar, the inner line and the grip of its thumb, and its blue tones under the pointer. No other decoration exists.

## 9. The desktop

This section applies the rules of sections 1 to 8 to the screen that a principal sees first: its sizes, colors and behaviour, element by element.

The desktop is the screen of the compositor: the background, the bar, the windows, the two menus of the bar and the palette. It follows sections 1 to 8.

### The gradient and the palette

- **The gradient** of a title bar goes from the blue of the title bar, `0x3F7CC4`, at its left to a darker blue at its right. The background of the desktop is not that blue: it is the background of the rules.
- **The palette** is not the start menu. The menu is a list that the pointer opens from the bar. The palette is a panel in the upper third of the screen that a key opens: the input types a part of a name, and the list narrows at each key. It is the way of the keyboard to each operation: it starts a process and reaches a window. The desktop keeps the menus.

### Background and bar

- The background is `colors.background` with the grid of points of section 3. The compositor computes it at its start, and again at each change of the appearance.
- The bar is 32 pixels high, at the top of the screen by default, or at its bottom (the bar edge). It has the surface of a card (`colors.card_top` to `colors.card_bottom`) and a line of 1 pixel in `colors.track` on the side of the windows: at its bottom under a bar at the top; at its top over a bar at the bottom, with a line of light under it (`shade(colors.card_top, 125)`). Every element of the bar keeps its place in the bar at both edges, and each menu and popover of the bar opens away from the edge (`src/md/features/bar_edge.md`).
- The bar holds, from the left: the heron button, 44 by 28 pixels at (4, 2), with the mark of the system in its middle (the heron with cells of 1 pixel, 24 by 24: section 11); the button of the windows, 28 by 28, with the module icon of a list; a groove of a dark line and a line of light; the window plates; at the right, the tray and the clock: the local date and time of day, in the time zone of the setting `time_zone` (`src/library/modus/contract/date`), or the time since the start of the machine while the system has no date. The bar has no label and no hint: each button says what it is by its mark or its icon.
- The heron button is a night-blue plate between `colors.title` and `colors.title_end`, with an outline of `shade(colors.title_end, 55)` and a line of light under its top edge. The body of the heron is the blue of the kernel, so the plate stays darker than it in both appearances. Under the pointer the plate is lighter; while the start menu is open it is pressed in, with an accent of 2 pixels at its foot.
- The button of the windows is flat on the bar at rest, on a quiet plate under the pointer, and on `colors.chosen` with a white icon while its menu is open.
- A window plate is 160 by 28 pixels, with the module icon, the name in the interface font and the count of the windows when there are several. The plates keep the order in which their windows opened: the focus changes the look of a plate, never its place. The plate of the group of the window in front is raised, with a line of light and an accent of 2 pixels in `colors.title` at its foot. A group of minimized windows has no plate, only a line at its foot. A press on the plate of the window in front minimizes it; a press on another plate brings its window to the front, and restores it if it was minimized. The right button on a plate opens the menu of the acts on its window: bring to front or restore, minimize, close. Under the pointer, the plate of a group of several windows shows a preview card with the state of each of them (`src/md/features/desktop_shell_look.md`).
- A pill of the tray is 24 pixels high, with the module icon of its kind, its label, or both. A pill that asks for attention is on the red of `colors.stop_process`. A hairline separates the tray from the clock.
- **The tray widgets.** Left of the hairline, the button of the control center (two switches) and the button of the notifications (a bell), each 28 by 24 pixels, in the look of the button of the windows. The bell has a square of 4 pixels in `colors.failed` while the history holds a notification. The clock is a button too. Each opens a card in the look of a menu, its right edge on the right edge of its button: the control center (a grid of tiles and a row of launch buttons), the notification center, the calendar. A tile that is on is a plate of `colors.chosen` with white text; a tile that is off is sunk in the card, on `colors.recess` with a line of `colors.shadow` under its top edge (`src/md/features/tray_widgets.md`).
- **The mark of a viewer.** While a viewer of `remote_display` sees the screen, the bar shows a mark at the right of the tray, next to the clock: a box of the height of a pill with an edge of 2 pixels in `colors.warning`, and the word `viewer`, the first 8 hexadecimal digits of the key of each viewer, and `input` after a key with the input, in the interface font in `colors.text`. When the text does not fit the room after the first window plate, the mark shows the count of the viewers, then a square of 16 pixels in `colors.warning` alone: no text is cut. The mark is laid out before the plates, and the plates give way to it: the mark is never left out. The compositor draws the mark while the capture face is open, whatever `remote_display` says (`src/md/features/remote_display.md`, "The authority").

### Menus

- A menu of the bar is a card at its button, away from the bar edge: under a bar at the top, over a bar at the bottom. It has a sharp shadow of 3 pixels in `colors.shadow` on its sides away from the bar, a border of 1 pixel in `colors.edge`, the gradient of the cards and a line of light under its top edge. Each line has its module icon, 16 by 16 pixels, then its name.
- The start menu lists its modules in sections by their module category (`bar.names`, which the build of the tool writes from the module descriptions: each module of the boot image with an entry whose category is an application, a tool or a demonstration, unless its description says that it is the partner of another process or gives its result on the log only), each section in the order of the alphabet, each line with the name of its module with a space for each `_`. The left pane has the applications and the tools, each under its heading, in lines of 28 pixels, and under a hairline the quick actions: the demonstrations, the bar to the other edge, and the magnifier. The quick action "demonstrations" opens the right pane, darker, with the heading "demonstrations" and each demonstration in three columns of lines of 24 pixels; the menu opens with it closed. A service, a library and a test module have no line. A module is in one section only.
- The menu of the windows has a heading with the shown workspace and the count of its windows, then one line for each window of that workspace, in the order of the client table: from the top under a bar at the top, from the bar up over a bar at the bottom. The window that has the focus has a bar of 2 pixels in `colors.title` at the left of its line, and its title is in the strong text color (`colors.text_strong`): white in the dark appearance, black in the light one.
- The line of a disk process has its nickname in the interface font, then, 8 pixels after it, the hash prefix of its file in the font of the cells at the caption size, on the baseline of the nickname, in `colors.dim`: a value, faded, beside the name. On the chosen line it is white. The menu is as wide as the longest nickname with its hash prefix in the font of the cells at the body, so a nickname needs no cut in that font.
- A line of the menu of the windows is 24 pixels high. The line under the pointer is a chosen row: `colors.chosen`, with its text in white (section 10).
- **The context menu of the desktop.** A right press on the desktop opens a card at the pointer, inside the desktop: the gradient of the cards, a border of 1 pixel in `colors.title`, a line of light under it, the filter field (the input line of section 10, with its caret and its line of 2 pixels in `colors.title`), a line in `colors.track` under the field, then one line of 24 pixels for each item. The chosen line is a plate from `colors.chosen` to `shade(colors.chosen, 86)`, with a line of light: white keeps its contrast on each row of it. The keys of an act are dim at the right of its line. While the input types, the list narrows, and a line of 2 pixels is under each matched character, in the color of the kernel, white on the chosen line. The pointer chooses a line, a press on it acts, and a press outside closes the card.
- **The preview of a window plate.** The pointer over the plate of a group of several windows in the bar shows a card next to the bar, away from its edge: the name of the group, a line in `colors.track`, then one line for each window with its state; the window in front has the square of the focus.
- **The window switcher.** Alt+Tab shows a card in the middle of the screen: the gradient of the cards, a border of 1 pixel in `colors.title`, then one line of 28 pixels for each window from the one in front, the one used last first, with its module icon and its title. The chosen line is on `colors.title` with its icon and its title in white; a minimized window has its title in `colors.dim`. Each Tab while Alt is down chooses the next line, Shift+Tab the one before; the release of Alt brings the chosen window to the front, and Escape, a press of the pointer, a window that opens or closes, or a dialog or a menu that opens closes the card with no change. The card shows 12 lines at most (`src/md/features/window_switcher.md`).

### Windows

- A window is a title bar of 24 pixels over the surface of its process, with a border of 2 pixels at the left, the right and the bottom. There is no shadow. The title bar shows the module icon of the window, 16 by 16 pixels, 8 pixels from its left edge, then the title: white on the window that has the focus, dim on another.
- The title bar of the window that has the focus goes from `colors.title` (`0x3F7CC4`) at its left column to `colors.title_end` (`0x162C45`, the same blue at 36 %) at its right column. Its top line is 125 % of these colors: the sign of depth of section 3. The bottom border has the colors of the title bar; the left border is the start color, the right border the end color.
- The title bar of another window is quiet: it goes from `colors.title_quiet` (`0x2A3442`; light `0xE4E8ED`) to `colors.title_quiet_end` (`0x161D27`; light `0xD3D9E0`), and its title is in the dim color. So the gradient also says which window has the keyboard. Its title also says it: a title in white has the focus.
- The close button is a square of 24 x 24 pixels at the right end of the title bar, with the character `x` of the font in white. Its color is the concept "stop a process": a deep red `colors.stop_process` (`0xB82232`), not the coral of "failed", because to close a window is not a failure. It has the sign of depth of the rules: a block from 118 % of the red at the top to 82 % at the bottom, and a top line at 150 %. When the pointer is over it, the red is brighter (`0xE0343F`). On a window that is not in front, the red is quiet (`colors.stop_process_quiet`: `0x4E2229`; light `0xF2D5D9`) and the `x` is a dim pink (`colors.stop_process_quiet_mark`: `0xC09098`; light `0x8E3A47`). The button shows the character `x`, not a cross of squares of 2 pixels: the two lines of such a cross do not meet on one square at the centre, and the cross does not match the title.
- A press on the close button stops the process of the window. Before the stop, the process keeps its unkept changes: the compositor asks it with the event `Close_Asked`, and stops it at its answer `Close_Ready`, or after `display.CLOSE_ANSWER_BOUND_MILLISECONDS` (5 seconds) with no answer. A process that keeps no change answers at once (`src/md/features/window_close.md`).
- A window is fixed unless its process declares it resizable with its least and largest size (`display.resizable_set`). The edges of a resizable window are its border and a band of 6 pixels around its frame; the title bar is not an edge, but its left and right columns are, and the band above it is the top edge. The band takes the pointer only where no other window lies, and a window in front hides the edges of the windows behind it. Over an edge the pointer has the shape `resize_left_right` or `resize_up_down`, and over a corner a diagonal shape (`docs/POINTERS.md`). A drag moves the edges with the pointer, to the pixel, inside the limits of the window and inside the screen, and shows the outline of the new frame: 2 pixels in `colors.title`, over the windows. At the release the process gets the event `Resized` and draws its next frame at the new size; until that frame the window keeps its old size and picture. The process answers once, with a surface of the asked size or a refusal; until then the edges of the window take no new drag, and the compositor refuses a surface that the principal did not ask for. A process that ignores the event keeps its size. After the resize, a part of the title stays on the screen, under the bar (`src/md/features/window_resize.md`).
- The compositor places a new window in a free place of the work area, with a gap of `graphics.GAP` to the edges and to the other windows: of the places where it covers no shown window, the one with the most free room to its right and under it; with no free place, the first of the 8 cascade places, from (64, 56) by 40 pixels to the right and 32 pixels lower, that covers no title of a shown window (`bar.new_window_free_place`, `src/md/features/window_placement.md`). The cascade places are sums of spacing tokens, so those windows line up. A window larger than the work area takes the place of `bar.new_window_place`, which keeps its close button on the screen (`docs/INTERFACE.md`, section 2.6).
- A window that the pointer drags goes where the pointer puts it, to the pixel. Wherever it goes, a part of its title of one `gap` stays on the screen, under the bar, so the pointer can always take it again.
- Cost: the compositor computes the colors of one line of a title bar once, for the columns that the frame shows, with a fixed-point step for each channel (no division for each pixel), then copies them to the 24 lines. At its start it measures three forms of a title bar of 1024 pixels, 64 times each, and writes them on the log. On 10 machines of one check: one color takes 1.6 to 2.7 us, a mix for each pixel 65 to 87 us, one row of colors then copies 5.7 to 6.8 us. The gradient costs about 4 us for each window that a frame draws.
- At 8 bits for each channel, the gradient has 41 levels of red, 80 of green and 126 of blue over the width of a window. The picture shows no band, so there is no dithering.

### The clipboard

- **Control+C** copies, **Control+X** cuts, and **Control+V** pastes the last copied text into the element that has the focus in the window in front. The compositor takes the three keys: a process never receives them as keys, and no process can send them.
- A copy takes the selection of the editor `edit`, or the whole text of a text field: a single-line field has no selection yet. A multi-line copy preserves LF line ends and tabs (still refusing CR, NUL and all other control characters); single-line fields and the console refuse pasted text that contains a line end, a tab or any control character, so a paste never runs a line.
- A text on the clipboard is UTF-8 of 1 byte or more, in a memory object of its size that the process that copies pays. The place that pastes bounds it: a field takes a line, the editor what its budget holds. It stays until the next copy, or until the process that copied it ends.
- A process reads the clipboard only at a paste of the principal, through a handle that the compositor lends for that paste. The log of the compositor names each copy and each paste, with the two windows.
- The design: `src/md/features/clipboard.md`.

### The editor

- `start("edit")` opens the editor on the object `text` of its private store; `edit(store, name)` in the console opens any text object (or `/`-separated object path) of a store of the principal. It has no modes and no save action.
- **The look.** The text is in the font of the cells, 80 cells to a row. A line longer than a row goes on the next rows, never cut at the edge. A tab goes to the next column that is a multiple of 4. At the left, a gutter shows the number of each line in the dim color, on the first row of the line only. The caret is a bar of 2 × 16 pixels in the strong text color. The selection is `colors.chosen` under its characters, with the characters in white, as a chosen row (section 10); a selected line end is one cell of it after the text of its row. During search (Ctrl+F), the active match is in white on `colors.chosen` and other visible matches are highlighted on `colors.track` with a `colors.warning` underline; the search field in the top band shows the query and `"i of n"` (or `"no match"`). The state label at the right of the top band says "kept" when the store holds the text as it shows, and "a change waits" while a group of changes waits for its commit; a text that the store does not keep has none. The rows of the line of the caret are on the card surface while nothing is selected, and its number in the gutter is in the strong text color. The status band shows a problem of the store or of a key in the color of a failure, on the lines that it needs, and at its right the line and the column of the caret, then the bytes of the text, or "S of N bytes selected" while a selection exists. The action bar names Ctrl+F, Ctrl+R, Ctrl+G, Ctrl+Z, Ctrl+Y and Ctrl+H; while a field of the top band has the keys, it names the keys of that field.
- **The window.** The principal resizes it, from 736 × 320 to 1280 × 960: the layout tree (`src/md/features/box_layout.md`) places the top band, the text with its scroll bar, the status band and the action bar at each size, with the element tokens of the appearance. A taller window shows more rows; the window is never narrower than a row of 80 cells. Ctrl+H shows the pane of the versions at the right of a divider: the versions of the text, the newest first, each with its generation and its bytes, and the current one on the chosen color. A drag of the divider moves it; the pane of the text keeps a whole row while the window has room for both panes.
- **The keys.** A character goes in at the caret, in place of the selection. The arrows, Home, End, Page Up and Page Down move the caret; Control with Left or Right moves by word; Control with Home or End goes to the start or the end of the text; Shift with each of them selects, and Ctrl+A selects all. Home and End go to the ends of the line, not of the row. A word is a run of letters, digits, underscores and characters past ASCII, or a run of punctuation. Ctrl+C copies, Ctrl+X cuts, and Ctrl+V pastes multi-line UTF-8 text through the clipboard. Backspace and Delete remove the selection, or one character; with Control, one word. Escape ends the selection.
- **Search and replace.** Ctrl+F opens incremental search; Enter or F3 finds the next match, Shift+Enter or Shift+F3 finds the previous match wrapping around the text, and Escape closes search and returns focus to the caret. A search ignores the case of the letters of ASCII; Alt+C keeps it, and the count of the matches ends with "match case". Ctrl+R adds a replacement field beside the search field, and Tab moves between the two fields: Enter replaces the active match and goes to the next one, and Ctrl+Enter replaces each match. Ctrl+G opens a field for a line number: Enter puts the caret at the start of that line, and a number that names no line moves nothing.
- **Lines and indentation.** Enter keeps the indentation of the line; in a source (`.odin`, `.c`, `.h`, `.lex`, `.recipe`), a line end after `{`, `(` or `[` adds one unit. Tab over a selection of more than one line indents each line, and Shift+Tab removes one unit from each line of the selection or from the line of the caret. The unit is two spaces in Lex and a tab elsewhere. In a source, Ctrl+/ adds `// ` to each line of the selection that is not blank, or removes it when each such line has it. Ctrl+D copies the lines of the selection after them; Alt+Up and Alt+Down move them over the line before or after. Alt+Z wraps long lines at words, and again at characters.
- **The pointer.** A press places the caret at the boundary between two characters nearest to the pointer; Shift with a press extends the selection; a double press selects a word and a triple press a line with its line end; a drag selects; the wheel and the scroll bar scroll, 3 rows for each notch.
- **Undo.** Each group of changes is one commit of the object: a word, a line end, a cut, a paste, a replace, a command on lines, the changes before a deletion, the changes before a move of the caret to another line. Ctrl+Z restores the version before the one shown, and Ctrl+Y or Ctrl+Shift+Z goes forward again along the versions that Ctrl+Z left. The versions are in the store, so Ctrl+Z works after a restart too. A stop of the process loses only the group in progress.
- **The limits.** A text holds at most 32768 bytes. A text from the store with an invalid sequence shows the replacement character in its place. A text that the store cannot give whole, or that is too long, is not written over: the editor starts empty, keeps nothing, and the status band says why.
- Not built: texts larger than one call region.
- The design: `src/md/features/editor.md`.

### The notes
