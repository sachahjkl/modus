# Sources over HTTPS

A lexicon takes its declaration inputs from the hosts that exist today: GitHub, any git host, any HTTPS server, the release files of a repository. It needs no host of modus, no mirror and no account. The principal writes a source value in Lex, `lexicons.update` resolves it over HTTPS, and the fetcher downloads the pinned state and checks it by its hash. The certificates of the hosts are checked against a trust store that the plan of the principal names.

The terms Trust store, Trust root, Certificate path and Host name grant are in [`docs/glossary/network.md`](../../../docs/glossary/network.md); Source module, Pin, Fetcher, Declaration input and Catalog declaration are in [`docs/glossary/code.md`](../../../docs/glossary/code.md).

## Purpose

A principal wants to take the source of a lexicon from `https://github.com/odin-lang/Odin` at a git tag, or a release file of a lexicon, with one line of Lex and one command. The bytes must be the same on each machine and on each day, and the evaluation of the declaration must stay pure. The protocols (DNS, TCP, TLS, HTTP, the smart HTTP of git) must not appear in the text of the principal.

## Constraints

- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "20. No ambient access: the other holes to close", row 3: "No network at start. A grant names the hosts or the ports. Name resolution is a part of the grant".
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "5. Kernel off the data path": the network stack is a library in the process that uses the network.
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "11. Reproducible system": an input is named by the hash of its content.
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "22. General mechanisms, and a plain expression for each frequent task".
- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "25. Take the gold, leave the debt": take proven code before writing it.
- [declarations.md](declarations.md): the evaluation in mode `declaration` has no effect and reads no network; a source module fills the contract of a resolver and a fetch recipe; `pins.lex` holds the resolution.
- [recipes.md](recipes.md), "The fetcher": the one builder with the network, with the hash of its output given in advance.
- [objects_by_hash.md](objects_by_hash.md): an object that is not code is read through the storage service, from a tree that the process was granted.

## The request against the properties

The request asked for primitives of Lex that talk to GitHub and do the downloads. Three parts of it contradict the design, and this file keeps the nearest form of each.

1. **A download during the evaluation.** It contradicts [declarations.md](declarations.md), "The resolution of a name during an evaluation" in the refused forms, and property 20, row 3. The output of an evaluation would then depend on the network and on the day, and the sandboxed evaluation process would hold a network that no principal granted for one host. The nearest form: a source is a value with no effect, `lexicons.update` resolves it with a grant for its hosts only, and the fetcher downloads by the pin.
2. **`github(...)` as a word of the grammar.** Each new host or format would change the grammar, and the language would name one company. The first form of this design made each source a function of a module of the catalog declaration; a catalog is now an input, so the source functions `github`, `git` and `archive` are names of the evaluation, with no form of grammar ([lexicon_inputs.md](lexicon_inputs.md), "The decisions against the designs").
3. **A module that provides the trust store.** A module is code. The trust roots are data that a principal changes with no change of code, so the trust store is an object by its hash ([objects_by_hash.md](objects_by_hash.md)), which the catalog declaration names and the plan selects.

## The chosen form

### What the principal writes

```
inputs = {
  odin    = catalog.github.source(repository = "odin-lang/Odin", tag = "dev-2026-11"),
  tool    = catalog.git.source(address = "https://codeberg.org/someone/tool", branch = "main"),
  fonts   = catalog.github.release(repository = "someone/fonts", tag = "v3.1", file = "fonts-3.1.tar.gz"),
  library = catalog.archive.source(address = "https://example.org/library-1.2.tar.gz"),
}
```

Then `lexicons.update(kernel)` writes `pins.lex`, and `recipes.build(kernel)` fetches the pinned trees.

What changes: the source functions are names of the evaluation, not functions of the catalog, because a lexicon declares its catalog as an input: `catalog.github.source(repository = …)` becomes `github("owner/repository", …)`, `catalog.git.source` becomes `git(…)`, `catalog.archive.source` becomes `archive(…)` and `catalog.github.release` becomes `github_release(…)`, each with `signed_by` for a signed input ([lexicon_inputs.md](lexicon_inputs.md), "An input names where it comes from").

- **`catalog.github.source(repository, …)`** is the git source at `https://github.com/<repository>`. It takes exactly one of four named references: `branch`, `tag`, `commit` (40 hexadecimal digits, which the resolver checks that the host has) and `newest_tag` (a version pattern such as `"v{version}"`). One argument for each kind replaces one `reference` text: the reader sees whether the input moves, and no name is both a branch and a tag ([../infrastructure/host_pins.md](../infrastructure/host_pins.md), "What the repository declares").
- **`catalog.git.source(address, branch)`** is any git host that serves the smart HTTP protocol of git, version 2: GitLab, Codeberg, Gitea, Forgejo, a self-hosted cgit with `git http-backend`. No module for each host: they all speak one protocol.
- **`github_release(repository, tag, file, provenance)`** names a release archive at `https://github.com/<repository>/releases/download/<tag>/<file>`. Keep the constructor and its arguments so the reader can distinguish a release from an arbitrary archive. Derive the address only when Lex forces the call. The loaded declaration owns that address, and the reader checks it against the arguments before an update.

  Use the GitHub repository rules and a Git tag. Encode the entire tag as one path segment, including any slash. The file names one asset, never a path. Encode UTF-8 bytes outside the unreserved set, including literal percent signs. The archive pin keeps the initial address and both hashes. A redirect target can expire and cannot identify the release.
- **`catalog.archive.source(address)`** is an archive at an HTTPS address. The format comes from the first bytes of the file, never from its name: a tar file, and a tar file compressed with gzip, first; zip and zstd when a source needs them. A file in any other format is refused with a sentence that names its first bytes.

A source value is a record with no effect: forcing it in mode `declaration` reads nothing. Lex has no word for HTTP, TLS, QUIC or DNS: the source module chooses the protocol, and the principal names only the place and the reference.

### The three steps

