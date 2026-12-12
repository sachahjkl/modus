# std:term: styled output, widgets and a live region

Status: **Decided on 2026-12-09 (the owner approved the design). Steps 1 to 5 are implemented: `std:term/style`, `std:term/widgets`, `std:term/screen`, the capabilities, the live region, raw input, the prompts and the guard of `std:term`, `std:term/app`, and the showcase in `examples/term_demo`, which `tests/stdlib_term_showcase.fm` draws into the screen model.** Left: step 6, when a terminal of the users needs it (section "Steps"). The acceptance spec is the showcase of [recordings.md](recordings.md): `examples/term_demo` is done when its recording shows the showcase. It starts with the terminal reporter of [command_line.md](command_line.md). It follows the libraries of Charm (lipgloss, bubbles, bubbletea) in its parts, in the form of this library.

## Purpose

- **Rich output is a library, not a part of each program.** The compiler, `formulatool` and each tool of the user get the same styles, widgets and terminal handling.
- **A widget is a pure procedure.** It turns its state into text. A test compares the text; it needs no terminal.
- **The output degrades and stays readable.** No color, 16 colors, 256 or 24 bits, a narrow or a wide terminal, a pipe: each gets the same characters and the same lines. Only the escape sequences go, and in a pipe the live region; nothing is lowered to ASCII.

## Decisions

### The layers

| Module | Contents | Needs the system |
|---|---|---|
| `std:term/style` | Colors, bold, dim, italic, underline, borders, padding, alignment, the join of blocks side by side or one under the other, the display width of a string | No |
| `std:term/widgets` | Spinner, progress bar, several bars at once, table, tree, key and value lines, the frame of a diagnostic, a diff, a box with a title, prompts | No |
| `std:term/screen` | A model of a terminal for tests: a grid of cells that applies the sequences that this library writes | No |
| `std:term` | The capabilities of the output, its width, raw input, the live region | Yes, through `std:os` |
| `std:term/app` | The loop of an interactive program: model, update, view | Yes |

- **The freestanding layers** (`style`, `widgets`) take a `Capabilities` record and write to an `io.Writer`. They run in `#run`, on Modus and in tests.
- **`Capabilities` is a record of `std:term/style`**, because the freestanding layers take it; `std:term.Capabilities` names the same type. Its zero value is a pipe: no color, no escape sequence, no width limit.
- **`terminal` in `Capabilities` means a terminal that reads VT sequences.** The attributes (bold, underline) need a terminal or colors that `CLICOLOR_FORCE` forces into a pipe; a pipe gets no escape sequence at all. A dumb terminal and an old console of Windows that refuses the VT mode count as no terminal.

### Capabilities

- **`std:term` detects them once**: a terminal or not; the colors (none, 16, 256, 24 bits) from `COLORTERM` and `TERM`; `NO_COLOR` and `CLICOLOR_FORCE`; the width (`TIOCGWINSZ` on Linux, `GetConsoleScreenBufferInfo` on Windows) and its changes; the VT mode of the Windows console, which it turns on.
- **The order of the rules**: `NO_COLOR` wins; then `CLICOLOR_FORCE` (any text but `0`) turns colors on, even in a pipe; then a pipe or `TERM=dumb` gets none; then `COLORTERM=truecolor` or `24bit` and `TERM=*-direct` give 24 bits, `TERM=*256color*` 256; a console of Windows with no `TERM` gives 24 bits; else 16. `capabilities_from` holds these rules with no system call, so a test gives it the facts.
- **The background** comes from `COLORFGBG` (its last field names the palette index of the background); dark when it says nothing.
- **The width follows its changes without a signal handler.** The live region reads the width at each tick (one `ioctl` on its own thread), so a resize shows at the next frame. A width of 0 means unknown and sets no limit.
- **A style names its colors in 24 bits.** The output lowers each color to the capability of the terminal, to the closest one of the palette. A style can also name a color for a light and for a dark background (`adaptive`).
- **"Closest" reads the color in OKLab.** For 256 colors: the closest point of the 6x6x6 cube on each channel or the closest grey of the ramp, whichever is nearer in OKLab; the first 16 colors follow the theme of the terminal and are no target. For 16 colors: a grey by lightness when the chroma is low, else the primary of the closest OKLCH hue, bright when the color is light.

### Text

