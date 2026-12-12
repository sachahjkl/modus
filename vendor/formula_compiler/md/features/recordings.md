# The recordings: the acceptance spec of the command line and of std:term

Status: **Decided on 2026-12-09 by the owner.** Two recordings are the acceptance spec of [command_line.md](command_line.md) and [terminal.md](terminal.md). They are not illustrations: what they show must be implemented.

## Purpose

- **A screen is a requirement that prose loses.** The groups of the help, the place of a default, the order of a summary and the frame of a live phase are easy to show and hard to state. The recordings show them, and this file writes each scene as text.
- **Done means recorded.** A work of the command line or of `std:term` is done when the real program, recorded, shows each of its scenes. A scene that differs is not done.

## The recordings

| File | Size | What it shows |
|---|---|---|
| [../../../docs/recordings/formula-cli.cast](../../../docs/recordings/formula-cli.cast) | 96 x 32 | The command line: scenes 1 to 10 below. Its scenes 11 and 12 (the demo of `std:term`) are replaced by the showcase. |
| [../../../docs/recordings/std-term-showcase.cast](../../../docs/recordings/std-term-showcase.cast) | 96 x 34 | What `examples/term_demo` prints on a terminal. |

Both are asciicast v2 files: `asciinema play <file>` shows them. They were scripted from the designs on 2026-12-09, before the code; the colors are the roles of the theme of [terminal.md](terminal.md) (Tokyo Night on a dark background).

## How a scene is checked

- **The same content, design and shape**: the same parts in the same order, the same widgets and glyphs, the same layout (groups, columns, borders, the region and its header), the same color roles. A recording is a demo, so the real program cannot match it byte for byte: a label, a sample value, a spacing or a timing can differ. The numbers that measure the machine (times, sizes, rates, counts) differ; their place, their unit and their format do not.
- **The live frames count as much as the final screens.** Each scene with a live phase lists the frame that it must show while it runs.
- **A test for each scene.** When the command of a scene lands, a test of the repository draws the events of the scene, with fixed numbers, through the terminal reporter into the screen model of `std:term` ([terminal.md](terminal.md), "The screen model"), and compares the screen with its expected screen: the real output, reviewed against the scene of this file for its content, design and shape. The test fixes the capabilities (96 columns, 24-bit colors) and drives the live region by hand.
- **The recording is the last check.** The coordinator records the real program with `asciinema` in a pseudo-terminal of the size of the cast, replays both files in a terminal emulator, and compares them scene by scene: the final screen and each live frame.
- **A pipe and `--format json` are scenes too.** Scene 4 gives the plain form of a build, and scene 9 the events of JSON.

## Corrections to the recordings

The owner decided these corrections. Each wins over the cast.

1. **The `none` row of the colors prints the same blocks** as the other rows, with no escape sequence. The `####` of the long cast is wrong; the showcase has the right form.
2. **A pipe keeps every character and every line**, box drawing included. Only the escape sequences and the live region go; nothing is lowered to ASCII. The ending `formula run examples/term_demo | head -8` of the long cast is wrong and is not a scene.

## Open points for the owner

The casts disagree with a decided design or with their own layout in these places. Until the owner decides, the work follows the column "Proposed"; a row marked **Decided** is closed.