| Step | Runs in | Network | Gives |
|---|---|---|---|
| Evaluation | the evaluation process | none | the source records and the pins of `pins.lex` |
| Resolve | the resolver of the source module, started by `lexicons` at `lexicons.update` | a host name grant for the hosts of the source | the identity in the format (a commit, the hash of the bytes of an archive) and the tree hash, written in `pins.lex` |
| Fetch | the fetcher, started by `recipes` | a host name grant for the hosts of the source, only when no source of the substitution policy has the tree | the modus tree, refused when its hash is not the hash of the pin |

The resolver and the fetcher of one source share their code in the source module. The resolve also writes the tree that it read into the store of `recipes`, so the first build after an update reads no network again.

### Connection identity

A role can move during a request. Disconnect by the process handle that
Connect gave this caller. A second lookup of the role can select another
process. Check the resolver result schema before calling a replacement:
the byte count alone cannot distinguish the two hashes in reversed order.

### Resolution and pinned reuse

For a Git branch, the evaluator checks the identity of the source constructor
before serialization. A record with the same fields cannot request a resolve.
Lexicons expands a GitHub repository to its HTTPS address. It copies that
address and the reference kind and name before calling the resolver.
Only a repository root and an explicit branch or tag select this operation.
A tag lookup asks for the exact name under refs/tags/. For an annotated
tag, fetch the peeled commit. Reject a result that is not a commit.
A pinned build never looks up the current tag.
Other references keep their meaning and do not select a default branch here.

Before publication, Lexicons reads the declaration again for the same principal.
The address, reference kind and name must still match the declaration and any
existing pin. A tree alone cannot advance it: the verified commit and tree
replace one pin in the same store write. A first pin uses the same write.

Only the active Lexicons holder gets the resolver grant on its connection
to Recipes. Root recomputes the grant when a plan changes either holder.
The grant permits resolution without giving Lexicons general authority
to act for the principal. The console uses its own authority for fetch.

A fresh resolution always asks the source. A pinned request first checks
the receipt and complete tree against both hashes. On a miss the source
must supply exactly those bytes and that tree. A damaged receipt stops
the request. Forgetting a receipt removes this cache root only. Collection
still protects objects shared with another receipt or recipe.

### One archive per process

Root starts a fresh archive_source for each connection, even if the
previous process has not exited. Only the active Recipes role can open
the connection from a boot module. Root encodes that role in the grant
amount and recomputes it when the holder changes. The caller name is
for identification only. A module named recipes has no special right.
The archive_source service has Serve and Network only. It checks the
current grant and a nonzero connection serial for both calls. Check the archive
address against the signed host and port before opening the endpoint.
Only the signed trust store and the system date enter the transport.

For Git, accept a branch or tag for an update and a commit for a build.
Use separate exports for tags at both service boundaries. A branch and
a tag can have the same name. Request the exact namespace and match the
whole name in the reply. For an annotated tag, fetch the peeled object
so the pack check sees a commit rather than a tag object.
The source returns the selected 40-byte lowercase commit followed by
the unmodified PACK on the same loan. Recipes copies both to private
memory before checking the commit, pack and tree. The commit comes from
the named reference only on an update. A build checks the returned name against
its pin before reading the pack. No Git reference becomes a storage name.

Only the active Lexicons role can call recipes.resolve_git for a branch
or recipes.resolve_git_tag for a tag.
A caller of recipes.fetch_git supplies a commit and tree. The result
record keeps the commit as text and the tree as a BLAKE3 hash.
recipes.forget_git drops the exact receipt, not shared objects.
Return the published Pin_Row from lexicons.update so its type and fields
match a later read of lexicons.pins, for both archives and Git.
Reject a repository query before looking up a receipt. A cache hit must
not change which addresses are valid. A declared branch rules out a
tree-only change even if the loaded pin omitted the branch.

Return the authenticated length first. An empty file needs no loan.
Its BLAKE3 hash still has to match. For nonempty bodies, lend just enough
pages for copy_archive. Keep the authenticated body private until the
same connection serial supplies those pages. Losing the role prevents
the copy. Disconnect still ends the process after revocation or before
the first call: cleanup needs no download right. Only Recipes checks the pin and
writes the tree. The network process needs no store.

Even a refused download consumes the attempt. Wait for disconnect so
that process exit cannot race the reply. Use the common answer bound
for an absent caller, a stalled transfer and an abandoned connection.
Give the caller a fresh interval after each step. The recipe service
also bounds each call independently so a stalled source cannot hold
the recipe service lock. If connection setup stops before publication,
root stops the unused source process.

### The isolated archive check

Send a gzip member with chunked HTTP framing. The guest verifies TLS
shutdown before it unpacks the archive. Compare the guest's two hashes
with the compressed bytes and the independent Formula tree encoder on
the host. Neither endpoint shares an unpacked directory with the other.
The guest gives the unpacker an empty, dedicated workspace. Reset it
only after the last use of the borrowed members. A refusal restores the
empty workspace. The release check uses no public service.

Each opt-in refusal check boots a fresh signed image and an isolated
peer. Change one input: the DNS name in the certificate, its validity,
the selected root or the final TLS alert. Keep the guest date page and
the granted name. The guest reports the terminal TLS reason without
knowing which case the host selected. A premature FIN counts only after
the entire chunked body arrived. Reject any archive or success marker,
even if the guest also reported the expected refusal. Wait for the TLS
refusal fact and the guest's own unsuccessful exit before shutdown.
The isolated clock starts at 2027-01-01 UTC, inside the test certificate
period. Public HTTPS still uses the real date.

### The resolve of each source

- **An archive.** One GET. The resolver computes the BLAKE3 hash of the bytes and the tree hash of the unpacked tree. The pin is `{ address, bytes = blake3:…, tree = blake3:… }`. An address names no state that cannot move: the server can change the file. The pin fixes the first state that the resolve saw, and the fetch refuses any other.
- **A git source.** Smart HTTP, version 2 (the "gitprotocol-v2" document of git). `GET <address>/info/refs?service=git-upload-pack` with the header `Git-Protocol: version=2` gives the capabilities. `POST <address>/git-upload-pack` with the command `ls-refs` and `ref-prefix` of the reference gives the commit. The command `fetch` with `want <commit>` and `deepen 1` gives one pack of the commit, its tree and its blobs. The resolver checks the SHA-1 of each object that it reads, walks the tree of the commit, and writes it as a modus tree. The pin is `{ commit = "…", tree = blake3:… }`.
- **A GitHub source** is a git source on `github.com`, with no other host.
- **A GitHub release** is an archive. The address answers with a redirect to `release-assets.githubusercontent.com` or `objects.githubusercontent.com`; the source module names these hosts in its grant. A redirect to a host that the grant does not name is refused with a sentence that names that host.