- **The width of a string is its width on the screen**, not its count of bytes: a wide East Asian character takes two columns, a combining mark none, an emoji two. The tables come from Unicode, generated at compile time.
- **The data is `library/term/style/unicode_width.txt`**: the lines of `EastAsianWidth.txt` with the property W or F and of `DerivedGeneralCategory.txt` with Mn, Me or Cf, from Unicode 17.0.0. `formulatool unicode-width <folder>` writes it from a folder of the Unicode Character Database. A `#run` reads it with `#load`, sorts and merges the ranges (123 of width 2, 376 of width 0, 4.5 KiB), and a lookup is a binary search.
- **The width counts each code point alone**, as the `wcwidth` of most terminals: a sequence of emoji joined by U+200D counts each emoji. The medial vowels and final consonants of Hangul take no column; a control character none; an escape sequence none; a tab goes to the next multiple of 8 from the start of its line.
- **A style never cuts inside an escape sequence or a character.** A line too long for its width wraps at a space or is cut with `…`, as the widget asks. A renderer reads text by units (a code point or a whole sequence), and a combining mark stays with the character before it.
- **A span that a wrap splits keeps its look.** The block writes the SGR sequences still open at the end of a line again at the start of the next. After a reset inside the text, it writes the sequence of its own style again, so the background of a block goes on after an inner span.

### Styles

- **A style is a record literal**: `Style{foreground = rgb(0x7AA2F7), attributes = {.Bold}, padding = {0, 1, 0, 1}}` names only what it changes; the zero value is plain text.
- **Two forms of output.** `span` writes the colors and attributes only, for one part of a line. `render` writes a block: each line wrapped or cut to the width, aligned and padded to one width, inside the padding, the border and the margins. The builder form, `Builder`, composes a line from spans under one set of capabilities.
- **A block has no newline after its last line**, and each widget writes a block, so blocks join (`join_horizontal`, `join_vertical`) and the caller adds the newline.

### The live region

- **One region at the bottom of the terminal** holds what changes: spinners, bars, the lines of the jobs in progress. Lines that are final (a result, a diagnostic) go above it and stay.
- **It redraws only the lines that changed**, inside a synchronized update (mode 2026 of the terminal), at most 30 times a second, from its own thread.
- **The program chooses the stream of the region** (`stream` in its options), and the region draws only when that stream is a terminal. The standard error is the default: the standard output keeps the results, so `formula ir file.fm > out.txt` holds only the IR. A program whose result is the region, as `examples/term_demo`, chooses the standard output, so a pipe of its output gets the lines that the region keeps. The region detects the capabilities of the stream it draws on and reads its width at each tick. A test gives a writer and its capabilities instead (`writer`, `capabilities`).
- **A program never waits on it.** The workers write counters; the region reads them when it draws.
- **The caller gives a render procedure and its data.** The region calls it on each tick with the time since its start and the capabilities of now; the procedure writes the lines from the counters. The spinners take the time from it.
- **The cursor rests on the last line of the region.** An update moves up to the first line that changed, rewrites each changed line (`\r`, erase the line, the text), moves down over the lines that stay, adds new lines with a newline, and clears the lines that the frame no longer has. The whole update is one write.
- **Each line is cut one column short of the width.** A line that wraps would make the count of lines on the screen wrong, and some consoles wrap at the last column at once.
- **`region_print` writes final lines above**: it clears the region, writes the text, and draws the region again below it. With no terminal, it writes the text as it is.
- **A pipe gets the lines that a terminal keeps.** With no terminal, `region_stop` with `Keep` calls the render procedure once and writes its lines as they are; with `Clear`, it writes nothing. So a program that keeps its jobs in the region writes the same lines to a pipe, with no escape sequence and no live frame.
- **A header stays on top.** A header with a spinner is the first line of the region and stays its first line from start to end. A header with no spinner is a final line, written before the region starts. Either way, no line goes above it: the lines of the jobs that end go under it. So a program whose header has a spinner keeps the lines of its jobs in the region and does not call `region_print`: that line would go above the header.
- **Several jobs at once**: each job has its line in the region, with its own style of spinner and its bar (`widgets.job_line`). A job that ends keeps its line, with `done` and its time, until the region stops; the others go on.
- **`region_stop` ends it**: a last frame, then the lines stay (`Keep`) or go (`Clear`), and the cursor shows again.
- **A test drives it by hand.** `manual` in the options starts no thread; the test calls `region_tick` with a time of its choice and compares the bytes that a fake terminal (a writer) got.

### The screen model