| Place | The cast | The conflict | Proposed |
|---|---|---|---|
| Scene 1 | No line for `report` | `formula report` must exist (scene 10 names it), and the help lists each command | **Decided**: a line `report      Write a reduced case of an internal error` under Tools |
| Scene 2 | The default `baseline` of `--cpu` touches its values | The defaults of the other flags are in their own column | **Decided**: the values wrap, as the values of `--target` do, and `baseline` stands in the column of the defaults |
| Showcase | The header `speedup` has no space on its right | Each other cell has one space of padding on each side | **Decided**: the column takes one more cell: `│ speedup │` (done in `examples/term_demo`) |
| Showcase | The changed words of the diff on a dark red or green background | [terminal.md](terminal.md) said: on a terminal the changed words are bold and underlined | **Decided**: the cast. With colors a removed word takes a dark red background and an added word a dark green one, from the roles `removed_background` and `added_background` of the theme; with no color, bold and underlined; in a pipe, nothing |
| Showcase | The headings in pink (`#FF7EDB`), the tree root and the first border and job in cyan (`#7DCFFF`) | No role of the theme has these colors | **Decided**: `examples/term_demo` names the two colors itself; the command line adds a `flag` role to the theme when scene 3 needs it |
| Scene 8 | `formula-0.16.0-linux-amd64.zip` | [upgrade.md](upgrade.md): a `.tar.gz` on Linux, the platform `linux-x64` | **Decided**: the name of the platform follows `--target` (`formula-<version>-linux-amd64.tar.gz`, `formula-<version>-windows-amd64.zip`); the archive of Linux stays a `.tar.gz`, which keeps the modes of the files. The names change with step 6 of [../infrastructure/backends.md](../infrastructure/backends.md) |
| Scene 8 | `https://formula.dev/changelog#0.16.0` | The project has no such address | **Decided**: `https://formula.modus.systems/changelog#0.16.0`, the changelog page of the site ([../infrastructure/documentation.md](../infrastructure/documentation.md), "The changelog page") |
| Scene 5 | A warning: "the value written to flags is never read" | The compiler had no warnings | **Built** on 2026-12-10: step 4 of the warnings ([diagnostics.md](diagnostics.md), "Warnings") gives it, with its note |
| Scenes 1 to 3 | `report`, `--target <os-arch>` and its values | The values of `--target` change with step 6 of [../infrastructure/backends.md](../infrastructure/backends.md) | **Decided** (the coordinator, 2026-12-10): until then the help shows `--target <os>` with `linux · windows · modus · wasm64p32`; scene 3 records a typo of a value of today (`windwos`). The help lists `report` since step 5 of [command_line.md](command_line.md). Step 6 landed its values on 2026-12-11: the next row |
| Scenes 1 to 3 | `--target <os-arch>` with `linux-amd64 · windows-amd64 · modus-amd64 · wasi-wasm64p32` | Step 6 of [../infrastructure/backends.md](../infrastructure/backends.md) keeps a system alone (`--target windows`, which the scripts and the CI use) and adds `linux-arm64`, the stub; the output of WebAssembly is freestanding: it imports from `env`, not from WASI | Proposed (2026-12-11, in the night mode of the owner): `--target <target>` lists `linux · windows · modus · linux-amd64 · linux-arm64 · windows-amd64 · modus-amd64 · freestanding-wasm64p32`, as `std:command_line` lists each value of an enumeration; a WASI target, when one exists, takes `wasi-wasm64p32` |
| Scene 2 | Only the flags of the scene | `build` also has `--cache`, `--pins` and `--impure` | Proposed: the help lists them (in Output and Modules: three more lines, which fit in 32 rows); `--test`, `--schedule-seed` and `--worker-code-bytes` serve the tests of the compiler and are hidden |
| Scene 3 | `linux-amd46 is no target`, `the targets are …` | The noun of a flag reads badly for most flags (`exe2 is no emit`) | Proposed: `linux-amd46 is no value of --target` and `note: the values of --target are …`, the same parts in the same order |
| Scenes 1 and 2 | Titles in pink, values in yellow | No role of the theme has pink; the scene asks values in the number style | Proposed: titles strong, values in the role `number`, flags in the new role `flag`, as the text of the scenes says |
| Scene 5 | `help: did you mean addresses?  (declared at line 41)`, the label `not declared in this scope`, and the warning | The checker gives no suggestion, no label text and no warning | Proposed: the frame shows them when the checker gives them; until then it has no `help:` line and its marker no text (the warnings are step 6) |
| Scene 10 | A box of 67 columns | The box of `std:term` takes the width of its widest line | **Decided**: re-recorded on 2026-12-10 with the text in the words of the user; the box is as wide as its widest line, at most 72 columns, and its long sentences wrap |

## The scenes of the command line

### Scene 1: `formula --help`

