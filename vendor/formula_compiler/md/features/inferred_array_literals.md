# Inferred array literals

Both `T.[...]` and `[a, b]` can infer a fixed length. The length belongs to the
literal, so a type declaration needs an explicit bound. Keep the inferred
array node for element checking and for the length of keyed literals.

Reject the old question mark in the type parser, before it creates a node.
The seed reads the same sources and must reject the same spelling.
Keep the old token pattern in the migrator: it must work even when the
source no longer parses. Validate the replacement element type separately.