- **`std:term/screen` is a terminal in memory.** It holds a grid of cells (a character, its width, its style) and a cursor, and it applies the bytes that this library writes: text, `\r`, `\n`, a tab, erase a line (`ESC [ 2 K`), erase below (`ESC [ J`), the cursor up, down and right, show and hide (mode 25), SGR, and the marks of a synchronized update (mode 2026).
- **It behaves as a terminal on a TTY.** `\n` goes to the start of the next line, as the `onlcr` of a TTY does. The cursor waits after the last column, so a line of the exact width does not wrap until the next character. A wide character takes two cells; a character over one half of it empties the other half; a combining mark joins the cell before it. With a height, the rows above it scroll away and the cursor cannot go up to them, as on a real screen; with no height, the rows only grow.
- **A test compares screens, not bytes.** It writes the output into the model and compares the text of the grid (and, where it matters, the style of a cell) with the screen that [recordings.md](recordings.md) gives. A change that writes other bytes for the same screen does not break it. The text drops the spaces at the end of a row, as the replay of a recording does.
- **A sequence that the model does not know is a failure of the test.** The model is the list of what this library may write: an unknown sequence, an unknown control byte or an update that does not pair (a start inside an update, an end with no start) makes the write fail, and `screen_fault` names it.
- Reason: the live region is the hard part to test. Its faults (a header that moves, a line that stays) are faults of the screen, which a comparison of bytes reads badly.
### Widgets

- **Spinner**: frames and a period; the region advances it, not the caller. Each code point of the frames is one frame.
- **Job line**: the line of one job of several: its spinner in its own color while it runs, its label padded to the widest label, a bar of blocks and its share (`⣷ wasi-wasm64p32  █████████████████▍············  58%`); once it ends, `✓`, a full bar in the success color, `done` and its time.
- **Progress bar**: done and total, the rate, the time left from a moving average. With an unknown total, it shows the count and the rate. The average (`Rate_Average`) weighs each sample by its time against a window of one second; the caller feeds it at each tick. Two sets of glyphs: a line (`━` and a half cell) and blocks (eighths of a cell, and `·` for the empty part). With no color, the empty part of a line is faint (the attribute `dim`), and in a pipe it keeps its glyph: no character changes.
- **Table**: columns with a width, an alignment, a way to cut and a style for their cells (the role of their values: a number, a success); numbers aligned on their right. A column aligns on the right on its own when each of its cells reads as a number ("1,604", "52.9 ms", "13 %"). When the terminal is narrower than the table, the widest columns with no fixed width narrow, and their cells wrap or are cut.
- **Frame of a diagnostic**: the head of [diagnostics.md](diagnostics.md), the lines of the source around the place, a label under each span, the `help:` and `note:` lines. The head is `path:line:column: error: message`, as the compiler writes it today. The notes keep the form of [diagnostics.md](diagnostics.md), as the compiler writes them: four spaces, `help:`, `note:` or `expected:`, then the text; a terminal adds only the color of the label (`help:` in the help style, `note:` and `expected:` strong). The marker is `^` under the first character and `~` under the rest; a tab of the source stays a tab under it and a wide character takes two marks. Several spans on one line share one marker line; the message of the last one follows its marker, each other one gets a line of its own with `└` under its span and `│` under the spans to its left. A secondary span takes the help style. Lines far from each span give way to one `·`.
- **Diff**: lines removed and added, with the words that changed marked. The lines come from the longest common subsequence, after the common start and end; a removed line and the added line at its place compare their words. With colors a changed word keeps the color of its line on a background of its own: dark red for a removed word (the role `removed_background`), dark green for an added one (`added_background`), as the showcase shows. On a terminal with no color a background shows nothing, so the changed words are bold and underlined. With no escape sequence the line stays as it is, with no line added.
- **Box**: a border with a title in its top line, around a body that wraps to its width (the box of an internal error of [command_line.md](command_line.md)). A box takes the width of its widest line and of its title, up to the width that the caller gives; it wraps only past that width, and a wrap never leaves one character alone on a line when a space or a wider box can avoid it.
- **Spinner styles**: a set of frames for each style (braille of 6 dots, braille of 8 dots, quarter circles, quadrants: `SPINNER_BRAILLE_SIX`, `SPINNER_BRAILLE_EIGHT`, `SPINNER_QUARTER_CIRCLES`, `SPINNER_QUADRANTS`, and the four in `SPINNER_STYLES`), so the jobs of one region can differ. No spinner is ASCII: a pipe shows no spinner at all.
- **Prompts**: confirm, choose one of a list, read a line. Each needs a terminal; with none, the program gets an error, not a blocked read ("Raw input and the prompts").
- **A theme gives the styles by role** (accent, muted, strong, number, path, success, warning, error, help, flag (the flags of a command line, added for scene 3 of [recordings.md](recordings.md)), track, and the backgrounds of the changed words of a diff, removed_background and added_background). `THEME` holds the colors of Tokyo Night on a dark background and of Tokyo Night Day on a light one.

### Raw input and the prompts

