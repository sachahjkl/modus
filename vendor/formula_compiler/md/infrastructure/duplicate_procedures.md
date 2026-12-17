# Duplicate procedures

A copy can cross a module or repository boundary. All roots in one invocation share the parser and body index used by `check`.
Only `check` knows which helper names belong to this repository.

`std:lang/duplicates` owns no files or arenas. The caller chooses scan order and keeps an index allocator across files.
The index copies names and paths so a caller can release each source immediately after processing its findings.
Per-file scratch holds the parse and findings. Reuse its token locations for repository rules instead of parsing twice.

Compare token text, not formatting. Ignore bodies shorter than 32 tokens to avoid reporting small wrappers.
For a single return, include the signature except the name. The same expression can implement different precisions.

Sort paths before indexing. The first occurrence is then stable across directory and argument order.
Clean absolute paths let overlapping roots share one occurrence. A folder read error must not turn a partial scan into success.
Exclude dependency and output trees because their owners regenerate or replace them.
