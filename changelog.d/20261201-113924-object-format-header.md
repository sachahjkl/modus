type: Changed

**Stored objects name their format.** Principal files, TPM records and pins, collector segments, plans, recipes, realisations, lexicon objects, assistant conversations, pictures of paint, line histories, input and replay histories and the other binary objects start with the 12-byte format header. An object of another version is refused with a sentence that names both versions, and none is migrated: the objects of an earlier build are made again.
