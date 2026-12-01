type: Fixed

**The heap of the thin libc checks its free list.** A free block keeps the link to the next one in its payload: a link that a program overwrote after a release no longer leads the heap out of its blocks. The allocation or the release is refused, and the check of the heap reports the list as damaged.
