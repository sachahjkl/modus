# Field metadata

The descriptor owns the order of struct fields and procedure parameters. A validator carries one field through filtering, note lookup and error reporting. It never has to recover the original index.

The interpreter attaches the place of the identifier and the typed values of its notes to that field. An unnamed or synthetic field has an empty place. The first matching note wins. A zero-sized marker needs only its type identity.

Runtime descriptors keep the note identities. They omit the values and places so a runtime lookup alone never embeds source paths or annotation payloads. A generator can still return a selected value from `#run`.

The fields migration follows the compiler import in the source file. It replaces tokens so that argument evaluation order and comments survive. It assumes valid field indices. The old host returned zero values for missing fields, but a slice access checks its bounds. Review sentinel probes manually. A boolean note test also needs review: `field_note` returns a pair, and only the caller knows where to bind its second result.
