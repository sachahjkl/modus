# Copying ZIP members

An application that rewrites an archive can copy untouched ZIP32 members without decoding or encoding them.
It preserves the local record and compressed bytes, and changes only the local offset in the central record.
Local and central extra fields can differ. The writer emits a new end record with an optional archive comment.

The strict index records each member's central range and identity at open time. Copy uses that range and checks
the member again on the same input handle it uses to copy. It does not scan other members or hold the payload.
The source must remain unchanged from indexing through copying. ZIP64 fields, encryption and data descriptors
are outside this path. Failures stop the writer, so a partially written temporary file cannot be finalized.

An application that rewrites the whole archive also calls a separate structural check once, even if it
replaces every member. A copy can read a carried archive; a rewrite must refuse any bytes outside member
records, the central directory and the end record. Otherwise a rewrite can silently discard program bytes,
padding or a record it does not understand. The check walks all local records in physical order and requires
adjacent ranges starting at byte zero. The order of the central records does not constrain the layout.

Neither operation verifies payload CRCs. The caller verifies the finished temporary archive with bounded reads
before replacing the original atomically. The caller controls source identity for the whole transaction.
Checking bytes on a reopened path neither pins that file across calls nor detects all concurrent changes.