```text
❯ formula --help
formula 0.16.0  ·  a data-oriented language and its compiler

Usage   formula <command> [flags] [arguments]

Build
  build       Compile a program, an object file or a Modus module
  run         Build a program and run one of its procedures
  check       Type-check without generating code
Test
  test        Run the tests of a file or of a folder
Inspect
  ir          Print the SSA IR of a procedure
  measure     Time each phase of a build
  docs        Write the API documentation as JSON
Tools
  fmt         Format source files
  upgrade     Install a signed release
  completion  Print the completion script of a shell

Global flags
  --color <auto|always|never>   Colors of the output        auto
  --format <text|json>          For people or for tools     text
  --threads <N>                 Worker threads              all cores
  -q, --quiet   -v, --verbose

Run formula <command> --help for the flags of a command.
```

- The commands come in four groups: Build, Test, Inspect, Tools. `completion` is listed.
- Only the global flags appear, each with its default in the last column.
- The last line sends to the help of a command.
- Colors: the group titles and `Usage` strong, the names of the commands in the accent, the defaults muted.

### Scene 2: `formula build --help`

```text
❯ formula build --help
formula build  ·  compile a program, an object file or a Modus module

Usage   formula build <root> [flags]

Arguments
  <root>   A .fm file, a module folder, or a build.fm program

Output
  -o, --out <path>           Output file                       from <root>
      --emit <kind>          exe · obj · module · ir           exe
  -g, --debug-info           DWARF, CodeView or Modus lines
Target
      --target <os-arch>     linux-amd64 · windows-amd64
                             modus-amd64 · wasi-wasm64p32      host
      --cpu <level>          baseline · x86-64-v3 · v4 · native baseline
Optimization
  -O, --release              Inlining, SROA, vectorization
      --no-simd              No vector instructions
Modules
  -D, --define <NAME=value>    Set a #config value
      --collection <name=dir>  Map an import collection

Examples
  $ formula build examples/hello/src/hello.fm
  $ formula build src/driver -O -o build/formula
```

- The flags of the command only, in the groups Output, Target, Optimization and Modules, each with its default.
- `--emit` takes `exe`, `obj`, `module` or `ir`. `--target` takes `<os>-<arch>` ([../infrastructure/backends.md](../infrastructure/backends.md)). `-O` is the short form of `--release`.
- An Examples section ends the help.

### Scene 3: the closest name

```text
❯ formula biuld src/driver
error: no command is named biuld
    help: did you mean build?

❯ formula build src/driver --emit-object
error: --emit-object is no flag of formula build
    help: did you mean --emit obj?
    note: formula build --help lists each flag

❯ formula build src/driver --target linux-amd46
error: linux-amd46 is no target
    help: did you mean linux-amd64?
    note: the targets are linux-amd64, windows-amd64, modus-amd64, wasi-wasm64p32
```

- An unknown command, an unknown flag of a command and an unknown value each propose the closest name, with the distance of [diagnostics.md](diagnostics.md).
- An unknown flag adds a note that names the help of its command; an unknown value adds a note that lists the values.
- On a terminal a name, a flag or a value in a message takes its style and no backticks (the command and the wrong word in the accent, a flag in the flag style, a value in the number style).

### Scene 4: `formula build -O`

While it runs:

```text
❯ formula build src/driver -O
 ⠋ Building src/driver  ·  release  ·  linux-amd64  ·  16 threads
   load       ██████████████████████████   412 files       58 ms
   check      ██████████████████████████   2,671 procedures  86 ms
   generate   ··························   0/2,671
```

At the end, and in a pipe:

```text
❯ formula build src/driver -O
 ✓ Built build/formula  5.7 MiB  in 0.32 s
   160,501 lines · 2,671 procedures · 498 k lines/s
❯ formula build src/driver -O | cat
Building src/driver (release, linux-amd64, 16 threads)
load: 412 files in 58 ms
check: 2,671 procedures in 86 ms
generate: 2,671 procedures in 176 ms
Built build/formula (5.7 MiB) in 0.32 s
```