Why the git protocol for GitHub, and not the REST API of GitHub. The API gives 60 requests in each hour to a client with no token, and has a JSON format of its own. The smart HTTP of git has no such small count for a public repository, is the same protocol on every git host, and gives the exact tree of the commit.

Why not the archive that GitHub makes of a commit (`codeload.github.com`). That archive is not the tree of the commit: `export-ignore` removes files, and `export-subst` writes text into them. `$Format:%(describe)$` changes when a later tag is added, so the tree hash of one commit can change on a later day. A source whose identity moves with no change of the commit is refused.

### Archive members

Keep the directory names in the archive, including a common outer
directory. Strip leading `./` and the trailing slash of a directory.
A root marker names no child. Reject absolute paths, empty components,
dot components inside a path, links, devices and names the store cannot
keep. Count implied and explicit directories against the store's nesting
limit. A file cannot also contain descendants. Refuse duplicate paths
after normalization, including two entries with the same bytes.

Check the complete tar before handing members to a writer. Require both
end blocks and only zero padding after them. Accept one gzip member.
Verify its framing and its
checksum before reading tar. Sort by path components, so a file and its
descendants are adjacent even when a sibling starts with the same bytes.
The member table borrows the uncompressed data. Keep it and joined
names in the caller's arena until the writer finishes. No host paths
or host extraction tools participate in the hash.

Compute the tree hash with the same folder cut as the storage service.
Open implied folders as the path descends. Close them before the next
sibling. The work stack depends on path depth, never on recursion.
The byte hash is checked before decompression. Check the tree hash
before exposing the members of a pinned download.

Prepare the verified members and a rollback journal in the caller's
scratch bytes. The recipes service records only new hashes in the journal.
Replay the same cut to write the verified tree. The writer borrows each
file or encoded node for one call. Children precede their parent. A
refusal stops the walk, so the writer never receives a parent that refers
to a refused child. Keep the input immutable until the walk ends.

### The fetch

The fetch recipe is the fetcher of [recipes.md](recipes.md), "The fetcher", with the source module as its code and the pin as its argument: the address, the identity in the format and the tree hash. The substitution policy reads first: an object cache that has the tree by its hash gives it, with no access to the host of the source. Only then does the fetcher reach the host. It refuses a tree whose hash is not the hash of the pin, and `recipes` writes no realisation.

### What the hash protects, and what TLS protects

- **The fetch.** The tree hash of the pin fixes the bytes. A host that changes its file, a broken TLS library, or a trust root in the hands of an attacker can make the fetch fail, but they cannot make it give other bytes. TLS gives privacy here: the network does not see what the machine reads.
- **The resolve.** Here the host is the authority: it says which commit a branch names now, and which bytes an address gives. Nothing else checks that answer. TLS with a checked certificate path is what proves that the answer came from `github.com`. A fault of the certificate path in the resolve is a fault of the integrity of the system; a fault in the fetch is a fault of privacy only.
- **The first resolve of a new source** trusts the host once. Each later resolve shows the lines of `pins.lex` that moved, and a review sees them ([declarations.md](declarations.md), "Where the pins live").

### The host name grant

The resolver and the fetcher each get a host name grant: the host names of the source, the TCP port 443 for each, and nothing else. It is a client grant whose remote is a name, the kind `Endpoint_By_Name` that [powerbox.md](powerbox.md) plans.

- **The network service resolves the name.** A DNS client, one pure package in the network service as the DHCP client is ([dhcp_client.md](dhcp_client.md)), asks the name server that DHCP gave (option 6), or that the plan gives with a static address. The network service admits the IPv4 addresses of the answer for that grant, for the time to live of the answer. The process sends no DNS datagram, and has no grant for port 53.
- **Why in the network service.** The party that checks a grant must know what the name means. A DNS client in the process could claim that any address is `github.com`, and the grant would name nothing.
- **Who gives it.** `lexicons` and `recipes` ask the root service to start the source module with the grant of the hosts that its source record names. The source module declares the hosts of each kind of source (a GitHub release names its two redirect hosts). `lexicons.update` gives, in its result, each host that it reached.
- **What a foreign declaration can do with it.** A declaration names the hosts that its sources reach. The resolver holds no data of the principal: it holds the source record, the trust store and an empty output store. So a host that a foreign declaration names learns that this machine resolved it, and nothing more.
- **Plain DNS.** A query over UDP shows the host names to the network. TLS still checks the answer: a false address gives a certificate path that does not verify.

### How the root service gives a host name grant

The active plan must bind the host and port to the principal and module
that start the process. A source declaration describes a need. Neither
that declaration nor a client request authorizes a host. A name replaces
the address rule for the same endpoint. Only the start grant set can add
Inspect.

For a boot grant, the signed plan of principal 0 names the exact module
as the owner. Its defaults pair the text `network_host` with the word
`network_port`. Neither field alone selects an endpoint. Reject a broken
pair, a lock for either field or an unreadable plan before giving handles.
The test image can replace the whole pair. Never join two layers, use a
role alias, or take authority from a live settings page. Only a start
with Network can use this pair. Read the checked set directly so that
there is no second table of grants or independent limit on its size.

Only a signed owner row with both fields and `trust_store` can add
`network_redirect_hosts`. The list names exact HTTPS redirect destinations
on the same port. Omission gives no extra host. Reject an empty list,
locks, and names that repeat the initial host or another destination
under ASCII case folding. A comma cannot occur in a host name. Joining
the names with commas keeps their order in one chosen text value.
Its byte limit is a format property. There is no separate host count.

The root service copies the same list into the read-only network grant
and the read-only origin. Index zero always names the initial host.
A positive index names a redirect destination in plan order. A redirect
cannot supply authority, change the trust store or select a new port.

