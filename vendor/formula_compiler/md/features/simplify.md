# Simplifying checked source

Obsolete syntax needs a token pass because the parser no longer accepts it.
Current syntax needs the opposite: the spelling alone cannot distinguish
an array argument from a slice, a named argument from a field, or an exact
array overload from a slice overload. Keep this pass opt-in as
`formula migrate --rule simplify`. Its inputs are buildable module roots.
Check the selected target, collections and configuration, not inactive branches.

Use the checked program to identify candidates. Keep the original token gaps.
Skip rewrites that can change the selected procedure, an explicit width,
the length of a padded array, a field's meaning, or the order of effects.
An ordinary loop can become a computed array only when it initializes a
fresh result exactly once per index without reading that result.

Restrict edits to original files selected by the source walk under each root.
Use source overrides to check the proposed changes together before writing.
Only write a stable result. A second invocation must find no edits.
Do not run the formatter: unrelated whitespace belongs to the author.