- **The live frame**: a header with the root, the mode, the target and the threads, with a spinner; one bar for each phase (load, check, generate) with its count and, when the phase ends, its time.
- **The end**: the region is replaced by `✓ Built <path>  <size>  in <time>` and a line with the lines, the procedures and the lines per second.
- **In a pipe**: the same words as plain lines, one for each phase, then the result.

### Scene 5: diagnostics

```text
❯ formula build src/net
src/net/resolve.fm:42:17: error: adresses is not declared
   │
40 │ resolve :: proc(host: string) -> (Address, Error) {
41 │     addresses := lookup_hosts(host)
42 │     return first(adresses), .None
   │                  ^~~~~~~~ not declared in this scope
   │
    help: did you mean addresses?  (declared at line 41)

src/net/socket.fm:118:9: warning: the value written to flags is never read
118 │     flags = flags | O_NONBLOCK
    │     ^~~~~
    note: the next write is at line 121

 ✗ 1 error, 1 warning in src/net  ·  check stopped after 63 ms
```

- The head of each diagnostic stays on one line: `path:line:column: error: message` ([diagnostics.md](diagnostics.md)), and it names its subject in bold: `adresses is not declared`. The scripted recording says `this name is not declared` and `this result is never read`, the words of before 2026-12-10.
- The lines of the source around the place, with their numbers and a gutter `│`; the label under the span; `help:` with "did you mean … (declared at line N)".
- A warning has the same form, with `note:` lines.
- The command ends with one count line: `✗ 1 error, 1 warning in <root>  ·  check stopped after <time>`.

### Scene 6: `formula test`

While it runs:

```text
❯ formula test tests/
 Testing tests/  ·  debug + release  ·  16 threads
 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━  7/406  ·  0:00  ·  about 0:27 left
   ⠋ arithmetic.fm
```

At the end:

```text
❯ formula test tests/
 Testing tests/  ·  debug + release  ·  16 threads
   ✓ arithmetic.fm               55 checks  0.71 s
   ✓ arrays.fm                   63 checks  0.52 s
   ✓ calls.fm                    59 checks  0.23 s
   ✓ context.fm                  13 checks  0.25 s
   ✓ control.fm                  60 checks  0.77 s
   ✓ equality.fm                 22 checks  0.34 s
   ✓ iteration.fm                57 checks  0.75 s
   ✗ map_key_padding.fm         1 of 9 failed
   ✓ match.fm                    17 checks  0.80 s
   ✓ polymorphism.fm             55 checks  0.74 s
   ✓ records.fm                  19 checks  0.19 s
   ✓ slice_literals.fm           11 checks  0.27 s
   ✓ stdlib_crypto.fm            26 checks  0.48 s
   ✓ stdlib_ssh_wire.fm          35 checks  0.11 s
   ✓ switch_forms.fm             25 checks  0.61 s
   ✓ trap_reports.fm             60 checks  0.22 s
   ✓ unions.fm                    8 checks  0.28 s
   ✓ vectors.fm                  52 checks  0.50 s
   ✓ wide.fm                     44 checks  0.56 s

 ✗ 1 failed  ·  403 passed  ·  2 known faults  ·  406 files in 0:27

  FAIL  tests/map_key_padding.fm release
   unions()   expected 80, got 40
   at tests/map_key_padding.fm:114

 known fault  tests/error_help.fm  the compiler gives no help: lines → ROADMAP.md
 slowest   stdlib_crypto.fm 3.1 s · selfhost_realworld.fm 2.4 s · stdlib_ssh_fuzz.fm 1.9 s
```

- **The live frame**: the header (the root, the modes, the threads); one bar at the bottom with the count, the time spent and the time left; a spinner for each file that runs.
- **Each file** appears as it ends, above the region: `✓` with its count of checks and its time, or `✗` with the count that failed.
- **The summary line**: failed, passed, known faults, the count of files and the total time.
- **Each failure in full**: the badge `FAIL`, the file and the mode, the procedure, the value expected against the value got, the place.
- **Each known fault** with its reason; then the slowest files.

### Scene 7: `formula measure`

