# Git protocol v2 over smart HTTP

The caller handles HTTP, including the Git-Protocol: version=2 header. The codec operates on complete bodies so freestanding clients need no host transport. Discovery requires ls-refs, fetch with shallow support and SHA-1. GitHub prefixes the v2 advertisement with the upload-pack service line and a flush. Accept that exact framing only when a v2 version line follows.

Request symrefs and peeled tags together. Borrow names and identifiers from the response so the existing Advertisement resolvers need no second copy. Request one commit at depth one, without haves, thin packs or sideband-all. Only shallow-info can precede packfile for that request. Discard progress and refuse the entire reply on a remote error. The pack reader owns object and checksum checks.

The caller sets each body budget before transport and passes it to the parser. Validate framing before allocating exact result storage. This avoids growth copies in arenas and keeps a truncated response from consuming result memory.

For one branch, send one ref-prefix. The server can return more names, so resolve the exact name locally. Reject null object identifiers. Check [symbolic references](git_v2_refs.md) before returning the sorted result.
