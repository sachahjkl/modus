# Build View

The nonblocking boundary is `draw`. A tick reads the completion flag and submits work.
Keep `finish_work` outside this boundary: it waits for the worker during shutdown.
The Linux monotonic clock reads `CLOCK_MONOTONIC` with the `clock_gettime` syscall.
This keeps the frame's clock read independent of the mutable Linux import table.

Use the first toolbar as the Windows title bar. Drag from any passive
area, including the logo, path and build status. Reserve 112 logical
pixels between controls. Move commands down when that space runs out.
The Formula mark identifies both
the application and its executable. Keep every page accessible at narrow
widths through the overflow menu. User zoom applies to the whole interface,
including charts, and persists independently of the monitor DPI. Reserve
Ctrl+wheel for interface zoom. Chart zoom has its own controls.
Use 20 logical pixels for Material Symbols. Their paths include padding,
so a 16-pixel box makes the visible marks smaller than the adjacent text.

Search ranks exact names before prefixes, substrings and qualifier hits.
Only then show fuzzy subsequences. Keep ranking and filtering off the UI
thread. Use the same matcher for highlights and ranking, with byte ranges
on UTF-8 boundaries. Keep match positions only for visible results. Filter
by destination or restrict matching to contiguous text without rebuilding
the corpus. A new query invalidates the previous selection and results.
Use orange behind matched graphemes to distinguish them from blue
navigation and row selection. Keep the text dark on bright orange and
white on burnt orange.

A single letter can select almost the entire report. Sort numeric keys
with the standard radix sort instead of comparing records. Put the input
index in the low bits so equal scores keep report order. Reuse the key
and scratch buffers across queries.
Keep each destination alongside its prepared strings. This avoids a
second table of borrowed names and a cross-table index invariant.

## Following a symbol

Use the procedure index within one report for all navigation. Keep back and
forward history local to that report. A rebuild invalidates every such index.
Only qualified output identities can cross the boundary between two builds.
Retain bounded compact snapshots rather than workspaces. Prepare comparisons
on the worker when the baseline changes.

Expose reusable analysis in std:devenv/build_profile. The inspector adapts
compiler data to plain records. Keep graph traversal, ranking, address lookup
and layout experiments usable without the compiler or a display.

Distinguish measured procedure generation from time spent checking a whole
module. Attribute retries to the symbol that consumed the time. Preserve
worker intervals for zoom. A pipeline path follows observed dependencies,
not the sum of overlapping spans. Only count compile-time work that ran.

The flame graph groups measured generation work by module, source file and
procedure. These are ownership levels, not sampled call stacks. Width encodes
worker time. Warm colors separate adjacent frames. Keep wall time on a separate
axis. Index cumulative boundaries on the worker so zoom and drawing can skip
subpixel frames without scanning the report.

Threads shows wall time by scheduler slot. Slot zero is
the calling thread. Partition its phase scopes at check passes, image finalization,
jobs and joins. A more specific interval replaces its parent for that time.
Keep the original procedure spans for cost and coverage. A join measures the
call, including cleanup, not time asleep. From callback return to that slot's
join completion, the slot has no task. The OS thread can already have exited.
Between a successful join and the next spawn request the slot has no worker.
Include the leading and trailing absence of each slot used by the build.
These are scheduler slots, not a census of auxiliary threads. Keep startup
and gaps inside generation unobserved unless a more precise record exists.
Only the caller publishes trace records, after joining the worker that wrote them.

Use the same ordered check steps for the measure trace and the native view.
Record boundaries once, including separate contracts, context, imports, runs
and warning checks. Do not reconstruct timestamps from accumulated totals.
Show the full step duration when the selected segment excludes nested jobs.
Report CPU time separately from wall time. Sample the calling thread at the
edges of the build and each worker inside its callback. These samples exclude
thread startup and teardown. A missing sample is not zero. Neither clock
identifies why a thread stopped running. The Linux helper that prepares
declaration pages can overlap a full registration wave, so give it a separate
lane outside the numbered slots.