Until the Add command enters the ring, the root service owns the transfer
and revokes each copy on failure. After that point the network service
owns the copies. The root service matches a named Add reply to the start
and holds the first instruction until the service accepts the endpoint.
Start reports process creation. The root ring stays available while the
network service answers. Refusal, service exit or expiry of the common
answer deadline stops the process without running client code.

A debugger can also hold the entry. If it releases first, transfer the
entry to the pending admission. If admission finishes first, the debugger
keeps the entry. Only the last release can start the process.

If the control ring has no place for a revocation, refuse the request
before changing the recorded grant. The caller can try again.

Reserve a completion for each control command until the root service
reads the reply. Otherwise a full completion queue can lose a refusal.
Keep an unsent Remove until a completion frees room. While any Remove
waits, admit no new endpoint. Thus each process slot and the disk cache
caller can owe at most one Remove, even across repeated refused starts.

The root service copies the rule into a fresh page and removes its writable
mapping before it gives the network service Read through the control ring.
`Endpoint_Add_Name` carries that handle in place of the grant word. The
client gets only the ring and region. A shared client buffer would let
the client change the host after the check. If the transfer fails, refuse
the start rather than use an address grant.

### A connection opened by name

The root service gives the network service a read-only page with the
host name and port. The client never maps that page. It asks to open
one local TCP port from its block. It supplies neither a name nor an
address. The reply gives the address and port for the TCP checksum.

Each local port holds one admission. Resolving a name opens this
admission, even for an answer with zero time to live. Another open
needs a fresh answer or a live cache entry. The first SYN fixes its
sequence number when the service accepts the send. Permit the same SYN
until the client sends the next segment without SYN. Only the client
can validate a reply: the service can drop a reply when no buffer is
posted, and a delayed reply can belong to a previous connection.
The Info record identifies a name grant by a TCP client port with no
numeric peer. Only the separate name control can create it. A release
ends the admission. Revocation and removal end all admissions.
The service keeps no TCP buffers, acknowledgements or retransmission
timers. The TCP client owns those.

### Boot inputs for an HTTPS client

The same signed owner row can select the trust store with its lowercase
BLAKE3 hash in `trust_store`. Require the host and port in that row.
Do not combine a name from a replacement row with older trust roots.
The boot image supplies the object as a page-aligned resource. Check
its hash before mapping its pages read-only. This mapping grants no
image handle. A separate read-only page gives the host, port and exact
byte count. The client never sees the network service's grant page.
A change of the live plan cannot change SNI on an existing endpoint.

The transport takes the origin and roots from the start mapping. A
request can supply a path but cannot override these inputs or UTC.
Read UTC from the date page, not from the transport. If the date is
unknown, refuse the handshake. The isolated test uses a test authority
in its signed image only. No ordinary image trusts the test authority.

### The machine check of a name grant

An isolated Ethernet peer supplies the address and its DNS server by
DHCP. Only the guest can send frames to this peer. The guest process
asks for a local port, not a name. The signed plan supplies source.test
and TCP port 443. The peer answers only that name and gives zero time
to live. Two opens must therefore produce two questions. The first
answer cannot become a lasting right to use the returned address.

### Live HTTPS check

A separate opt-in check uses the pinned Mozilla object and the public
GitHub icon. The boot plan grants only github.com on port 443. The
request must use the guest resolver, clock, TCP and TLS, with no host
proxy. A live response can change. Check the HTTP status and icon
directory and image ranges, not a particular revision of the icon.
The guest reserves response storage from its budget. The body can span
many TLS records. Keep this check out of offline builds.

The public release check grants github.com one redirect destination:
release-assets.githubusercontent.com. Require one redirect and check
the final grant index as well as the pinned digest of the jq release
checksum file. A direct response with the same bytes does not exercise
the second TLS connection. Keep the temporary redirect URL out of logs.

### Which DNS answers can supply an address

The service sends a single IN A question with no EDNS. Reject any OPT
record before checking its class. RFC 6891 reserves that field for the
UDP payload size and forbids an unsolicited OPT response. A pending
question binds the server, local port, transaction and granted name.
Only that server on UDP port 53 can answer it. A response must echo
the question. Refuse truncation rather than use a partial answer.
RFC 1035 limits this UDP format to 512 bytes. A TCP retry needs a
separate transport, not a larger UDP buffer.

Keep the wire checks beside endpoint grants in `modus:network`. The
network service owns the pending questions, lease and deadlines.
Use the Formula DNS codec. The first A record alone does not establish
authority. Check the whole message before returning an address. Preserve
label boundaries: a literal dot inside one label is not a separator.
A compression pointer can refer only to a suffix already seen in a name.
Follow CNAME records from the granted name regardless of record order.
Repeated aliases must agree, ignoring ASCII case. Refuse cycles and
an owner with both a CNAME and an A record on the chain. Count each
address once, but include every duplicate in the lifetime calculation.
For each owner and type on the chain, reject unequal lifetimes in a
non-authoritative answer. For an authoritative answer, use the minimum
in that set (RFC 2181 section 5.2). Separate hops can differ.
Validate owners in all sections. Register names in NS, PTR, MX and SOA
data so that later owners can refer to them by compression.
Only the terminal name can supply
addresses, and only from the answer section. Use the shortest lifetime
of that chain and address set. An alias never changes the TLS name.
An answer with zero lifetime can serve the pending request but cannot
enter a cache.

The endpoint caller checks the grant before it starts a request. Each
endpoint owns one request and its tag. Copy the name before waiting for
ARP. A second request waits for the caller to take the first result.
Never share addresses between endpoints. Taking a zero-lifetime result
consumes it. Other addresses remain usable until the first of expiry,
a new request, a grant change, or a change of lease or link.

Try each server of the lease in order. Allow one existing ARP answer
interval for the next hop and another for the DNS reply. Start each
interval only when the frame enters the command queue. Requests that
share an ARP request share its deadline. Once the reply arrives, protect
the next hop from eviction until the question enters the queue. Wait for
a send completion or queue space without charging the server for that wait.
Draw a new
transaction and a free dynamic UDP port for each attempt. Ignore bad
packets without extending the wait. Use the frame ring and the service
deadline: a separate reader would compete for the same frames.
Discard pending questions and answers on every lease replacement, even
when the first server stays the same. A static configuration uses only
its explicit server. Never substitute a machine-specific default.

