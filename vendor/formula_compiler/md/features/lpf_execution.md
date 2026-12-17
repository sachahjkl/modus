# LPF execution policy

The default provider checks editor buffers and their imports without running
project code. The policy belongs to each checker program. The normal compiler
commands and action workers can check with their own policy.

The execution boundary applies to the whole graph. A collection name or a pin
does not grant trust. The checker folds static expressions and can keep the
type of a result without computing its value. It skips top-level runs, which
include build programs. It does not interpret calls or run specialization
blocks. When a declaration needs a computed value or generated source, the
checker can report that it cannot resolve the declaration.

Source `#load` directives cannot read files in this mode. This prevents a
project from reading arbitrary data or blocking the check on a special file.
The loader still reads source imports and project configuration.

Built-in rule packs ship with the compiler and can inspect the resulting
checked syntax. Project rule callbacks are native code, so the default provider
does not register them.

## Grant for native packs

The host asks `formula lpf --inspect-project ROOT` for one JSON object. It contains
the canonical `root`, ordered canonical `packs`, the `compiler` digest and a
`fingerprint` that binds the root, compiler, host and executable input closure.
The `inputs` array lists absolute paths to watch, including external dependencies,
module directories and optional files that do not yet exist. On a change, inspect
again. If the fingerprint differs, revoke the grant before issuing another request.
Use the same BLAKE3 spelling as pins. Inspection never calls project code.
Labels and severity settings do not grant permission to execute a callback.

The host passes `--project-root ROOT --approval FINGERPRINT` together. Reconstruct
the input snapshot before running anything. Reject incomplete inputs or a mismatch.
Check the bytes the compiler actually consumes. Do not trust a cached driver by path.
Launch the driver from private storage. Scope the process to one canonical project.
A grant covers native packs only. Keep document execution disabled in both modes.
On revocation, the host discards outstanding requests and stops the entire process
group before reopening documents in the default provider.
The host uses a dedicated process group on Linux and a Job Object on Windows.
Stopping an approved provider consumes its grant, even if the group leader has
already exited. The supervisor never restarts an approved provider automatically.
