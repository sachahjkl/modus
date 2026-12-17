# Procedure effects

The checker uses the procedure selected by type checking. Names cannot distinguish a
filesystem operation from a path helper in another module. The context call graph
also omits calls inside `push_context`. Replacing the implicit context neither
permits blocking nor supplies active state.

Propagate each effect from its declaration back to callers. Keep the declaration
as evidence for the note. A recursive group needs no special case: a procedure
acquires each effect at most once. An `@(active)` procedure supplies state to its
callees but still exposes blocking work to its callers.

An unannotated helper can run under an active caller. Check the requirement where
execution starts. A `@(nonblocking)` callback is also an entry point. It needs
`@(active)` to supply state, and it must never reach blocking work. Report the
call that crosses the boundary, even when the declaration is several calls away.
The runtime needs the same inferred effects for indirect calls.

Blocking alone has no observer. Validate declarations but skip the graph in
that case, since importing `std:os` already brings in blocking procedures.
A procedure cannot both forbid and declare blocking. Supplying active state
and requiring the caller to supply it are mutually exclusive contracts.

For a closed executable with only nonblocking observers, start discovery at every
checked nonblocking procedure. Visit each concrete callee once with the same walk
as the full graph, including generated calls and omitted arguments. A successful
walk proves that every call that can observe the nonblocking bit has a known body.
Run propagation in the full graph's symbol and call order to keep diagnostic evidence stable.

An unresolved callback can carry the scope beyond the known callees.
Use the full graph in that case, or when a reachable call can transfer control through
foreign code, assembly, an opaque intrinsic, or a body that the checker cannot walk.
This keeps the guards on callbacks and their wrappers elsewhere in the program.
Startup and external contextless entry start a separate scope. The backend can
call the prelude failure reporters with the current scope, so walk them too.
The reporters' contextless hook does not receive the scope.

Keep `trap_failed` for an entry guard only where lowering emits that guard.
A contextless procedure can carry inferred effects without checking them itself.
Its static adapter checks them if the adapter receives a context. Otherwise,
full discovery in a workspace can add an unused reporter to a Windows image
that closed discovery omits from the same executable.

Objects, modules, and workspace images can expose procedures to callers outside the
checked executable. Keep full graph discovery for those images, and whenever
a procedure requires active state or forbids allocation. Supplying active state
does not add an observer.

A guard makes its procedure use the context. Keep the full graph when a
`#pure` procedure exists, even if nothing calls it. Context closure uses the
inferred effects to reject that procedure and to choose its diagnostic location.
Calls without a context already check the callee's ABI before context closure.
An effect guard can only add a context use to a procedure whose ABI has one.
Keep the full graph for stack budgets, vectorization assertions and optimization
reports. They observe the lowered code, which includes the guards.

`#no_alloc` is a static boundary. Mark allocation primitives with
`#allocates`, including arena paths that never call an allocator callback.
Propagate possible allocation along the same reverse edges as blocking.
An unresolved procedure or closure call has no proof of allocation freedom.
Treat it as a call to one unknown allocating target. A resolved constant
instead uses its actual procedure. Neither allocation flag needs a context
or a runtime check.

The same walk follows a checked procedure constant through local copies and closure adapters.
Both explicit cast forms retain the known target of a checked static closure adapter.
Raw conversions do not establish a known target.
Comparing a local to nil, copying it in a grouped declaration and capturing it by value
do not invalidate its storage. A write, address escape or reference capture does.
A field brought into scope by `using` has the same unknown target as an explicit record selector.
Both forms evaluate the defaults of the field signature. An omitted argument can have a known effect even when the target is unknown.
Boxing a local into `any` can expose its address. Treat a direct lvalue box as an address escape.
On Linux and Windows, allocating pages, reserving virtual address space, and committing a
reservation have an allocation effect. Mark primitives so direct calls and wrappers report
the same effect. Linux uses `mprotect` to commit reserved pages, so mark the commit operation
at that boundary. The same system call also removes access during decommit.
Releasing or decommitting a region has no allocation effect of its own.
On Linux, virtual memory release and decommit still go through mutable syscall slots.
The checker cannot prove those indirect calls allocation-free. The page allocator's
`memory_free` uses the kernel directly and has no such restriction.
The allocation effect does not imply a blocking operation.
Only unresolved calls that can lose the current nonblocking scope need an extra dynamic guard.
See [dynamic callback contracts](dynamic_contracts.md) for the boundary and its limits.