Decided on 2026-12-10, in night mode (the owner asked for no question until morning).

- **A prompt is a widget: a state, an update and a view.** `widgets.Confirm`, `widgets.Choice` and `widgets.Line_Input` hold the question and the answer so far. `confirm_update`, `choice_update` and `line_input_update` take one key and return the `Prompt_Status` (`Pending`, `Done`, `Cancelled`). The views write a block: while the prompt is pending, the question and the input; once it ends, one line with the answer. A test drives each with keys and compares the screen; it needs no terminal.
- **A key is a record** (`widgets.Key`: a kind and a code point). `widgets.key_decode` reads one key from the bytes of a terminal: a UTF-8 character, Enter (`\r` or `\n`), Tab, Backspace (0x7F or 0x08), Escape, the arrows, Home, End and Delete in their CSI and SS3 forms, Ctrl-C (`Interrupt`) and Ctrl-D (`End_Of_Input`). An unknown sequence is one key `Other`, read whole, so a key that a prompt does not know never types its bytes. Escape followed by a byte that starts no sequence is Escape alone; the byte is the next key.
- **The keys of each prompt:**
  - Confirm: `y` and `n`, in either case, answer; Enter takes the default, which the question shows as `(Y/n)` or `(y/N)`.
  - Choice: Up and Down, and `k` and `j`, move; Enter takes the option under `❯`.
  - Line input: a character goes at the cursor; Left, Right, Home and End move; Backspace and Delete erase; Enter ends. The text lives in a buffer of the caller; a character that does not fit is not taken.
  - Escape and Ctrl-C cancel each prompt; Ctrl-D cancels a line input that is empty.
- **The look**, by the roles of the theme: `?` in the accent, the question strong, the hint of the default muted, the option under `❯` in the accent, the answer of a prompt that ended in the accent, `cancelled` muted. A pipe gets the same characters.
- **`std:term` runs a prompt on the terminal**: `confirm(question, default_yes)`, `choose(question, options)` and `read_line(question, buffer)`. Each needs the standard input and the standard error to be terminals. With none, it returns `.No_Terminal` at once and reads nothing, so a program in a pipe or in CI never blocks. It draws on the standard error, as the region does, so the standard output keeps the results.
- **The loop** (`prompt_drive`, which a test gives a reader and a writer): it puts the input in raw mode and draws the view. After each key it draws the view again from its first line (`\r`, the cursor up, erase below), inside a synchronized update. Each line is cut one column short of the width, as in the region, so the count of lines stays right. The cursor is hidden for a confirm and a choice, and stands at the insertion point of a line input. At the end, the line of the answer stays, then a newline; the cursor shows and the mode of the input comes back.
- **Errors** (`Prompt_Error`): `None`, `No_Terminal`, `Cancelled` (Escape, Ctrl-C, Ctrl-D on an empty line), `Input_Failed` (a read fails or the input ends).
- **Raw mode** (`raw_begin`, `raw_end`): on Linux, `TCGETS` keeps the mode, and `TCSETS` turns off canonical input, echo, the signals of the keys (`ISIG`), `IEXTEN`, the flow control (`IXON`) and the change of `\r` to `\n` (`ICRNL`). The output keeps `OPOST`, so `\n` still goes to the start of the next line. A read returns at the first byte (`VMIN` 1, `VTIME` 0). On Windows, the input console takes `ENABLE_VIRTUAL_TERMINAL_INPUT` with no line, echo or processed input, so the keys come as the same VT bytes and one decoder serves both.
- **Ctrl-C in raw mode is a key, not a signal.** The prompt returns `.Cancelled`, and the program decides what follows.
- **The test of the whole loop runs on a pseudo-terminal** (`tests/term_prompts_pty.fm`, Linux): it opens `/dev/ptmx`, runs a program whose standard streams are the other side, types keys and reads the screen into `std:term/screen`.
- Refused: **`read_line` in the canonical mode of the terminal.** The terminal then edits the line, the program cannot draw its own view, and Escape types `^[`.
- Refused: **a prompt in the live region.** The region redraws on its own thread at its own rate; a prompt redraws at each key and owns the cursor.

### The cursor after a signal

