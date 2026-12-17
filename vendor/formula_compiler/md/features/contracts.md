# Declaration contracts

The checker uses the resolved declaration after body checking. Matching names or import paths fails for aliases,
overloads and unrelated procedures with the same spelling. A diagnostic points at the use. Its note names the
declaration and carries its source location.

The standard library spells a contract as `@(contract = "blocking")`. The bootstrap compiler parses
keyed attributes before it can build the checker that understands them. A bare name such as
`@(blocking)` in application code makes earlier compilers reject the unknown note.

An `@(scoped)` procedure starts a lexical scope. Its call must be the whole condition of a positive
`if` with a block. Negation moves the children outside that block. Short-circuit operators introduce
another exit before the body. The attribute restricts callers; `#expand` and `defer` still implement cleanup.

Contracts belong to declarations, not structural procedure types. An indirect call loses the declaration at
the call site. Runtime checks need the selected procedure and its effects. A procedure that supplies active
state is a boundary for callers, not evidence that every procedure has that state.

Blocking describes whether a synchronous call can wait for external progress.
A wait can park the calling thread or spin until another actor changes state.
A procedure can declare this effect without an implicit context. Direct calls
propagate the effect across a `contextless` procedure without changing its ABI.
An indirect call to that procedure has no runtime entry check without a context.
The contracts that set or require runtime state still need a context.

Declare blocking where an implementation introduces a wait, including
synchronous filesystem and process operations. Let direct callers inherit it.
Do not declare it on a stub or a probe that cannot wait for progress.

The compiler also calls the host directly. Mark the native file, directory,
publication and process boundaries in the checker and commands. An output
descriptor can point to a full pipe. Treat a diagnostic write as a possible wait.
Keep wrappers unmarked when their callees already carry the contract.

Workspaces driven by `workspace_begin` and `message_next` must check contracts on the final bodies.
A replacement can introduce or remove a blocking call.
Wait until the last wave has resolved waiting declarations. Check contracts before context closure so callback entry checks
see the same effects as in a direct build. Skip contract checks on an invalid program, as the direct checker does.
