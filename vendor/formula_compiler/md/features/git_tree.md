# Git commit and tree readers

A null object name denotes absence in Git. It cannot identify a tree or a child.

The caller supplies immutable Git object contents, without the object header.
Only the first commit line identifies the root. A message or a later header
cannot replace it. The reader decodes SHA-1 identifiers without resolving them.

A cursor borrows one tree. Each step returns a borrowed byte name and copies
the digest. Only a clean end confirms the whole tree. A fault leaves the cursor
at the offending entry. Names are single components, not host paths. Reject
empty names, dot components and Git's reserved .git name. Keep non-UTF-8 bytes.

Git compares a directory as if its name ended in a slash. A file named a and
a directory named a can therefore have a.c between them. For each non-directory,
look ahead only through extensions of that name whose next byte sorts before
a slash. Remember the earliest duplicate position so the caller still receives
the valid prefix. This trades repeated reads of nested prefixes for constant
space without a sibling table or an allocator. Adjacent comparisons reject
all other order faults. No step interprets a link or chooses where to store data.
