# Fixed arrays as commit scratch

`commit using scratch` borrows a named fixed array variable for the same staging as `commit using scratch[:]`.
The array stays in its original storage. Its declared length is the scratch capacity.

The checker requires writable storage and the exact element type of the slice destinations.
An array field has the same storage as in an ordinary call. Reuse the writable storage check. Slice explicitly to choose a shorter range.

Lower the array to its base address and length. Use the same capacity and overlap checks as for explicit slices.
The same lowering runs for `#run` and native code.
