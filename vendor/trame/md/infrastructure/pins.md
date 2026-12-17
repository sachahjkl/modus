# Application pins

A Git checkout builds from the submodule. A Nix tarball has no submodule. Both paths must select the same release.
Resolve the local release tag once. Take Formula from that commit, since the current toolkit can use a newer compiler.

The compiler update precedes the toolkit release. Resolve the exact Formula commit with Nix in an isolated
Trame clone. Commit the lock in that clone because the starter exports HEAD. Test the tool with the selected
compiler before staging the two flake files in the original checkout.
The release tag then supplies the compiler revision to every application. A moving branch cannot represent this boundary.

Nix assigns node identifiers across the entire graph, so an input name does not identify a node.
Start at the lock's declared root and follow its input edges. Resolve follows paths from that same root.
Use Trame's Formula input only when the root has no Formula input. A broken direct edge does not authorize inheritance.

Let Nix resolve the input in a disposable application clone. Hand editing the lock can retain the wrong content hash.
Use a path input for the clone. Socle requests Git submodules, but the lock needs only the flake files.
Compare a second pass with the whole staged patch, including the gitlink. Only that exact patch counts as already applied.
Recheck the application commit, index, working tree and tag before writing. Git can check and stage all three paths together.
An initialized submodule has its own checkout. Never force it over local edits.
If the checkout fails before moving HEAD, reverse only the exact patch that we staged.
Git must also match both working files to the index. Leave a concurrent writer's changes for inspection.

## Consumer batch

The batch takes an explicit release tag. Use the same sibling list as the offline suite unless the caller names
specific checkouts. The tag is the only source of the target
Formula revision. Snapshot each application HEAD before planning. Local index changes and working files do not
enter the batch. Keep the existing scope of pin migration: a Trame gitlink and Nix inputs.

An application with a direct Formula URL updates it with Trame. A root follows edge or an inherited Formula input
keeps its topology. Nix must resolve that graph to the release compiler or the plan fails.

Run the downstream tool build and tests from each migrated clone's locked Nix shell. Its checked-out Trame and
its Nix locks must match the release before and after each check. Strip display and compiler overrides.
The batch must still match its original tag and source commits after the last check.

Preview discards the clones. Preparation retains a single directory of staged clones under Trame's build folder.
Publish that directory with one no-replace rename after every check passes. The clones have independent Git objects,
so a prepared change does not depend on the source checkout or share its index.