### HTTP and TLS

- **`modus:http_client`**: a GET and a POST of HTTP/1.1 over `tls_tcp` over `tcp`, with `Content-Length` and the chunked transfer coding, no compression of the content (`Accept-Encoding: identity`), one request on each connection. The body goes into the store of the caller in pieces; no bound of the client limits its size. The budget of the process and the quota of its store bound it (computed).
- **Redirects.** 301, 302, 303, 307 and 308, to a host of the grant only. At most 10 redirects for one request: a plan value. The longest chain that the sources of the catalog give is one redirect; 10 ends a loop and refuses no source that a measure found.
- **TLS 1.3 only.** `tls_tcp` uses pinned keys between modus machines. `modus:source_tls` uses a certificate path for HTTPS sources. The caller chooses the package before the connection. A refused path never triggers a retry with a pinned key. For HTTPS, the client offers the X.509 certificate type and the signature schemes `ecdsa_secp256r1_sha256`, `ecdsa_secp384r1_sha384`, `ecdsa_secp521r1_sha512`, `rsa_pss_rsae_sha256`, `rsa_pss_rsae_sha384`, `rsa_pss_rsae_sha512` and `ed25519`, with the key share X25519 and the server name of the host.
- **A Certificate message past its inline capacity.** The reassembly buffer of `tls_tcp` holds 64 KiB; real chains measure 3 to 6 KiB. A larger message moves to an arena of the session, as each inline capacity does, and is counted.
- **Why HTTP/1.1 first.** Each host of the catalog serves it, and a resolve or a fetch is one to three requests whose time is the transfer of the bytes. It is the smallest client that works end to end. HTTP/2 and HTTP/3 over the QUIC library come only when a measure shows that the round trips, and not the bytes, decide the time of a fetch.

The HTTPS client takes one host name from the authorized endpoint.
Use the same value for SNI and certificate matching. Never take a second
name from an HTTP header. Before the first record, require a positive
Unix time and roots decoded from the plan's immutable object. Formula
uses zero to skip time checks, so zero must not reach it. The caller
owns the scratch certificates and handshake buffer until the connection
ends. Refuse setup before touching the client if any input is missing.

The caller owns one stationary stream per connection. Start its client
before sending ClientHello. Formula's blocking transport cannot suspend a
write on the network ring. Instead, use its record length check and TLS
state machine. Keep at most one incoming record, one outgoing record and
one authenticated plaintext fragment. Their sizes follow RFC 8446 section 5.
Allow room for padding when opening a record.

The caller advances each output slice only by the bytes accepted by TCP
or HTTP. While either slice has bytes, accept no new input. This keeps
Finished ahead of the request and prevents a retry from advancing the
record sequence twice. Report the exact input prefix accepted. Leave
coalesced records with the caller. A transport end without authenticated
close_notify is premature, even at a record boundary. Keep the first
terminal result and the peer alert for the caller.

### Response framing

Pass each decrypted fragment once through a response reader. Retain the
status line and fields in the caller's arena. After the blank line,
deliver borrowed body slices only for status 200. By default, refuse
all other statuses. With `allow_redirects`, also accept 301, 302, 303,
307 and 308. Check the same framing while discarding the redirect body
so it cannot enter the download. Keep the head for `redirect` after
the response ends. A chunk line can span
records. Reuse scratch space for each line. Never size a buffer from a
declared body or chunk length.

Require one unambiguous length or the chunked transfer coding. Reject
duplicate framing fields, both forms together, content transformations
and trailing bytes. A public HTTP/1.1 server need not echo Connection:
close. The isolated fixture checks that field separately. Both paths
require complete HTTP framing and authenticated TLS shutdown.

### The download workspace

Keep the response separate from the transport workspace. Count roots
from the signed store before reserving certificate slots. The workspace
holds the stable TLS client, certificates, handshake and request buffers
until authenticated shutdown. An incomplete body or a transport refusal
leaves the response empty. Diagnostics distinguish a certificate refusal
before the first body byte from a premature FIN after a fully framed
body. Only the digest of that rejected body survives the reset.
After success, reuse the workspace for the
archive while the response stays alive.

### One download on a named endpoint

`modus:source_transport` takes exclusive use of a fresh endpoint for one
download. Each redirect uses another port of the grant, a fresh TCP
connection and a fresh TLS stream. Keep one generator and one deadline.

For Git, the download includes discovery, ls-refs and optionally fetch.
The consumer checks each complete reply after authenticated closure.
It owns the next POST body separately from the reply. Count ports across
all three exchanges, including redirects. Restarting the redirect count
for a POST must not reuse a port still in TIME_WAIT. Reject redirects
that change a Git POST to GET: an advertisement cannot answer a command.

A pinned checkout needs no live branch. Skip ls-refs unless the caller
also asks for a branch observation. If that branch disappears, the pin
still selects the commit. Resolve the upload path from the final discovery
target. After a method-preserving POST redirect, keep its final target
for the next command. Release the HTTP pages before decoding the pack.

The isolated peer moves the repository during discovery. It checks all
four HTTP requests byte for byte. The advertised branch points elsewhere
so only a request for the pinned commit passes. Compare the resulting
tree with a host hash of the same single file, independent of Git.
Wait for authenticated shutdown and release the port before following
Location. Check the destination before asking for another admission.

Close_Name leaves receive requests on the endpoint. Track each outstanding
tag until its completion, even during close. Only post a free buffer.
A refusal ends the download, so an unresolved operation cannot carry over
to another request.

The isolated release test uses two certificates and two IP addresses.
The first DNS answer stays valid, so an address cache keyed only by endpoint breaks the second connection.
The pin names the original release path even when the redirect includes a temporary query.

