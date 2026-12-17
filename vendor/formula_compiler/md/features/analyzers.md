# Native analysis packs

A project compiles a pack with the Formula driver. Its registry separates diagnostic
rules from selection refactorings. Built-in simplifications use the rule path.
A linked pack uses the compiler's type system to check the interface. New rules require
no compiler source changes. The compiler does not execute paths from EditorConfig.

## Data flow

```mermaid
flowchart TD
    Config[".editorconfig"] --> Policy["std:devenv/editorconfig<br/>effective properties per path"]
    Policy --> Format["fmt: layout per file"]
    Policy --> Active["Enabled rules and severities"]
    Flags["-W groups and individual options"] --> Active
    Active --> Cache["Build cache key"]
    Native["Project driver<br/>Rule descriptors"] --> Active
    Source["Source or LPF document revision"] --> Check["Parser and type checker"]
    Check --> Marks["Four checks on marks and bindings"]
    Check --> Batch["Shared typed tables<br/>batches of node indices"]
    Active --> Batch
    Batch --> Builtin["A1001–1014: simplifications<br/>A2001–2007: quality checks"]
    Batch --> Custom["Project callbacks"]
    Builtin --> Results["Ordered diagnostics and replacements"]
    Custom --> Results
    Marks --> Results
    Active --> Results
    Results --> CLI["CLI text / JSON"]
    Results --> Fix["migrate: selected edits"]
    Fix --> Verify["Check the new source before writing"]
    Results --> LPF["LPF shared memory<br/>document + revision + byte span"]
```

## Selection and fixes

Expose each typed simplification once. A1001–A1016 report a byte range and a replacement.
The editor offers one edit. Migration selects rule IDs or the effective policy, batches
non-overlapping edits, then checks the result in memory. An enclosing edit takes precedence.
Recheck nested matches on the next pass. Reject an unstable result before writing.
Obsolete syntax still needs a token pass before the checker can build a typed tree.
A2001–A2012 report suspicious code. Do not silently remove side effects.

A silent rule supplies editor fixes without CLI output. Suggestions reach the editor and
the CLI. Neither counts as a warning or an error. Store only builds without diagnostics
in the artifact cache so a cache hit cannot hide a configured message.

For build and check, start with defaults and the policy of each file. Apply group switches,
then individual switches. The last switch at equal specificity wins. Accept IDs and unique
rule names. Use `-Wall` for standard warnings, `-Wextra` for additional quality checks,
`-Wsimplify` for typed rewrites and `-Weverything` for the whole registry.
`-Werror` promotes enabled warnings. `-Werror=ID` also enables a rule.
`-Wno-error=ID` exempts an enabled rule without enabling it. Disabling a rule takes it
out of promotion. Hash effective severities on both cache paths. Keep mandatory errors
outside this policy. The existing `--warnings error` controls exit status.

Compilation checks every procedure in modules that receive diagnostics. Otherwise a private
procedure in a project import can disappear from build diagnostics but remain in check.
Dependency bodies still follow reachability. Emission only needs reachable procedures.

## Execution model

A separate process needs a stable snapshot of the typed tree. A shared library needs
a stable binary layout and a host loader. Neither pays for itself here. The project
tool and the compiler already build from Formula. Link the rules once. Borrow the source,
node, token and type tables in the process. Do not copy the tree across LPF.