The workspace inherits the command's decision to parallelize only built-in
analysis. Run that wave on the compiler slots with the caller taking slot
zero, like body checking. Otherwise the view profiles a serial workload
that the same command runs in parallel. Keep diagnostic order by file.

Keep the hot interval array fixed-width. Store two nanosecond timestamps and
the prefix maximum used for overlapping lookups, a signed procedure index,
one byte each for slot, kind, scope and flags. A scope refers to a phase,
check step or finalization in the report. Never repeat strings per procedure.

Use recorded edges to explain direct calls and reachability. Keep address
references separate from calls. Missing edges, indirect calls and roots must
not become invented callers. Attribute specializations to their source generic.
String references must come from real references to emitted data.

Inspect the selected procedure on demand. Reuse the compiler's lowering,
optimization and allocation passes. Label regenerated IR and distinguish it
from the executable's bytes. Synchronize panes only at known source or
instruction locations. Never infer correspondence from relative scroll offsets.
Only a native debug workspace collects source places during selection. Keep the
places of values that emit bytes. Rebase worker offsets when their code joins
the image. Discard places from a failed attempt and collect them on retry.
Report actual inline decisions and allocation locations when available.

Show proposed field order separately from the checked layout. Restrict the
experiment to ordinary structures and never edit source. Restrict address
navigation to validated extents. A graph or table paints bounded visible
work. Use the existing UI splitters, tooltips and menus.

## Profiles and navigation

Keep the reusable calculations in `std:devenv/build_profile`. Accept plain records
and caller storage. Neither the compiler nor the window is a dependency of that
module. A native report borrows from its workspace until the worker retires it.
Keep only compact history samples and a copy of the previous procedure keys and
sizes for comparison. Never retain a chain of compiler arenas.

Use the procedure's symbol and module, not a match on the displayed name. A jump
to the binary converts a code offset relative to the image into a file offset in
the emitted text section. Use the same selection for source, IR and disassembly.
Generate expensive text on request, off the window thread. Ignore stale requests
on rebuild. Index navigation targets when the report changes.

Structure layouts distinguish actual field extents from gaps and tail padding.
Dependencies come from resolved imports, not source text. The treemap, structure
layout and import graph can all be computed without a display.

Keep clock values out of deterministic compile-time execution. The native worker
collects timings and memory observations only for the inspector. A span belongs
to the worker that executed it. Unobserved activity is not a measured wait.
Distinguish arena use at a phase boundary from a high-water mark.

The root build program selects the native window with `GUI=true`. The worker runs the
same workspace operation as the build program. It measures load, check and generation
with a monotonic clock. The clock stays outside the data available to pure compile-time code.

The self-build is a native workspace inspector. The overview shows measured compiler
phases on a shared time axis and compares the largest generated procedures. Profile
views group recorded procedure sizes and declaration kinds. The other views expose
the typed report in source order. The inspector does not parse a log.

After code generation the worker passes the same image to the executable writer as
the root build. Inspect that file in memory. A path can name a different build or
an older successful run. Keep file extents separate from mapped sizes: padding and
zero-filled memory differ. ELF segments can overlap sections. PE resources belong
to their section. Never add those overlapping ranges to the file size. Only a
bounded byte preview and visible rows depend on the selection.

The window owns navigation and selection. A worker compiles and publishes one
immutable report and prepares the profile counts and procedure ranking.
During a build, publish only atomic phase boundaries and the completed check
pass count. Draw elapsed work on the overview timeline. Its right edge is
the present, not a prediction. Report indexing follows compiler work and
must not contribute to compiler throughput.
Each procedure carries its module qualifier, even when names repeat.
Rebuilding retires the previous report on the worker. A frame draws only the
visible rows; the report stays valid while a frame uses it.

The native window uses the same controls and software renderer as the headless
capture. The default theme uses a near-black background. Reserve bright colors
for actions, measurements and addresses. Keep labels readable on selected rows.
Use the built-in Material Symbols as landmarks for views and toolbar actions.
Keep text labels and omit the icon first when a tab becomes narrow. Reuse
the same symbol in search results so each destination stays recognizable.
Changing the theme does not reset the selected region or issue another build.
Headless mode runs the same build and captures the resulting views without
connecting to a display server.
