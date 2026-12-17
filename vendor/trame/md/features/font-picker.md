# The font picker: intent

What the person sees and the API are in [docs/font-picker.md](../../../docs/font-picker.md). This file keeps the
reasons.

## Purpose

The standard settings name three families (`appearance.text.ui_font`, `mono_font`, `prose_font`). They were free
fields, empty at their default: a person saw nothing where a font is obviously in use, and had to know the exact name
the system gives a family. The picker shows the family in use, lists the system's families, each drawn in itself, and
finds one as it is typed. Every program has it, through the settings page; a program's own screen can use it too.

## Decisions

- **Paper Mono is the default embedded monospace face.** `font.FALLBACK_MONO_DATA` embeds Paper Mono (variable weight
  100–800, SIL OFL 1.1) in place of Inconsolata. When a program gives no monospace face of its own, `text_own_face`
  loads Paper Mono lazily into `State.paper_mono`. `font.default_features` enables `PAPER_MONO_DEFAULT_FEATURES`
  (single-story a, slashed zero, duospace glyphs, narrow space, small arrows) with coding ligatures (`ss01`) off by
  default; `PAPER_MONO_GRID_FEATURES` leaves duospace and narrow space off for fixed-cell terminals.
- **A default is a family, named.** "" in the settings file means "the program's", but the field shows the family the
  program draws in, marked: "Paper Mono (default)". The name comes from trame:font (`font.family_of`), from the program's
  own face (`ui.program_text_face`), which the State keeps beside the chosen one: a family chosen does not rename the
  default.
- **The family of a face is read from its `name` table when nothing else says it.** A face loaded by family
  (`load_system`) has that family. A face loaded from a file or from memory (the hosts' Segoe UI file, the embedded
  Roboto and Paper Mono) has none: its typographic family (name 16), else its family (name 1), in the Windows records
  first. Read once, when the face is published, into its own field: `Font.family` stays empty for such a face, because
  it is the base of the system fallback and an embedded family the system lacks would change what the fallback picks.
- **The families come with a monospace flag and weight count** (`font.Family`). fontconfig's `spacing` (mono, dual,
  charcell) and distinct `weight` values; DirectWrite's `IDWriteFont1::IsMonospacedFont` and distinct font weights on
  Windows. CoreText marks none (macOS is not a target): the picker then shows one list. `font.system_families` returns
  them; there is one list of families in trame:font, not a second one without the metadata.
