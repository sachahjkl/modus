# Live Note-Driven GUI Designer (`trame:designer`)

Breadcrumb items carry their own IDs in the editable list. Moving or translating a label preserves its button.
The canvas and exporter share the parser so that repeated labels select distinct destinations in both views.

The executable owns the program identity and icon. The film tool imports only the application module so it can
record the same interface without declaring a second executable identity.

A typed toggle keeps the label on the declaring field. The inspector translates it each frame and gives
the control the same accessible name. A separate binding supplies stable IDs. Neither the row index nor
the translated words identify the control. Edits still target the original field for the source patch.
The session binds a pointer to each annotated boolean during typed initialization. Both inspectors edit the same field.
Undo and source patches use the usual session history.

A live GUI designer built directly on Formula's compile-time `@(...)` typed notes, `base:compiler` introspection, `std:lang/lexer`, and `std:lang/parser`. A developer marks a plain Formula struct with `@(designer.Editable)` and field notes (`Section`, `Range`, `Color`, `Padding`, `Rect_Handle`, `Label`, `Hidden`, `Read_Only`). At compile time, `#run designer.schema_of(T)` extracts a static schema value with zero runtime reflection setup and records the source file path from `compiler.type_source_span(T)`. At run time, the designer renders a dense inspector and direct-manipulation canvas handles over the live interface, tracks transactions through `trame:undo`, and patches the originating `.fm` source file on disk without blocking the interface thread.

## Irreducible constraints

Read each field and its typed notes from the same descriptor in `type_info(T).fields`.
Declaration order determines section membership. Enum choices retain their declared values even when the schema limits the number of choices.

1. **Identity-anchored patching, never stale byte offsets.** `compiler.type_source_span(T)` identifies the source file at compile time, never the write offset. After the first save, any edit that changes literal width (`8` -> `12.5`) shifts every byte offset that follows. Every write therefore re-reads the current `.fm` file on a worker thread, re-parses it with `std:lang/lexer` and `std:lang/parser`, locates the target declaration by semantic anchor (`source_symbol` keyed compound literal or struct field default), and resolves fresh byte spans on every save.
2. **Zero main-thread I/O.** Reading the `.fm` file, hashing it with BLAKE3, lexing and parsing its AST, splicing the replacement slices, re-parsing to verify validity, and writing the temporary file atomically via `fsx.write_atomic` all run on a `trame:tasks` worker. The interface thread only updates live struct memory, builds the inspector and canvas overlay, and drains completed sync results.
3. **Byte-exact preservation of comments and surrounding code.** The patcher never pretty-prints the whole file or the whole struct. It computes sorted non-overlapping byte-span replacements `(span_start, span_end, replacement)` for dirty fields only, applies them in descending `span_start` order, and leaves every comment, blank line, trailing comma, and untouched field byte-for-byte intact.
4. **Fail-closed conflict and expression guards.** Before writing, the worker compares the file's current BLAKE3 digest against the last known digest. If another editor changed the file on disk, the sync enters `.Conflict` and refuses to overwrite until the user reloads or forces a save. If a field's initializer in source is a non-literal expression (such as `BASE_WIDTH * 2` or a procedure call), the patcher refuses to clobber it and marks the field as expression-locked.
5. **Valid syntax before atomic rename.** After splicing all dirty spans in memory, the worker re-parses the patched source with `std:lang/parser`. If `had_error` is true, the write aborts and the file on disk is untouched.

## Architecture

### Layer 1: Typed notes and compile-time schema (`notes.fm`, `schema.fm`, `comptime_inspector.fm`)

Notes are ordinary Formula structs in `trame:designer`:

- `@(designer.Editable{source_symbol = "DEFAULT_CARD", label = "Card"})`: marks a struct as editable and names the constant or global compound literal to patch (empty falls back to struct field defaults).
- `@(designer.Section{title = "Layout"})`: starts a collapsible inspector group from this field forward.
- `@(designer.Label{text = "Corner radius"})`: overrides the human label derived from the field name.
- `@(designer.Range{min = 0, max = 64, step = 1, unit = "px"})`: bounds and step for scalar numbers and vectors.
- `@(designer.Color)`: marks a `ui.Color` (`[4]f32` / RGBA) field for swatch + inline picker editing.
- `@(designer.Padding{box_id = "card"})`: binds a padding scalar or `[4]f32` to canvas inset handles on the named `ui.Box`.
- `@(designer.Rect_Handle{box_id = "card", axis = .Width})`: binds a scalar width/height/radius field to direct drag handles over the named `ui.Box`.
- `@(designer.Hidden)` / `@(designer.Read_Only)`: omits a field or shows it read-only without patching.

`comptime_inspector.fm` provides the zero-RTTI compile-time path powered by Formula's `#for f, idx in type_info(T).fields`, `#for ev, vi in type_info(E).variants`, `f.has_note(N)`, `f.note(N)`, and typed `v.(f)` lvalue field access:

- `designer.inspect(target: ^$T, state: ^Inspect_State, baseline: ^T = nil)` unrolls every visible field of `T` directly into dense Trame inspector controls at check time. `@(designer.Hidden)` fields compile out completely, enum dropdowns unroll from `type_info(f.type).variants`, and edits mutate `&target.(f)` directly with zero `std:reflect`, zero `rawptr` casts, zero `#run schema_of` boilerplate, and no fixed `MAX_FIELDS` or `MAX_ENUM_VARIANTS` capacity limits.
- `designer.struct_fields_equal`, `designer.struct_dirty_count`, `designer.struct_patch_entries`, and `designer.enum_variant_name` perform zero-RTTI equality checks, dirty counts, and Formula source-literal generation directly from `T` so callers can feed `designer.patch_source` without `std:reflect`.

For full background file-sync sessions (`Session`) with canvas drag handles, `designer.schema_of($T)` still extracts a plain `Schema` value inside `#run` alongside `compiler.type_source_span(T)`.

### Layer 2: Pure identity-anchored AST patcher (`patch.fm`)

Pure, deterministic, headless-testable transformation over source bytes:

- Locates either a top-level constant/variable declaration matching `source_symbol` whose value is a `Expr_Compound_Lit` (or unary/cast wrapping one), or the `Expr_Struct_Type` of `type_name` for field defaults.
- Supports flat fields (`width = 360`), color literals (`accent = {0.32, 0.56, 0.96, 1.0}`), vectors (`margin = {16, 12}`), booleans, enums (`.Accent`), strings, and integers/floats.
- If a dirty field is absent from a keyed compound literal, inserts a new keyed entry cleanly before the closing `}` (matching the literal's indentation and trailing comma style).
- Refuses non-literal initializers (`Expr_Binary`, `Expr_Call`, `Expr_Ident` other than `true`/`false`) unless the caller explicitly forces overwrite, returning `.Expression_Locked`.
- Produces both the patched source bytes and a unified line-diff summary for the live code-morph preview pane.

The Designer example submits a snapshot of the card when an edit changes it. A worker parses the source and prepares the diff rows. The latest edit owns delivery. Reset and close cancel delivery so an older job cannot restore an obsolete preview.

### Layer 3: Async file sync state machine (`sync.fm`)

Each session allows one source job at a time. Submit it through the worker pool's nonblocking ingress ring.
The worker publishes its result before waking the interface. Polling transfers that result without taking a lock.
The session and the job each hold a reference so a job can finish after the inspector closes.

Explicit state machine per `Session`:

- `Clean`: in-memory values match the last synced source snapshot; `disk_hash` holds the BLAKE3 digest of the file.
- `Dirty`: live values changed since the last write; debounced auto-save (or explicit Save) transitions to `Writing`.
- `Writing`: a single `trame:tasks` worker job is in flight. Additional live drags while `Writing` stay coalesced in `pending_resync` so at most one write job runs at a time per file.
- `Conflict`: the file's BLAKE3 digest on disk differs from `disk_hash`. No write happens until the user chooses Reload or Force Save.
- `Error`: I/O, parse, or anchor lookup failure; displays the exact error without losing live edits.

### Layer 4: Live inspector and canvas overlay (`inspector.fm`, `canvas.fm`)

- **Inspector:** built inside `ui.dense_scope` with collapsible sections (`ui.tree_header`), `ui.drag_number` for bounded/unbounded numbers and vectors, swatch + RGBA controls for `ui.Color`, `ui.dropdown` for enums, `ui.check_mark` for bools, `ui.line_edit` for strings, dirty dots per modified field, Undo/Redo via `trame:undo`, and an optional live source-diff preview.
- **Canvas overlay:** reads the settled `ui.Box.rect` of boxes matched by `Rect_Handle.box_id` and `Padding.box_id` after the target UI builds. Draws selection outlines, corner/edge drag handles, padding guides, and live pixel rulers without altering the target layout tree. Dragging a handle mutates the bound struct field directly on the interface thread, records a coalesced `trame:undo` snapshot on drag release, and marks the sync session `Dirty`.

### Layer 5: Multi-screen project model, drag-and-drop, and Formula codegen (`blueprint.fm`, `project.fm`, `codegen.fm`)

- **Multi-screen project (`Project`, `Screen`):** owns a dynamic list of screens, each with its own `Blueprint_Session` (component tree, Actions graph, viewport, appearance, and branching undo history). Users create Blank screens or starter layouts (`Dashboard`, `App_Shell`, `Settings`, `Dialog`, `Blank`, `Form`, `Auth`), rename screens inline (updating `Navigate_Screen` targets across every screen), duplicate, or delete screens. `project_to_json` and `project_from_json` serialize and load complete `.trame.json` projects using `std:encoding/json` off the interface thread (`ui.file_dialog` + `ui.task`).
- **Blueprint document (`Blueprint`, `Blueprint_Session`):** stores an ordered component tree across 28 palette kinds in 4 categories (`Layout`: `Column`, `Row`, `Card`, `Grid`, `Spacer`, `Divider`; `Controls`: `Button`, `Primary_Button`, `Input`, `Text_Area`, `Checkbox`, `Switch`, `Radio`, `Slider`, `Range`, `Stepper`, `Dropdown`, `Segmented`; `Display`: `Heading`, `Text`, `Badge`, `Progress`, `Spinner`, `Kbd`, `Stat`, `Alert`; `Navigation`: `Tabs`, `Breadcrumb`), explicit `Size_Mode` (`Auto`, `Fill`, `Px`, `Em`) for both width and height, native Trame per-node styling (`intent: ui.Intent`, `face: ui.Button_Face`, `hue: ui.Hue`, inherited `radius = -1` or explicit pixel override), document appearance (`theme_name`, `finish: ui.Finish`, `rounding`, `dark_mode`), viewport presets (`Desktop` 1280, `Tablet` 820, `Mobile` 390, `Fit`), and canvas zoom.
- **Direct tree and palette drag-and-drop:** `blueprint_move_node` and `blueprint_insert_at` support reordering before/after siblings and reparenting into containers while rejecting moves of Root or drops onto a node's own descendants (`blueprint_is_descendant`). Every drop commits a labeled snapshot to `trame:undo`.
- **Branching history:** wraps `Blueprint` snapshots in `undo.Tree(Blueprint)`. Every insertion, drag reorder, reparent, duplication, deletion, appearance change, or property commit adds a labeled node without discarding alternate branches. `blueprint_history_panel` connects the tree directly to `ui.history_tree`.
- **Formula code generator (`blueprint_emit_formula`, `project_emit_formula`):** emits idiomatic `trame:ui` Formula code for a single screen (`#module designed_view`, `View_State`, `build_view`) or a full multi-screen application (`#module designed_app`, `Screen_Id`, `App_State`, per-screen `build_screen_*`, and `build_app` switch). `examples/designer` caches the emitted text, `trame:syntax` spans, and palette search results so frames perform no redundant work.
- **Standalone release app (`examples/designer`):** ships as `trame-designer-linux-x64` and `trame-designer-windows-x64.exe` (with embedded `data/icon.ico` via `@(identity)` `pe.Program_Identity`) via `tools/trame/designer_package.fm` and `.github/workflows/release.yml`. It uses Trame's full product shell: self-rendered integrated title bar (`platform.set_integrated_title` + `prefs_page.SYSTEM_TITLE_PREF`), full Settings page (`trame:prefs_page` + `trame:config` + `prefs_page.Standard_Watch`), crash reporting (`host.program_start`, `trame:crash`, `trame:crash_bar`), background updater (`trame:update`), diagnostics and lock-free log tail (`trame:log`), and `ui.about_modal`.

### Layer 6: Node-based Actions workflow definer (`actions.fm`)

- **Typed catalog (`ACTION_CATALOG`):** 19 pre-built `flowgraph.Node_Def` entries across 4 groups (`Triggers`, `State & UI`, `Feedback`, `Logic`) including `Navigate_Screen` using 4 typed port kinds (`ACTION_PORT_FLOW` Yellow, `ACTION_PORT_TEXT` Blue, `ACTION_PORT_NUMBER` Green, `ACTION_PORT_BOOL` Purple). `Param_Def` schemas drive `ui.node_inspector` directly, with dynamic `.List` callbacks supplying live matching widget targets from `Blueprint.nodes`, project screen names, and built-in `ui.THEMES` names.
- **Unified undo ownership and rename sync:** `Blueprint.actions` stores the `flowgraph.Graph` directly inside each `Blueprint` snapshot, deep-cloned in `blueprint_clone` and freed in `blueprint_destroy`. Every edit to the UI tree or the Actions graph travels together across `trame:undo` branches. Manual label edits through `blueprint_set_label` rewrite matching target parameters in `Blueprint.actions` so existing wires stay bound when widgets are renamed; runtime `Set_Text` mutations disable target sync (`sync_actions = false`) so an action never rewrites its own target.
- **Cycle-bounded live execution (`action_graph_trigger`):** walks control-flow links in BFS order bounded by `ACTION_MAX_STEPS` (`64`), evaluates pure data nodes (`Format_Text`) on demand with depth bounds, applies UI/state mutations directly to the live canvas, records `.Done` and `.Skipped` branch traces for `ui.node_graph` and the `Last run` panel, and returns typed side effects (`Toast`, `Clipboard`, `Open_Url`, `Set_Theme`, `Log`, `Call_Proc`, `Navigate_Screen`). Opening external URLs runs off the interface thread through `ui.task`.
- **Idiomatic Formula handler codegen (`codegen.fm`):** wraps wired widgets in native Formula blocks (`if ui.button(...).clicked`, `if ui.checkbox(...)`, `if ui.toggle(...)`, `if ui.number(...)`, `if ui.slider(...)`, `if ui.dropdown(...)`, `if ui.segmented(...)`, `if ui.tabs(...)`) and emits plain Formula statements (`ui.announce`, `platform.set_clipboard`, `platform.open_url`, `log.info`, `fmt.printf_alloc`, `st.active_screen = .<Screen>`, `if ... { ... } else { ... }`) with zero hidden runtime dependency.

## Refused alternatives

- **String struct tags (`debug:"0..100"`):** untyped, checked only at run time, and cannot carry structured handle metadata (`box_id`, `axis`, `unit`). Replaced by Formula's compile-time typed `@(...)` notes.
- **Text regex / substring replacement:** breaks on comments, duplicate field names in other structs, missing optional fields, and multi-line color literals. Replaced by `std:lang/lexer` and `std:lang/parser` AST anchoring.
- **Full-file AST pretty-printing:** destroys hand formatting, alignment, and comments. Replaced by descending-offset byte-span splicing.
- **Storing compile-time byte offsets for later writes:** breaks on the second edit whenever a value changes character length. Replaced by semantic re-anchoring on every save.
- **Synchronous `os.write_entire_file` on drag:** blocks the interface thread on disk I/O and risks partial files on crash. Replaced by `trame:tasks` worker jobs + `fsx.write_atomic`.
- **Merging into `trame:debug`:** `trame:debug` is an ephemeral runtime inspector that never writes source files and compiles out with `TRAME_DEBUG_WINDOW=false`. `trame:designer` is an opt-in source-authoring tool that depends on `std:lang/lexer`, `std:lang/parser`, `std:crypto`, and `trame:fsx`.