The first request can use only the initial name. For an archive redirect,
select the destination from the signed names before DNS. Git keeps the
initial name for every request. Open_Name takes an index into the grant:
zero for the initial name, then one per redirect destination. A cached
answer belongs to one exact name. Use that same spelling for TLS and Host.
Draw the TCP secret and TLS entropy separately from
the process generator. Use only the address and port from Open_Name.

The pump in module_files owns a service-wide TCP table and its queues.
This client instead owns one connection and one stationary TLS stream.
Give each direction a TCP window of one maximum TLS record. Post enough
segment buffers for that window at the local MSS. Reserve a ring slot
per buffer and one for control. Return a send buffer only on completion.
Use the TCP timer or the caller's deadline, whichever comes first.

Deliver plaintext in order to the caller. The caller treats all bytes
as provisional until the peer authenticates close_notify. A FIN alone
cannot complete a response. Queue the reciprocal alert and FIN once.
Keep stepping TCP until both FINs are acknowledged and all sends have
completed. Release the admission with Close_Name. A deadline stops new
work, but cleanup must still enqueue Close_Name after an unanswered
Open_Name. The service cancels a pending resolution or releases the
port if an answer won the race. It completes both commands in order.
Outstanding receive buffers belong to the endpoint until process exit.

### Source requests and redirect decisions

The public Git check takes the lexpkgs pin from the same pins.lex
as the host. Pass its evaluated field as a resource in the signed test
image. Verify its address before granting github.com. Fetch the pinned
commit, even if main has advanced. Compare the tree with the BLAKE3
pin rather than a second download or a host checkout.

The host-pin check accepts the same files and directories as the host.
Reject symbolic links. At a gitlink path, store the referenced commit
as 40 lowercase hexadecimal bytes without a newline. The commit belongs
to another repository. Never look it up in this pack or use a URL from
.gitmodules. Keep Git LFS pointer bytes unchanged. Count paths, not
unique objects, in the resolution and update results. A pinned cache
hit returns the identity only: it does not repeat resolution.

Both regular file modes map to bytes: modus trees have no executable
bit. Resolve each
entry by its computed Git identifier and expected kind, starting at
the exact commit. Ignore unrelated objects. A repeated subtree can
expand into many paths. Charge paths and members to the caller's arena
before walking further. Use the same component ordering and split
folder algorithm as archive import.

Use the position in the sorted table of unique Git identifiers as a
cache key. Hash each referenced blob once, even across shared subtrees.
Keep the cache in the caller's arena for one immutable walk. Reuse a
digest only for the same byte range. The archive writer always hashes
the bytes it sends to storage.

Git discovery and upload-pack use a closed set of HTTP headers.
Only a Git request sends `Git-Protocol: version=2`. Discovery requests
the advertisement. A POST sends the upload-pack request media type
and asks for the result media type. Check a single matching Content-Type
before decoding packet lines. A server that answers with an HTML page
cannot supply Git objects. Calculate the wire size from the same fields
that the request writer uses, including the packet body.

`modus:http_client` makes decisions before the caller opens a connection.
`request_make` takes an HTTPS address, a method, body bytes and the names
granted for port 443. Match a whole DNS name without regard to ASCII case.
Use the spelling from the grant for the endpoint, TLS and Host.
`request_write` checks the grant again before serializing with Formula HTTP.
GET carries no body. POST carries a known length, including zero.
Both ask for identity encoding and close the connection after one response.

`redirect` reads only the status and headers of a parsed `http.Response`.
Formula's public `http.parse_response` waits for all Content-Length bytes.
With that API, a complete header block alone cannot supply the response
when the declared length is positive. The redirect decision does not
parse the wire or handle body framing.

Require exactly one Location field. An empty value or a fragment alone
keeps the previous path and query. Use the current grant's spelling even
for a relative reference. Resolve relative paths against the previous target. Keep escaped
bytes and the raw query. Remove literal dot segments and omit fragments.
Check every new origin before following it. POST becomes GET without a
body on 301, 302 and 303. On 307 and 308, refuse to replay a POST at
another origin, even if the grant permits a GET there.

The request borrows the granted name, body and caller's target buffer.
Keep these separate from the next target and wire buffers. Size a target
for the merged path and query before dot removal. A refusal leaves the
destination untouched and consumes no redirect.

### The certificate path

Formula owns certificate parsing and path validation in `std:net/tls`.
The same package serves host tools and freestanding clients. Its X.509
code uses the Formula implementations of P-256, P-384, P-521, RSA and Ed25519.
Keep the socket adapter and the operating system trust loaders out of
the freestanding build. Git object identifiers use Formula's SHA-1
implementation, never the signature policy for certificates.

- **Inputs.** The client passes the certificate message, the exact host from the grant, the date page and the roots selected by the plan. No host paths, sockets, ambient clock or global trust store enter the verifier.
- **Ownership.** The DER of each certificate stays alive while the verifier borrows slices from it. The trust store supplies each root's distrust cutoff separately from the signed DER. Compare the leaf's start of validity with that cutoff, even through an intermediate.
- **What the check refuses.** A path that ends at no trust root of the trust store; a signature that does not verify on an edge; a certificate outside its validity at the date of the system; a missing `cA`, `keyCertSign` or path length; an extended key usage without `serverAuth`; a name constraint that the path breaks or that the package cannot decide; a name that no `dNSName` of the subject alternative names matches (one wildcard, the whole left label; no fallback to the common name); a signature with SHA-1; a leaf that a trust root signed after the date of distrust of that root.
- **The intermediates** come from the Certificate message only. The client never fetches a missing intermediate from the address in the certificate: that is a host outside the grant.
- **The date** is the date page of the `date` service. A clock that is wrong gives a refusal that names the date of the system and the validity of the certificate, so the principal sees the cause and sets the clock. Refused: a fetch that skips the date, and the date of the server (its header `Date`), which the party under check gives.
- **Revocation: none online.** OCSP tells a certificate authority each host that the machine reaches, needs a grant for one more host, and a client that accepts a missing answer gains nothing. Let's Encrypt stopped its OCSP service, and the CA/Browser Forum brings the life of a certificate down to 47 days. A root that Mozilla distrusts leaves with the next trust store. A filter of revoked certificates, as CRLite, is in "Maybe" of `ROADMAP.md`.