- **The list is read on a chore, once, and kept** (`ui.Font_Families`, the caller's, shared by the pickers of a page).
  A fontconfig or DirectWrite listing reads the disk. It is read at the first opening, not at the page's: a person who
  never opens a picker costs nothing. A family installed during the run shows at the next start; refused: a watcher of
  the font folders for that.
- **A source, not the system, in the picker** (`ui.Font_Source`: the families, a face for one family). The tests give a
  fake one, with no system read; `ui.font_system_source(fonts)` is the system's. Both run on the chores.
- **Each name is drawn in its family, loaded lazily.** Only the rows the list builds (what is in view) ask for their
  face, a batch at a time on one chore, the latest asked first; until it comes the name shows in the interface's font.
  A family whose face cannot be loaded stays in that font and is not asked again. Scrolling fast past a hundred rows
  loads the last batch in view, not the hundred.
- **Faces loaded for the previews stay for the run.** `font.unload` must not overlap a shaping on another thread, and the
  chores shape. A family is loaded once (by its key) whatever the number of pickers and openings.
- **The mono setting lists the monospace families first**, then the others under "Other families". Refused: only the
  monospace ones. The flag is the font's own claim (`post.isFixedPitch`, the advances fontconfig compares): a coding
  font that does not make it must stay reachable.
- **The search is `rank` with `rank_fuzzy`**, the toolkit's one ranking, with a cache and a version: the rows are made
  again when the query or the families change, never in a quiet build. "Default" stays first while the query matches
  its words.
- **A popover with a field, not a `menu`.** A menu takes every key of the frame; the field must type. As the path bar,
  the field keeps the keyboard, and Up, Down, Page Up, Page Down, Enter and Escape are the picker's while it does.
  Home and End stay the field's. A click on the list gives the list the keyboard (its own keys, as every list); a
  letter typed then goes back to the field (`type_to_field`): the list has no type-ahead.
- **Wide list, names never cut, live detail card beside the list.** The list popover is 28 em wide and each row uses
  a wrapping `rich_paragraph` over a `row_h` strut so long family names wrap instead of eliding. Selecting or hovering
  a row opens a non-interactive card beside the list (on its right, else its left, omitted when neither side fits): full
  family name, origin (System or Embedded via `font.face_embedded`) with weight count or variable `wght` range, a
  two-line specimen (`Aa Bb 0O 1Il -> !=` / `The quick brown fox 0123`) rendered in that face (with its
  `default_features` when present), and the count of user-toggleable OpenType features.
- **OpenType features in a dedicated `Features (N)` popover beside the picker** (`ui.font_features_button`).
  `font.face_features` parses GSUB and GPOS FeatureList + FeatureParams + `name` tables in pure Formula (identical on
  DirectWrite and HarfRust), drops internal shaping tags, and reads human labels and samples from the font.
  `font_families_facts` reads a face's features and `wght` axis on a chore. The same chore prepares the sample faces
  and the detail card's default-feature face. `Font_Families` keeps these results together for the plain face.
  The button counts active non-default-on features, disables itself when a face exposes no shown features, and opens a
  grouped list (Stylistic sets and variants, Numbers, Ligatures, Letter forms; scrolled past 12 items). Each row has a
  checkbox, human name, monospace tag, and a live specimen shaped with only that feature enabled. `Defaults` resets to
  `""` (the family's defaults). Refused: inline feature chips inside the font dropdown or a separate settings row.
- **`appearance.text.mono_features` shares the monospace font's row.** `prefs_page.line_of` maps `MONO_FEATURES_PREF`
  to `MONO_FONT_PREF`, so pages, search and the palette show one row with both controls; `MONO_FONT_TAGS` includes
  `"features"`, `"ligatures"` and `"opentype"` so searching finds it. Refused: a raw text input row for feature tags.
- **Choosing applies at once.** The picker and the features button return the value chosen ("" for default); the
  settings page sets the preference in the same build, as for every other control, and the toolkit applies it (below).
  No `restart`.

## Who applies the families

The toolkit, for every program: `prefs_page.standard_watch` calls `ui.use_text_family` at each change of a family
setting. One need, one API. Before, each program read the settings at its start and loaded the faces itself (papier,
classeur), one never applied them (cliche), one listed the system's families on the interface's thread (opencode
native's fork); each had its own bugs and none followed a change without a restart.

- **The State holds the program's three text faces** (`ui.Text_Face`): the program's own (`set_text_faces`, given once
  in `Standard_Targets.faces`) and the chosen family's face (`Family_Face`), with a serial. The style root holds them:
  a view's window reads its owner's, so every window follows with nothing to copy.
- **The face is loaded on a chore**, by the program's `Font_Source` (the system's: `font.load_system`), with its bold
  and italic faces: `font.styled_face` reads the disk for a system face, instantiates `wght=700` on variable faces
  (such as Paper Mono), preserves feature cascades, and caches its result by key. Until the answer the program's face
  stays; the swap is one build.
- **OpenType features apply on top of the active face** (`ui.use_text_features`, `Text_Features`). `state_text_face`
  strips any prior single-face feature wrapper via `font.features_base` and applies either the user's parsed list
  (`font.features_parse`) or `font.default_features` via `font.with_features`. The featured `Font_Id` is cached and
  rebuilt only when the base face or feature serial changes; changing features bumps `text_faces_serial`.
- **`begin_build` puts the interface face in use in the base style's place** (the chosen one, else the program's given
  in the targets), after `Build_Params.base` (the owner's for a view's window). The program keeps giving its own face as the base: Default is then the program's again with
  nothing to restore, and the page names it. Refused: the program reading the chosen face into its base each build;
  every program would have to, and one that forgot would draw half in each.
- **`mono_font()`, `prose_font()` and a markdown view's text read the State**, so a program that draws through them
  follows with no code. A program that holds a face of its own derived from them (a bold weight, a cache of measured
  text) watches `text_faces_serial`.
- **A newer ask drops an older answer** (`Family_Face.asked`): two families chosen in a row end on the second whatever
  order the chores answer in. Default is set at once: nothing to load.
- **A missing family leaves the program's face**, logged. Refused: falling back to another family; the person sees
  their choice did not take, the picker shows the name in the interface's font.
- **The program's other faces stay its own.** A terminal face (opencode native's) is not a standard setting; the
  program uses the same `Family_Face` for it rather than a loader of its own.

## The machines

- The picker: closed -> (a click on its button, Down, Enter or Space on it) -> open -> (a choice, Escape, a press
  outside it, the keyboard leaving it) -> closed. Opening selects the current family and puts it in view.
- The families: none -> reading (the first opening) -> ready. Not read again.
- A family's face: not asked -> asked (its row built) -> loaded | missing.
- A face's facts (`Font_Face_Facts`): not asked -> reading (on a chore) -> ready. Not read again.
- The features button (`Font_Features_Picker`): closed -> (click when face has shown features) -> open -> (click,
  Escape, press outside, or face loses features) -> closed.
- A text face (`Family_Face`): the program's -> (a family asked) -> loading -> (the chore's answer, if still the last
  ask) -> the family's | missing (the program's). Any -> (Default) -> the program's, at once.

## Subtle points

- At the start, a family in the settings file is loaded like a change: the first frames can draw in the program's
  face, then the chosen one. Refused: loading it before the window, on the interface's thread.
- A program that gives as its base font the face in use rather than its own, and no interface face in
  `Standard_Targets.faces`, makes Default stick on the chosen face: `text_own_face` then reads the base style for the
  program's face. A face given in the targets wins over the base style.
- A family chosen that the system no longer has shows as its name, in the interface's font: the picker does not
  pretend it is in use.
- The comparison of a value with a family folds by ASCII: fontconfig and DirectWrite match family names without case.
- The rows' identities are their kind and family index: the list keeps its measured heights across a search.