Resolve policy by file. Exclude dependencies and skip disabled rules before building any
index of syntax. Dispatch in batches, never through an indirect call per node. A callback
must treat all borrowed data as read-only. Scratch storage dies after the file.
Rules with the same trigger borrow one list of node indices. The first enabled rule
owns the list. Each callback keeps its own severity and reporter, in policy order.
Clearing a growing arena keeps only its first chunk. Size that chunk for a batch
of enabled rules so workers reuse the same pages across files. Larger files can
still grow the arena. Findings use separate storage and survive the reset.
Most calls contain no slice argument. For A1004, inspect argument syntax before
querying overloads and parameter types. Include named arguments in this filter.
Check the file for parallel loops only when the rule reaches a scratch commit
candidate. Keep the file-wide exclusion for those candidates.
A3008 requires an explicit selector where the context supplies an enum type.
Use syntax and checked bindings to reject other expressions before looking up
the expected type. For calls, scan positional arguments for a candidate before
resolving the callee. Preserve the parameter mapping checks through each
candidate, including tuple forwarding. Use checked type and name facts for the
qualifier so aliases remain valid. Keep the token and gap checks before reporting
an edit.
Only a typed match needs the closing token of a group. Reuse the parser's group scan
on that span. A complete table of edit slots belongs to migration, where edits interact.
For A3001–A3004, match adjacent statements on the block's existing sibling list.
Reuse the node used for traversal to inspect each guard. Skip declarations that
the parser marks as polymorphic or expanding, and skip signatures without results
for A3001. A single-statement guard with the requested action gates procedure
lookup and group scans. Keep each rule's walk and reporter separate so policy
subsets keep the same scope and report order.
Keep findings in source order. Copy their messages and edits into program storage.
The compiler identity covers the native rule code. The cache also needs the effective
severity of each rule. A rule cannot depend on the clock, the network or other files.

The command line and LPF consume the same diagnostics. LPF messages already carry the
document ID and revision. A single edit replaces the diagnostic byte span. A flag
distinguishes a deletion from a missing edit. Keep the 36-byte diagnostic record.
Use its spare 16 bits for the replacement length. Store replacement bytes immediately
after the detail in the existing string pool. Check the range before exposing a view.
Omit an edit above 65535 bytes. Never discard the diagnostic because an edit does not fit.
An editor must reject stale revisions and spans that split a UTF-8 character.

## Discover native packs without a build program

A loose file gets the standard registry. For a project, use the nearest `lexicon.lex`
of the explicit root, even for one file. Resolve pack paths relative to that manifest.
For example, `lexicon { analyzers = ["./tools/lint", "vendor/name/path"], }`
loads two packs in order. Each exports `pack :: proc() -> checker.Pack`.
Append each explicit `--analyzer` path relative to the working directory.
If migration roots select different packs, require separate invocations.
Use `--no-analyzer-packs` to skip project packs and keep the standard registry.
For `build` and `check`, `--no-analyzers` skips all optional analysis. Reject explicit
packs, rule switches and rule listing in this mode. Migration requires rules.
Keep language errors, including malformed exception annotations, mandatory.
Skip pack discovery, the registry, EditorConfig, rule preparation and reporting.
Apply this choice to each program, including child workspaces, the test harness
and the host executable for native compile-time calls. Distinguish the mode in both cache paths:
a raw cache hit cannot certify that a strict build passed. Keep cache reuse
independent from this choice. Do not equate disabling every rule by severity
with bypassing the analyzer machinery.
A linked driver already has its registry, even if a pack returns no rules.
Never rediscover packs from its arguments or during its own build.
Use the normal vendor and `pins.lex` checks. An imported file cannot add executable
code to the registry. An explicit `--analyzer` adds a pack for this invocation.
Canonicalize and deduplicate pack paths. Reject conflicting IDs under the existing
namespace rules. Keep severity in the existing policy, including `-W` overrides.
An explicit `default_severity` can replace the binary default on a rule.

Build a host driver from the compiler and the selected packs, even for a cross target.
Disable pack discovery during this build. The driver receives the original target.
Share the driver between build, check, migration and LPF. Key it by compiler identity,
host, build options, ordered packs and their transitive inputs. Publish a complete
driver atomically. A policy change invalidates findings, not the driver.
Keep the generated source in the cache. Use the original root to resolve pins.
Build without analysis policy. Reuse the artifact manifest and run the result
from a private staging folder. A pack with `#run` bypasses the artifact cache.

Native packs execute with the user's privileges. Require project trust in the editor
before building or running one. Keep built-ins available in untrusted folders.
If a requested pack fails, fail the CLI command. In LPF, show the failure and invalidate
its actions. Replace the provider only after the new driver is ready.

## Registry and action contract before 1.0

The driver accepts a pack even when it contains no rules. A selection does not
need a diagnostic, so a refactoring never needs an empty rule.

