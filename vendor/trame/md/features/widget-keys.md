# Widget keys

A parent key seeds each child. Continuing the same byte hash through two labels made `ab/c` and `a/bc`
identical. The duplicate repair in `build_box` then assigned state to whichever path appeared first.
Swapping the rows could move focus to another record.

Encode a type tag and the byte length of each text segment before its bytes. Numbers have a separate tag
and a fixed width. A separator alone fails when an ID contains that separator. Only the ID after `###`
participates. A translation must not change its length prefix. The key is local to the running interface.
Use text IDs for stored preferences.

Designer layers have persistent node numbers. A row index changes when the user reorders layers.
Append the record number to the named row key. Keep zero valid. A separate numeric tag for anonymous
positions prevents even a large record number from colliding with an unnamed child of a named box.
The inspector's readable name is not the hash input. The application owns the edit buffer for each record.

Keep the first claimant's source location only when layout warnings are enabled. Report the first and
second locations before salting the duplicate. Later probes for the same ID do not describe new conflicts.
Pass the caller through button variants so the report points to the application. Keep diagnostics in memory.