```text
❯ formula measure src/driver --threads 1
 src/driver  ·  debug  ·  1 thread  ·  160,501 lines  ·  415 ms  (387 k lines/s)

 phase             time   share
 load           52.9 ms   ██▌·················  13 %
 check          80.1 ms   ███▊················  19 %
 generate      281.6 ms   █████████████▌······  68 %
   lower       113.4 ms   █████▍··············  27 %
   allocate     95.7 ms   ████▌···············  23 %
   select       49.8 ms   ██▍·················  12 %

 slowest procedures  check_expr 9.1 ms · lower_expr_scalar 6.4 ms · ssa_emit_value 5.8 ms
```

- A table: the time, the share and a bar for each phase; the sub-phases indented and muted.
- Then the slowest procedures.

### Scene 8: `formula upgrade`

While it downloads:

```text
❯ formula upgrade
 Upgrading formula 0.15.0 → 0.16.0
 ✓ Release found      formula-0.16.0-linux-amd64.zip
 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━  0.0/19.8 MiB  ·  7.6 MiB/s  ·  3 s left
```

At the end:

```text
❯ formula upgrade
 Upgrading formula 0.15.0 → 0.16.0
 ✓ Release found      formula-0.16.0-linux-amd64.zip
 ✓ Downloaded         19.8 MiB in 2.6 s
 ✓ Signature valid    minisign 2 · SLH-DSA-SHA2-128s · Froment Software
 ✓ Installed 0.16.0   library/ and formula replaced; 0.15.0 kept until the next start

 What changed: https://formula.dev/changelog#0.16.0
```

- The two versions; a spinner while it finds the release; a download bar with the MiB done and in total, the rate and the time left.
- The check of the signature ([upgrade.md](upgrade.md)), the install, and a link to the changelog of the new version.

### Scene 9: `--format json`

```text
❯ formula check src/net --format json
{"event":"phase","name":"load","files":38,"ms":4.1}
{"event":"phase","name":"check","procedures":611,"ms":41.7}
{"event":"diagnostic","severity":"error","message":"`adresses` is not declared",
 "place":{"file":"src/net/resolve.fm","line":42,"column":17,"length":8},
 "help":[{"message":"did you mean `addresses`?","replace":"addresses","declared":{"line":41}}]}
{"event":"result","errors":1,"warnings":1,"ms":63}
```

- One event for each line: `phase`, `diagnostic` (with its place, its length and its suggestions with their replacement and the line of the declaration that they name), `result`. The scripted recording has no `declared`, which notes as data added on 2026-12-10 ([diagnostics.md](diagnostics.md), "The form").
- The message of an event writes a name between backticks, as Markdown; it is the only form that does.

### Scene 10: an internal compiler error

```text
❯ formula build long_fill.fm
╭─ Bug in formula ─────────────────────────────────────────────────────╮
│ formula can't compile the call of intrinsics.refuse_lowering. Your   │
│ code is not the cause.                                               │
│                                                                      │
│ code   return total + intrinsics.refuse_lowering()                   │
│ where  long_fill.fm:7:43, in the procedure fill                      │
│                                                                      │
│ To report the bug, run: formula report long_fill.fm                  │
│ It saves a small program that shows the bug. Attach that program to  │
│ a new issue at https://github.com/sachahjkl/formula/issues.          │
│                                                                      │
│ For formula developers: src/ir/lower_expr.fm:3522                    │
╰──────────────────────────────────────────────────────────────────────╯
```

- A box titled "Bug in formula": the problem in the words of the user and that the code of the user is not its cause, then the line of code and where it is, how to report the bug and the address of the issues, and, last, the line of the compiler for the developers of formula ([diagnostics.md](diagnostics.md), "Internal errors"). The problem names its subject: the call of `intrinsics.refuse_lowering`, not "this call" ([diagnostics.md](diagnostics.md), "The form"). A legalization names its operation and the processors that the user chose: `formula can't compile the division of #simd[4]i32 values for x86-64 processors (--cpu baseline).`
- The box is at most 72 columns wide (`INTERNAL_ERROR_BOX_WIDTH`), and its long sentences wrap at a space.
- Re-recorded on 2026-12-10 from the real compiler, at the request of the owner: the scripted box said "The IR has no form for this construct: a fault of formula". No construct of a program is refused today, so the recorded program reaches the lowering hook `intrinsics.refuse_lowering()` ([command_line.md](command_line.md)). Recorded again later that day, when the head named the callee.
- `formula report <file>` exists and writes that case ([command_line.md](command_line.md), step 5).

