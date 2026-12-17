# Mermaid diagrams in Markdown

Math shares the diagram queue and its ownership rules. The source stays in the rich run for selection,
copy and incomplete answers. Only the frame binds the drawing to the run. The same paths follow the
text colour and screen scale. Inline and display use different layouts, even for the same source.
A display occupies its own line. An inline equation shares the baseline of the surrounding prose.

A ````mermaid``` block in any Markdown a program shows is drawn as its diagram. papier and opencode native each laid
out the blocks with `trame:mermaid`, for each theme lightness, and kept the drawings in a cache. The shared layer is in
`trame:markdown`:

- `markdown.Diagrams`: the cache, by the text's hash and the lightness, bounded.
- `View_Options.diagrams`: when set, `view` draws a closed mermaid block as its diagram.
- `markdown.diagram_block`: the same block for a program's own `View_Options.code`.
- `markdown.diagram_view`: a diagram in a `ui.preview` (zoom and pan), for a viewer.

## Decisions

- **A node's fill determines label contrast.** A custom fill can invert the theme's lightness.
  Resolve the label against the node's own solid fill during layout, before SVG groups disappear.
  Preserve readable colours and leave unrelated edge labels and ordinary SVG drawings alone.

- **The layout is a procedure the program gives (`Diagrams.layout`), usually `mermaid.layout`.** `trame:mermaid` links
  the native library (trame_native). If `markdown` imported `mermaid`, every program that shows Markdown would link it,
  wanted or not, and the markdown tests would need the native library on every system. With a procedure, `markdown`
  imports `svg` only (pure Formula). Dependencies: `markdown` → `svg` → `draw`, `font`, `paint`, `ascii`, `turn`;
  none of them imports `markdown` or `ui`: no cycle.
- **The layout runs on a chore (`ui.task`), never on the interface's thread.** A layout takes milliseconds to tens of
  milliseconds, in proportion to the diagram, and it runs in the native library. Until it answers, the block shows its
  text as a code block. The answer comes at a next build; the task's post wakes the window.
- **One entry per text and theme.** The key is the FNV-1a hash of the text, with the theme drawn in and whether it has
  its background mixed in. A change of theme lays out again once, then both stay.
- **The diagram's theme is the person's, not the program's.** A program in a dark theme may hold a diagram the person
  reads better light. `ui.Diagram_Theme` is the program's lightness (`.Program`, the default) or one of Mermaid's
  themes; it lives in the State (`ui.set_diagram_theme`, from the standard preference `appearance.diagram_theme`), so
  every program has it with no code. A viewer gives `diagram_of` a theme of its own (`diagram_theme_dropdown`).
- **A chosen theme brings its background.** Mermaid's themes are made for their background: white, or #333 for the dark
  one. Drawn on the program's, a light diagram in a dark program loses its contrast. So a chosen theme is drawn on its
  own background with a margin of `DIAGRAM_PAD_EM` around it. The background shares the square corners of other
  technical blocks. The diagram keeps the shapes defined by its layout. `.Program` draws on the program's background.
- **A bound on the entries (`DIAGRAMS_KEPT` by default).** At the bound, the entry used least recently (by the build
  index) goes. A pending entry never goes: its task writes it. An entry the current build asked for never goes either:
  its box draws it after the build. With more diagrams on the screen than the bound, the cache keeps more for a while.
- **Each entry on the heap.** A box keeps a pointer to the drawing until the frame is drawn, and the map moves its
  values when it grows. A diagram that is not a diagram is kept too, with
  its reason: it is not laid out again at each frame.
- **Only a closed block is laid out.** A block still being written (an answer that streams) changes at each chunk: a
  layout per chunk would be lost work. It shows its text until its fence closes.
- **The cache outlives no task.** Each task holds a reference to a small link to the cache. `diagrams_destroy` cuts the
  link; an answer that comes after it frees its drawing and does nothing else. The link goes with the last reference.
  So a program can destroy the cache while layouts run.
- **The scale.** Mermaid draws its text at 16 px. The diagram is drawn at the text's size (`em / 16`), never shrunk to
  its column: squeezed, its words were too small to read. A diagram wider than its column scrolls sideways, as a wide
  table does (the column's width of the last frame decides: the box keeps its key).
- **The words are the program's.** A block that is no diagram shows its text, as the code block. The reason
  (`Diagram.why`) is for a program that wants to say it.

- **The engine is merman** (native/mermaid), Mermaid's parser, layouts and SVG ported to Rust. Its labels are SVG text
  (`htmlLabels: false`), in the classic look; its colours are in a style sheet, which the svg package reads (css.fm).
  On a flowchart of nested subgraphs it took 4 ms.

- **A thin stroke keeps continuous coverage.** A direct line under one screen pixel can miss every pixel center.
  Keep its width and use the affine rectangle path, which adds room for antialiasing. Apply this in the draw layer
  for all direct strokes. The test locates the flat top of a stadium and a rectangle from their SVG geometry.

## Refused

- **mermaid-svg** (the engine until v0.370). Its layout set nested subgraphs over each other and cut the top of the
  drawing: a diagram of three machines with their services was unreadable.
- **mermaid-rs-renderer.** It laid out the same flowchart in 240 ms, with long detours in its lines.
- **A layout at load for both lightnesses** (papier's way). It lays out diagrams that are never shown in a theme, and it
  runs on the loader's thread, which `markdown.view` does not own.
- **The viewer's chrome in `markdown`** (opencode native's direction menu, copy as picture). That is the program's
  layout and words. `diagram_view` gives the zoomed drawing only.