```fm
Pack :: struct {
    rules:     []Rule,
    refactors: []Refactor,
}
```

A rule has a `Trigger`, a required batch check and a severity. A diagnostic identifies
one occurrence. It can offer a subset of its rule's actions. A refactoring has a stable
owner ID, a `Trigger` and a selection action. It needs no diagnostic or severity.
Both collections can be empty independently. Validate owner IDs together, ignoring
ASCII case. Keep `OWNER:ID` unique and reserve `replace` for diagnostic replacements.
Apply EditorConfig and `-W` only to rules. Apply project trust to the whole pack.

```mermaid
flowchart TD
    Pack --> Rule --> Diagnostic --> Action
    Pack --> Refactor --> Action
    Action --> Parameters
    Action --> Scopes
    Action --> Resolve --> Edit_Plan --> Document_Edit --> Text_Edit
```

Select an occurrence with `migrate --action OWNER:ID --offset BYTE`.
List the entire file when no offset is supplied. Never choose an alternative
by registration order.

Keep the trigger on the owner. It describes syntax kinds, not applicability.
Use the same syntax index for batch checks and selection queries. Build selection
data on demand. A build that emits diagnostics never needs the refactoring index.
Resolve the selection once per candidate. Keep both the user's range and the matched
node or diagnostic span. Nested matches can share an owner and action ID.

Give `available` and `resolve` the same borrowed context. Availability needs no form
values. Only resolution receives validated arguments and output storage. Do not
compute edits while listing. Bind each handle to the exact match and snapshot,
not an index into a newly computed list. Recheck that match on resolution.
Invalidate handles on provider restart, cancellation, revision changes, dependency
changes or policy changes. Release the match table when the list expires.
Never retain a pointer into scratch storage.

Expose syntax, source ranges, symbol identity, references and type facts through
a read-only semantic view. Return values and snapshot-local IDs. Do not expose
`^Program`, mutable AST tables or a cast back to the compiler. Keep reporting
separate from queries. Derive queries from actual consumers, including the built-in
borrow checks. Do not copy the program per callback. Native code still needs trust.
Use scalar kind and sibling queries to reject candidates or advance a walk
without copying a syntax record. If a walk already reads the record, reuse its
sibling index. Scalar queries keep the same bounds and default values as the
record queries.

The compiler can run its own read-only callbacks on different files in parallel.
The main thread builds the A2007 private-use index while workers run the other
built-in callbacks. Those callbacks do not depend on the index.
The token scan first checks the length and initial byte against the existing demand filter.
A missing bit rules out the name. A match still needs both hashes and symbol resolution.
Keep scratch storage and reports local to each worker. For A2007, retain its
batch and the place of its findings among the other callbacks for that file.
Publish the private-use marks after the join so workers only read symbol marks.
Join the reports in source file order before applying exceptions and sorting.
Preserve callback order within a file. A pack from a project has no concurrency
contract, so a command with project rules keeps the serial path.

## Repetition and destinations

`kind` describes the user's choice. A diagnostic can offer a quick fix or a
refactoring. A selection-only refactoring must have kind `Refactor`.
`scopes: bit_set[Action_Scope]` declares where to repeat the selected action.
Require `Occurrence`. Offer `Document` only for repeatable, parameterless quick
fixes. `--fix-all` requests `Document`. Reserve `Module` and `Project` until
the host can enumerate and check every occurrence. Reject unsupported scopes.

A destination limit describes where one application can write. Default to the
current document. Require an explicit workspace declaration to offer actions that
can touch other documents. Check this limit before listing and against every
returned target. Never infer it from kind, scope or the number of edits.
One rename at one selection can edit three files. A document fix can instead
repeat a hundred times in one file. Keep document repetition local for now.

Use one result, `Edit_Plan`, grouped by document. An omitted target means the
current document. Use an explicit target variant because file ID zero is valid.
An immediate replacement supplies a ready plan. A deferred action supplies one
`resolve` procedure that produces the same plan. Avoid a procedure call and plan
allocation for each diagnostic during analysis. Materialize the immediate plan
only on demand. The host expands repetition against one snapshot, then validates
the combined plan. A producer never writes a file.