## The showcase of std:term

`examples/term_demo` prints this on a terminal of 96 columns:

```text
❯ formula run examples/term_demo
 std:term · styles, widgets and a live region · every widget is a pure procedure

 Colors one style, lowered to what the terminal shows
   24-bit  ████████████████████████████████████████████████████████████
   256     ████████████████████████████████████████████████████████████
   16      ████████████████████████████████████████████████████████████
   none    ████████████████████████████████████████████████████████████
           NO_COLOR or a pipe: the same characters, with no sequence

 Borders blocks joined side by side
   ╭────────────────╮ ┌────────────────┐ ┏━━━━━━━━━━━━━━━━┓ ╔════════════════╗
   │ rounded        │ │ normal         │ ┃ thick          ┃ ║ double         ║
   │  padding 1     │ │  padding 1     │ ┃  padding 1     ┃ ║  padding 1     ║
   ╰────────────────╯ └────────────────┘ ┗━━━━━━━━━━━━━━━━┛ ╚════════════════╝

 Table columns by display width: 名前 and 🦀 take two columns each
   ╭──────────────┬──────────┬───────────┬────────╮
   │ benchmark    │    debug │   release │ speedup│
   ├──────────────┼──────────┼───────────┼────────┤
   │ sha256       │   412 ms │     97 ms │   4.2× │
   │ aosoa        │    88 ms │     17 ms │   5.2× │
   │ 名前の表     │    31 ms │      9 ms │   3.4× │
   │ crab 🦀      │     7 ms │      2 ms │   3.5× │
   ╰──────────────┴──────────┴───────────┴────────╯

 Tree                                    Key and value
 std:term                                terminal   xterm-256color
 ├── style     colors, borders           colors     24-bit
 ├── widgets   pure procedures           width      96 columns
 │   ├── spinner                         stdout     a terminal
 │   ├── progress                        stderr     a terminal
 │   ├── table                           NO_COLOR   unset
 │   └── diagnostic
 └── app       later

 Diff lines removed and added, the changed words marked
   - return first(adresses), .None
   + return first(addresses), .None

 Live region several bars at once, redrawn from its own thread; the workers never wait
   ✓ linux-amd64     ██████████████████████████████ done  3.3 s
   ✓ windows-amd64   ██████████████████████████████ done  4.5 s
   ✓ modus-amd64     ██████████████████████████████ done  2.5 s
   ✓ wasi-wasm64p32  ██████████████████████████████ done  5.7 s

 ✓ That was std:term.
```

While the jobs run, the region shows each job with its own spinner, and the jobs end at different times:

```text

 Live region several bars at once, redrawn from its own thread; the workers never wait
   ✓ linux-amd64     ██████████████████████████████ done  3.3 s
   ◒ windows-amd64   ██████████████████████▏·······  74%
   ✓ modus-amd64     ██████████████████████████████ done  2.5 s
   ⣷ wasi-wasm64p32  █████████████████▍············  58%
```

- **Colors**: one style lowered side by side to 24 bits, 256, 16 and none. The row `none` prints the same blocks with no escape sequence.
- **Borders**: the four kinds (rounded, normal, thick, double), each with a padding of 1, joined side by side.
- **Table**: the columns aligned by display width, with `名前` and `🦀` in a column; the numbers on the right.
- **Tree and key-value lines** joined side by side.
- **Diff**: the lines removed and added, the changed words marked.
- **Live region**: several jobs at once, each with its own style of spinner and its bar. A job that ends shows `done` and its time; the others go on. The lines above the region stay where they are.
- **In a pipe**: the same characters and the same lines, with no escape sequence and no live region.