- **A guard shows the cursor and restores the input when a signal ends the program** while the region hides the cursor or a prompt holds raw mode. Before, only `region_stop` showed it, so Ctrl-C during a build left the shell with no cursor.
- **One guard for the process, as signals are for the process.** The region and raw mode take it and give it back (`guard_take`, `guard_give`); the first take installs it, the last give removes it and puts back what was there. It keeps the descriptor of the stream, whether the cursor is hidden and the mode of the input to restore.
- **On Linux, handlers of `SIGINT`, `SIGTERM`, `SIGHUP` and `SIGQUIT`.** The handler writes `ESC [ ? 25 h` to the stream, restores the mode of the input with `TCSETS`, puts back the action that was there before, and sends the signal again to its thread (`tgkill`). The program then ends by its signal as with no guard, and a handler of the program still runs. Only system calls run in the handler: no memory, no lock, no context.
- **On Windows, a handler of the console** (`SetConsoleCtrlHandler`) writes the same sequence, restores the mode of the input and returns false, so the next handler runs (the default one ends the process).
- **A region that draws on a writer of the caller takes no guard**: it has no stream to write to, as in a test.
- Refused: **a hook at the exit of the process.** A signal ends the process with no exit path.
- Refused: **a guard that each program installs.** Each program forgets one signal or the mode of the input.

### The loop of an interactive program

Decided on 2026-12-10, in night mode.

- **`std:term/app` runs a model, an update and a view**, in the form of Bubble Tea: `app.run(&model, update, view, options)`. The model is a record of the program. `update` takes a message and returns `.Continue` or `.Quit`. `view` writes the model as a block of lines. The library reads the keys, the ticks and the width, and draws the view in place at the bottom of the terminal, as a prompt does.
- **A message** (`app.Message`) is a key, a tick or a new width. A tick comes each `tick_period` (none when it is 0) when no key came in that time, so a spinner in a view turns with no thread. The width is read at each message; a change sends `.Resize` first.
- **It needs a terminal**, the standard input and the standard error. With none, `run` returns `.No_Terminal` and calls nothing. It takes raw mode and hides the cursor, under the guard. At `.Quit`, the last view stays, then a newline.
- **A test drives it with no terminal** (`app.drive`): the keys come from a reader, the view goes to a writer, and no tick comes.
- **The prompts and the app draw with one procedure** (`term.inline_view_draw`): back to the first line of the last view, erase below, then the new view, each line cut one column short of the width, in one synchronized write.
- **A program that hides the cursor itself** calls `term.cursor_hide` and `term.cursor_show`, which take and give back the guard.
- **A wait for a key has a bound** (`term.raw_wait`): `poll` of the standard input on Linux, `WaitForSingleObject` of the input console on Windows. On Windows, an event of the console that is no key (the focus, the mouse) ends the wait, and the read that follows waits for a key, so a tick can come late there.
- **The view stays inline, under the output of before.** The full screen of the terminal (its alternate screen) is not built: no program asks for it yet.
- Refused: **a thread for the ticks.** The model would need a lock, and an update would run beside a view.
- Refused for now: **messages from the workers of a program.** No program needs them yet; they would come through a queue that the loop reads with the keys.

## Steps

1. **Done**: `std:term/style`, `std:term/widgets` without the prompts, the capabilities and the live region of `std:term`, `examples/term_demo`.
2. **Done: the showcase** of [recordings.md](recordings.md): the screen model; one style lowered side by side; the four borders with padding; a table with wide characters; a tree beside key and value lines; several jobs in the region; the header that stays on top; the width of a box; the same characters in a pipe. `examples/term_demo` prints the whole showcase from `examples/term_demo/showcase`, and `tests/stdlib_term_showcase.fm` draws each part into the screen model.
3. **Done**: raw input and the prompts; the cursor shown again when the program stops on a signal ("Raw input and the prompts", "The cursor after a signal").
4. The terminal reporter of the compiler ([command_line.md](command_line.md), step 4).
5. **Done**: `std:term/app`, the loop of an interactive program ("The loop of an interactive program").
6. Later, if a terminal of the users needs it: the width of a grapheme cluster (mode 2027) and the background from the terminal (OSC 11) instead of `COLORFGBG`.

## Refused

- **Escape sequences written by hand in each program.** Each one handles the capabilities, the width and Windows again, and each gets one of them wrong.
- **A widget that writes to the terminal itself.** It could not be tested, and two widgets would fight over the cursor.
- **The `terminfo` database.** The terminals of today all speak the VT sequences that this library uses; `terminfo` adds a parser and files for no gain.
- **The 16 colors by the plain distance of RGB.** It sends each pastel color of a theme to a grey: an error and a success look the same.
- **A handler of `SIGWINCH` for the width.** A handler is global state of the process; the region reads the width at each tick for the cost of one `ioctl`.
- **A form for pipes.** ASCII borders, another glyph for the empty part of a bar, a line of `^` under a diff: a pipe gets the characters and the lines of the terminal, so a log reads as the screen did.
- **A table of widths written by hand.** It drifts from Unicode; the data file comes from the database by one command.