## Idiomatic syntax suggestions

Use the A3 family for preferences. Enable it with `-Wstyle` or the per-file
`formula_diagnostic.style.severity` setting. The default is off. An explicit ID
in EditorConfig overrides the family. The CLI group requests suggestions. Only an
explicit warning or error policy escalates them. Use the same typed replacements
in LPF and `migrate --rule style`. Keep style separate from `-Wsimplify` and formatting.

Prefer an idiom only when it preserves evaluation order, types, lifetime and control
flow. Reject missing semantic facts and spans with comments that the rewrite loses.
For failure propagation, match the exact success convention and returned values.
For loops, prove that bounds are stable and that the induction variable cannot escape.
For min and max, exclude floating point, side effects and overloaded operations.
Restrict short forms to single, readable expressions. Skip ambiguous matches rather
than relying on a successful recompile as proof of equivalence.

## Strict projects and local exceptions

Set `formula_diagnostic.all.severity = error` on first-party compiler and tool
sources. This also covers new rules. A family setting overrides the project default,
then the individual rule and CLI options apply. Test fixtures can deliberately
exercise other policies.

A declaration can document an exception with `@(allow("A2006", reason = "callback signature"))`.
Keep the rule ID and the named reason as separate string tokens. Report invalid
values at their own tokens. A colon in a reason has no special meaning.
Require one analyzer ID and a nonempty reason. Apply the exception to findings
inside that declaration only, before promotion, action listing or migration.
Do not exempt other declarations, selection refactorings, groups or mandatory errors.
Treat the note as compiler metadata, not a reflected application value.

## Additional quality checks

Keep these rules opt-in for other projects. The compiler and its tools enforce them.
A1015 simplifies boolean identities only when the replacement keeps the type,
precedence, evaluation and comments. A1016 removes a named zero only from a
complete return whose last declared result is an error enum. Check the expanded
count first. An earlier error enum can be data in a return that already omits success.
A2008 reports a copy from a local slice to
itself only for the built-in operation. A2009 reports an exit that skips a matching
release of a local resource. Use checked standard library identities, not spelling.
Exclude ownership transfers and paths with deferred cleanup. A2010 checks public
procedure names for snake case. Exclude foreign names, exports and type declarations.
Keep these three checks diagnostic-only: changing ownership or an API requires review.

A2011 reports an unused exception only after the named rule actually ran. A disabled
or unavailable analyzer supplies no evidence. Do not infer use from source text.
Use the findings before filtering. Keep the diagnostic out of forced migration.
Never suppress a mandatory error or exempt an entire group.

A2012 (`arena-use-after-reset`) follows successful byte, slice and pointer allocations
from a local fixed or growing arena. A local mark on a fixed or growing arena
parameter can also start a proof.
An explicit `fixed_arena_allocator` or `growing_arena_allocator` supplies its
arena's current region to known standard library allocation calls. The
allocator does not capture the region at construction. Follow local copies of these views,
marks and allocators by checked binding identity.
Inspect checked direct calls with a known arena pointer, allocator or successful view.
A fresh allocation belongs to the region at the call. A borrowed view keeps
its argument's region, even across a newer mark. Share immutable regions
between calls, but isolate bindings and outcomes. Summarize all reachable
success returns in one call frame. Require the same region on every path.
Keep length and nonempty evidence only when all paths agree. Reject cycles,
unknown effects and releases inside helpers. Check deferred releases in the
caller after resolving the returned view.
The standard library's whole-file read supplies allocated bytes through its explicit
allocator, including an empty result for an empty file.
Follow an allocator returned directly from a known arena or copied from
another proven allocator argument.
Track explicitly initialized fields of local records without default values.
Follow record copies by value. An unsupported field write ends the proof.

A reset ends only the suffix after its mark. A clear or destroy ends every
live region. Check deferred releases in reverse order after evaluating the
return expressions. Cite the allocation and the first operation that ended
its region. Report storage accesses and returns that carry the stale view.
A successful zero-size allocation has no storage. Require evidence of
nonempty storage before reporting a returned view.
Two plain reads of the same checked local binding give an empty subslice,
even if the bound is unknown. Exclude reference bindings and static locals.
Do not treat matching expressions as equal bounds.