### The trust store

The catalog and the public machine check read the same source address
and BLAKE3 hash from `src/library/modus/trust_store/mozilla.lex`.
The guest fetches this file under a signed grant for raw.githubusercontent.com.
The existing signed roots authorize the download. The generated object
cannot authorize its own source. Compare the output tree with the tree
of the independently built fixture. Keep this public check opt-in.

The host command `modustool trust-store <certdata.txt> <sha256> <output>`
accepts the source digest separately. It checks the input bytes before
parsing. The same bytes must yield one object regardless of NSS record
order. Sort by DER subject, then by certificate DER. Refuse duplicates.

The object starts with the `Trust_Store` format header and an unsigned 32-bit
little endian root count. This detects a cut between records. Each record holds the
DER length (unsigned 32-bit little endian), the distrust date (unsigned
64-bit little endian Unix seconds, zero for none), then the certificate.
Trailing bytes, an empty list, an incomplete record,
a date outside signed 64-bit time or a noncanonical order stops the read.
The reader borrows the DER from the immutable object. Unsupported keys
remain in the object, but cannot end a verified path.

- **An object by hash.** The trust store is one object: the trust roots, each the DER of its certificate with its date of distrust when it has one, sorted by the DER of the subject. A recipe makes it from an explicit, hash-pinned `certdata.txt` input from Mozilla NSS, and takes only the roots with the trust bit of server authentication.
- **The catalog names it.** `catalog.trust_store` is that object by its hash, and a release of the system carries it in its signed image ([../infrastructure/release_image.md](../infrastructure/release_image.md)).
- **The plan selects it.** The plan of a principal names its trust store; with none, the one of the catalog. A change is a line of the difference on the trusted display, with the trust roots that it adds and removes by the name of their subject ([declarations.md](declarations.md), "Apply, the difference and the rollback"). So a principal adds the trust root of its own network, or removes one, through `plans.apply` and nothing else.
- **How a process reads it.** `lexicons` and `recipes` grant the tree of the trust store with Read to each resolver and fetcher that they start, through the storage service ([objects_by_hash.md](objects_by_hash.md)). No module compiles a trust root in, and no process has a trust store that its starter did not grant.
- **The pinned key stays.** Two machines of modus pin the key of the other ([`docs/glossary/quic.md`](../../../docs/glossary/quic.md), "Pinned key"): the trust store is for the hosts of the internet only.

### A download from the console

`recipes.fetch_file(address, hash)` treats the body as one blob named
`source`. Require its BLAKE3 hash before opening a connection. The name
does not depend on the URL or on a redirect. The returned reference uses
the same two fields as an archive. Even tar bytes stay intact in this mode.
`recipes.forget_file(hash)` releases only the file receipt. Both commands
require a caller who acts for the principal.

The console has no `https.get`. `recipes.fetch(address)` runs the fetcher with a host name grant for the host of the address, for that call only, writes the archive or the file into the store of `recipes`, and gives a tree reference with its tree hash and the hash of its bytes. The principal writes that hash into a declaration or a recipe.

- **Why a command of `recipes` and not of the console.** The console holds the grants of the principal. A network in the console process is the ambient network that property 20 removes. The fetcher holds nothing but its grant and an empty store.
- **Why a hash and not bytes in a variable.** A value that a second line, a recipe or a second machine names must have its hash (property 11).
- **Why the grant follows from the line.** The principal typed the address: the grant follows from an action, as property 20 asks ("Cost"). The read-only reach of an agent console refuses the command; a wide grant follows [wide_grants.md](wide_grants.md).
- **No realisation.** [recipes.md](recipes.md) refuses a fetch with no hash given in advance as a realisation. `recipes.fetch` writes an object and its provenance (the address and the date), not a realisation.

### Authorize one literal download

A direct console line with a literal HTTPS address in `recipes.fetch`
or `recipes.fetch_file` gives one origin to one call. Do not infer
consent from a computed address, a palette action, a service request,
or another caller with the same principal. An explicit signed endpoint
still constrains its owner and supplies its own redirect list.

The trusted console identifies its live Recipes connection by the
process handle root gave it and the exact call tag it will send.
Root keeps the host on that connection only. A complete DNS name can
span several ring records. Start with an empty slot and accept only
contiguous fragments. Cancel any unused grant when the call returns,
including a cache hit, or when the connection ends.

Recipes supplies its incoming connection serial and current call tag
when connecting to archive_source. Root consumes the selection before
starting the isolated process, including a refused start. The process
gets only the named TCP endpoint on port 443 and the trust store named
by the signed desktop plan. The archive_source row pins download_trust
for these calls. This field alone grants no endpoint to any principal.
It checks the URL against that host before opening a port. A redirect
cannot widen this grant. No process receives a reusable download token.

### A token for a private repository

A private repository needs a token. A token is a secret of the principal: an object of a store of the principal that the principal grants to `lexicons.update` through the powerbox. The source module sends it only to the host that the token record names, in the header `Authorization`. It never appears in Lex, in `pins.lex`, in a plan or on the log. The public sources need no token, because they use no API with a small count. This is a later layer.

## The layers

Each layer adds one capability to a system that works, and each is a tested commit.

1. **The certificate path and the trust store.** Use Formula `std:net/tls` and build the trust store from pinned Mozilla NSS data. Host tests read chains of `github.com`, `release-assets.githubusercontent.com`, `codeberg.org` and `gitlab.com`, captured as test vectors with the date of their capture, and try to break the check: an expired chain, a chain before its date, a wrong name, a wildcard in a second label, a missing intermediate, a trust root that the store does not hold, a root after its date of distrust, SHA-1, a broken name constraint, a cut DER at each length, a path longer than the bound.
2. **HTTPS with a host name grant.** `modus:source_transport`, `modus:source_tls`, `modus:http_client`, the DNS client of the network service and the host name grant. The peer of the machine tests serves HTTPS with a certificate of a test trust root, and answers DNS for its names; the machine test refuses a name outside the grant, a Git redirect to an archive host, and a certificate of another name.
3. **The archive source end to end.** The loaded declaration supplies the address to `lexicons.update`. The Recipes service keeps the verified tree. A build checks both hashes before it uses a missing archive input.
4. **The git source.** Smart HTTP version 2, `ls-refs` and `fetch` of one commit, the pack with its deltas, the SHA-1 of each object, the tree of the commit as a modus tree. `catalog.jj.source` takes its fetch from here.
5. **The GitHub sources.** `catalog.github.source` and `catalog.github.release` over layers 3 and 4, with the hosts of GitHub.
6. **The download from the console.** `recipes.fetch(address)`.

