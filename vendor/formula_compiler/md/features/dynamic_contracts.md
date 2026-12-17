# Dynamic callback contracts

The checker knows the effects of a procedure, but a callback value can select a different procedure on each call.
Check blocking and active-state requirements at the selected procedure's entry, before its body.
A wrapper inherits those effects from its direct callees.
This keeps the callback's name and declaration in the trap report after inlining.
An address table at each indirect call would keep unused procedures alive and grow with the number of possible targets.

An omitted argument runs its default expression in the caller, even when the procedure is declared in another file.
Use the checked call signature to find omitted arguments. A supplied value suppresses its default.
An expansion already binds its omitted arguments to expressions in the expansion file.
Report a contract violation at the call that omitted the argument. Use the declaration file to resolve calls inside the default.
Visit each default once per omission site, so recursive defaults and repeated paths do not grow the walk.
The blocking query uses the same default expressions and shows their source locations as evidence.

The incoming [context](context.md) carries two bits. A blocking callback fails inside a nonblocking scope.
A callback that requires active state fails outside an active scope. Both checks run in debug and release.
The scope starts after the entry checks. A nested scope adds its bits to those of the caller.

Reserve two bytes after `thread_index`, inside the gap before `user_ptr`. The default record starts at zero.
An active or nonblocking procedure pushes a private copy through the [context lowering](../infrastructure/ir_context.md).
The usual restore runs after user defers on each return. No call writes the shared default record.
Replacing the context inherits the current bits, even when the new record comes from a saved context or the defaults.
A first push from a procedure without a context starts with neither bit.

Two passes need information that the source alone cannot supply. Reachability keeps `trap_failed` for entry checks.
Otherwise a program with no other reported trap stops without a diagnostic.
Inlining copies `sets_context` to the caller. Otherwise the optimizer can reuse the context address from before a push
and lose the outer scope when a second scope starts.

The checks cover Formula procedures with a context. An external entry without a context starts a separate call chain.
An unannotated operation that blocks outside Formula needs an annotated Formula wrapper.

A nonblocking procedure cannot reach an unresolved callback across a contextless call.
This includes a contextless procedure that creates a new context before invoking the callback.
A Formula callback rejects entry inside a nonblocking scope if it directly invokes an unresolved
contextless callback or enters an unsafe contextless callee. A call to a contextual procedure
preserves the scope, so that procedure can perform the check at the boundary.
Static checking still follows the entire path from a declared nonblocking root.
This rejects a missing proof of nonblocking behavior. It does not identify a blocking implementation.
A static closure adapter checks before forwarding to a contextless procedure that blocks or reaches an unresolved callback.
Reject conversions that add or remove a procedure's implicit context without an adapter.
The check also compares callable types in corresponding parameters and results.
A converted outer procedure does not adapt the callback values that pass through it.
Forwarding multiple results preserves their types. Destructure the results to adapt a callback separately.
Use a contextless slot when every caller needs only that interface, as for the checker's timing clock.
These checks use the declared types on both sides of a conversion.
Opaque values from foreign dispatch, raw pointers and untyped storage carry no proof about the target's convention or effects.
A raw conversion from such a value does not establish that the target honors the declared convention.
The assertion hook calls in the synthetic `trap_failed` and `bounds_failed` reporters are exempt.
If an entry check fails, the hook must run without triggering the same check again.
Other calls in these reporters still participate in effect checking.