At an `if` join, retain a release only if every arm that reaches the use ends the same region.
If the release sites differ, cite one example. A returning arm contributes no facts to the continuation.
Run deferred releases at the end of their scope, before joining the arms.
Stop following a branch after eight nested levels. Share the statement budget across the arms.

Follow at most 128 statements per proof and 128 expression
nodes per statement. Analyze at most four nested helper calls and 128 helper
statements per procedure. Map positional and named arguments to checked helper
parameters. For omitted arguments, accept only boolean, integer, string and
nil literals as defaults. Analyze each helper in a separate state and accept
a limited set of success and failure returns. If a failure path has unknown effects,
require a caller guard that exits on failure. Discard the proof at uncertain control
flow, mutable aliases or calls with unknown effects on the continuation.
A mark on a parameter says nothing about earlier allocations. Do not equate
distinct pointer parameters or infer the allocator from the implicit context.
See the [initial fixed-arena design](../infrastructure/program_properties.md#6-arena-diagnostics-ordering-not-addresses).

## Shared edit checks

`std:devenv/edits` owns byte ranges, replacement validation, canonical ordering,
deduplication and conflict detection. Accept unsorted edits from producers.
For ordered LPF input, verify order and stream unique edits without sorting again.
Check source length and UTF-8 boundaries through a source view. Plume can query
a segmented revision without flattening it. Compare each replacement against
the original range to remove no-ops. Reject overflow before computing final sizes.

Keep nested simplification passes and the fixed-point check in migration.
Keep file eligibility and joint semantic checks in Formula. Keep wire limits,
handles and pool offsets in LPF. Keep revision locks, preview limits, byte-to-position
conversion and grouped undo in Plume. No layer can silently drop a conflicting target.

## Acceptance cases

- Load a pack with only refactorings. Disable every warning. List and resolve a
  selection without producing a diagnostic. Reject duplicate owners across both lists.
- List two nested matches with the same action ID. Invalidate one. A stale handle
  must never resolve to the other match.
- Resolve one occurrence across three open documents. Change the third revision
  before commit. Apply nothing. Without workspace support, never call the producer.
- Compare immediate and deferred plans for the same edit. Check duplicate insertions,
  conflicting insertions and split UTF-8 characters on contiguous and segmented text.
- Round-trip absence, an explicit empty string and a default through CLI and LPF.
  Reject unknown scopes before invoking a callback.
- Measure listing and resolution separately as trigger counts grow. Resolution
  must not rescan the entire tree for every registered refactoring.

## Shared parameters and host responsibilities

`std:devenv/actions` owns the parameter schema and checks common to CLI and LPF.
Use `Optional`, `Required` or `Default(value)` for each parameter. Reject a missing
required value. Only a missing argument selects its default. Use stable IDs for
fields and choices. Labels are display text. A declared default
and an explicit empty string are distinct from an absent argument. Check the schema
once at registration. Validate supplied values before invoking a producer. Use bounded
borrowed slices: a small form needs neither a map nor an allocation per resolution.
The host collects text, identifiers, choices and booleans. The provider checks language
syntax, scope and collisions against the same snapshot. Return errors by field ID.
No callback can wait for UI input. A CLI invocation without required inputs fails.

The provider proposes edits. The host owns the preview, document locks and undo.
Stage edits against all original versions and check the virtual result. Commit one
undo group only after every version still matches. Reject the entire plan on conflict.
An editor without workspace transactions must decline multi-document actions.
For disk writes, recovery requires a journal. Renaming each file separately does not
give readers an atomic workspace snapshot.

Bind editor trust to the canonical root, compiler identity and a verified digest of
executable inputs. Check before discovery evaluates project code, including build
programs and compile-time execution. Run only the authorized snapshot. On revocation,
stop the provider and discard pending handles. Built-in analysis is safe in an
untrusted project only if the host also prevents other project code from running.
