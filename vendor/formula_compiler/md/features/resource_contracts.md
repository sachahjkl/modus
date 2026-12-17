# Resource contracts

A library declares the lifetime rule. The caller sees the error at the operation that breaks it and a note on the declaration.
Resolve contracts through checked symbols and types. Names such as `destroy`, `temp` and `clone` carry no meaning.

A local initialized with a fresh `@(unique)` struct owns the value. Copying an existing value creates two owners.
Pass its address to borrow it. A direct `@(release)` call on that address ends ownership.
An unconditional deferred release reserves cleanup but permits borrows until scope exit.
Returning the owner transfers it only if cleanup has not been reserved.

An `@(acquire)` procedure writes an owner through an address. Both acquisition and release apply to
each direct address of a unique local, independent of argument order. Other pointer arguments are borrows.
The caller can reuse a released slot. Acquiring into a live or reserved slot loses the old resource.

For a boolean acquisition, the true edge owns the result and the false edge does not. Track the test
of the call or its local result, including negation. An unchecked result still needs cleanup because the
call can succeed. Reassigning the result removes its connection to the acquisition.

Writing a field of an empty unique local starts manual construction. A partial record can represent
test data with no allocation. Permit one release, but require cleanup only after a whole value or
an explicit acquisition. After release, comparing a direct field with nil can check that cleanup
cleared the pointer. This comparison neither dereferences the pointer nor borrows the owner.

The registration block owns a deferred release, even when the call is inside a deferred block.
Join the paths inside that block before crediting cleanup. A conditional release cannot cover an
unconditional acquisition. An error-only defer does not discharge normal exits.

A return needs cleanup for all live owners. Fallthrough needs cleanup for the owners that leave the block.
Check each branch from the same incoming state. Only paths that reach the join contribute to later obligations.
A release on one path cannot discharge the obligation on another.
An expression block owns its local obligations. Check the last expression before cleanup and remember
the origin of temporary text before dropping local bindings. Conditional arms start from the same
incoming owners. A release in one arm is not a second release in the other.

A direct `@(temporary)` call supplies the origin for temporary text. Track that origin through local bindings.
Reject it in a literal or field write of a `@(retained)` struct. An unmarked producer promises an independent result.
This lets a library clone into the owner's allocator without teaching the checker its API.

Each loop contributes the incoming state and one pass through its body. The check does not model back edges or labeled jumps.
This is a local check. It does not infer effects through pointer aliases, indirect calls or unmarked wrappers.
