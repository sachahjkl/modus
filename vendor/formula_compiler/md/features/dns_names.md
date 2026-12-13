# Compressed DNS names

A packet can use one pointer per owner. Even a 512-byte UDP response
can contain a valid chain of more than sixteen pointers. A fixed jump
count rejects such answers.

RFC 1035 section 4.1.4 replaces a suffix with a pointer to a prior
occurrence. Each referenced suffix must end before the current segment
starts. Move the exclusive end to the old start on each jump. The
available range strictly shrinks, so a cycle cannot pass. A pointer
back into a label of its own segment also fails.

Decoding and skipping use the same walk. Both return the position
after the first pointer and limit the expanded wire name to 255 bytes,
including the root. Only the decoder writes presentation bytes.

The wire decoder sees one name at an arbitrary offset. Only a caller
that reads the record layout can check that each target was a label
boundary in a previous name. An in-segment pointer is a loop. A forward
pointer violates the order even when its destination has no pointer.