Tests never reach the internet. An opt-in command of the tool resolves real sources of GitHub and Codeberg and prints what it read, as a measure.

## Refused forms

- **A download during the evaluation.** The output of an evaluation would depend on the network and the day, and the evaluation process would hold a network that no one granted. See "The request against the properties".
- **`github(...)`, `git(...)` or `https(...)` as a word of Lex.** Each host or format would change the grammar. A source module of the catalog adds a kind of source with no change of Lex.
- **The REST API of GitHub as the resolver.** 60 requests in each hour with no token, and a format that only GitHub has.
- **The archive of a commit that `codeload.github.com` makes.** Its content is not the tree of the commit, and can change with no change of the commit.
- **An ambient network for `lexicons` or `recipes`.** A fault in a service would reach any host. Each resolver and fetcher gets the hosts of its source only.
- **A DNS client in the process.** The grant would then name nothing that the network service can check.
- **A trust store compiled into each module.** Each change of the trust roots would change the hash of each module that reads HTTPS, and a principal could not change its trust with no new build.
- **A trust store that the system reads with no plan.** A trust root is a grant of trust; a change that no principal sees is ambient.
- **A port of curl or libcurl.** A C library of more than 100 000 lines, with its own TLS back ends and its own parsers of hostile input, outside the forms of the system. The parts that a source needs are a small HTTP/1.1 client and Formula `std:net/tls`.
- **TLS 1.2.** A second state machine with its key exchanges and its cipher modes, for hosts that the sources of the catalog do not need. GitHub, GitLab, Codeberg and the hosts of their release files serve TLS 1.3. A host that serves only TLS 1.2 fails with a sentence that says so; "Maybe" of `ROADMAP.md` holds the way open.
- **Online revocation (OCSP).** It shows each host to a third party, needs one more host in the grant, and gives nothing when the client accepts a missing answer.
- **A fetch of a missing intermediate (AIA).** A host outside the grant.
- **HTTP/2 or HTTP/3 first.** No measure asks for them; HTTP/1.1 is the smallest client that works end to end.
- **A token in Lex or in `pins.lex`.** A lexicon is shared, on GitHub too; a token in its text is published.

## Subtle points and hazards

- **The tree hash is the identity; the commit is provenance.** Two sources that give one tree are one input ([declarations.md](declarations.md), "The commit of git as the identity of an input").
- **SHA-1 of git.** The resolver checks the SHA-1 name of each object to walk the tree. A collision of SHA-1 lets a host give two contents for one commit; the host is already the authority of the resolve, and after the resolve the BLAKE3 tree hash of the pin fixes the content.
- **A pack is hostile input.** The count of objects, the size of each object after inflation, the base of a delta and the depth of a chain of deltas are copied, then checked, before any use. A delta whose base is not in the pack is refused.
- **Git submodules and LFS.** A submodule is a commit of another repository in the tree; the resolver writes it as an entry that names the commit, not its content. A lexicon that needs it names it as one more input. LFS files are their pointer files. Both are stated in the result of `lexicons.update`.
- **A tag of git can move.** A host can move a tag. The pin fixes the commit, and a later `lexicons.update` shows the move as a changed line of `pins.lex`.
- **The release file can change.** GitHub lets a maintainer replace a file of a release. The pin of the bytes refuses the new file at the fetch until `lexicons.update` runs again.
- **The time to live of a DNS answer** bounds the admission of its addresses; a connection that opened stays until it closes.
- **Each host of a GitHub release** belongs to the signed grant. Changing the list requires a new signed plan.

## State

The network service requests the DNS servers of the DHCP lease. It keeps
their order and replaces them on renewal. Host tests drive the internal
resolver through `Open_Name`. The QEMU check uses the signed plan,
a real DHCP exchange, two DNS queries and a TCP handshake with an
isolated peer. The client receives the address and port
for its checksum. It cannot change the hostname or the remote port.

The pinned Formula library checks server certificate paths, subject alternative names, issuer signing rights, path length, critical extensions, extended key usage, DNS and IP name constraints and root distrust dates. `modustool pins check` verifies the vendored library. `modustool trust-store` builds and reads the canonical object from pinned NSS data. The running system still uses pinned Ed25519 keys in `tls_tcp`. `modus:source_tls` completes an in-memory TLS 1.3 handshake with the decoded object. The guest checks a local source and the public GitHub icon with separate signed trust stores. `catalog.mozilla` exposes the explicit source pin. `catalog.trust_store` and `catalog.release_trust_store` select the builder for the image mode. Both use the same file tree and empty arguments.

The signed desktop carries one offline realization of the Mozilla recipe.
The explicit Lex pin names both the NSS source and the resulting object.
The signing tool checks the object against that pin. The plan grants a
host separately and binds its endpoint to the same object digest.
Keep the resource out of the public image tree. Local TLS tests supply
their own roots instead of adding a second trust store.

The guest downloads the pinned source using the previously verified
roots and builds the catalog recipe for its image mode. After shutdown
the tool exports the object from the recipe store and compares the
bytes and the output tree with the pins. This breaks the bootstrap
cycle without fetching a certificate during an offline image build.

The offline host test reads the certificates sent by GitHub, its
download hosts, Codeberg and GitLab against the pinned Mozilla object.
It uses the capture time, so certificate rotation or expiry cannot
change the result. The public DER files and the trust store are test
inputs. They grant no authority to a running process.

Left: integration of the six layers above, the token of a private repository, and the "Maybe" entries of `ROADMAP.md` (TLS 1.2, a filter of revoked certificates, DNS over HTTPS, HTTP/2 and HTTP/3).
