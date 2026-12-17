# Local test results

The host runs a pinned Formula tool. The tool checks out the commit and the toolkit into disposable
clones. Only the worker sees writable source files. A separate mount and process namespace excludes
the signing key, the agent socket, user configuration and the network. The signer waits for exit,
checks every expected suite total and signs the result itself. It never accepts a supplied log.

The test runner reports counts, not a list of test names. A passing count alone cannot identify a
suite. Bind the ordered totals to a versioned profile, repository, commit, tree, lock file and toolkit
commit. The tree fixes the suite sources. The host and the test harness are trusted: a signature
cannot establish that a malicious harness really ran the tests. Do not sign unreviewed contributions.

Store the Cosign bundle and in-toto statement in a Git note outside the tested tree. Use one ref
per commit to avoid races between releases. A rerun for the same commit can replace that note.
Verification reads the authorized public key from repository settings, not the note. Require a
recent Linux result for publication. Keep the Windows build and launcher check independent.
The key identifies a local signing account. No public transparency log receives private test data.
