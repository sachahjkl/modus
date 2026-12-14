# The publication of a release to an object cache

Each release puts its files and one signed realisation on the public object cache (`cache.modus.systems:5010`), so a machine or a reader takes them by hash. The terms Object cache, Realisation and Cache signing key are in [`docs/glossary/code.md`](../../../docs/glossary/code.md) and [`docs/glossary/trusted_boot.md`](../../../docs/glossary/trusted_boot.md); the protocol is [../features/recipes.md](../features/recipes.md), "The object cache and its protocol"; the server and its page are [public_object_cache.md](public_object_cache.md).

## Purpose

The public object cache ran empty: it accepts an upload only from a key of `--authorized-key`, and no key of the publisher existed for it. A release now fills it, and a test proves on loopback, with no network, that what one command puts, another command gets back and verifies.

## The chosen form

### The compiler fixed point

The machine run records the canonical recipe and the source manifest beside the driver. The host writes the ordered pairs of path and content hashes. The native process recomputes the recipe hash from its own inputs and refuses a mismatch. Publication requires a successful fixed point. Only the publisher reads the signing key. It checks the public key before signing, uploads the manifest, recipe and module, then signs the realisation. A reader verifies the signer, recipe, output kind, hash and each frame against the local reference. An interrupted upload cannot publish a realisation before its objects.

### The cache signing key

A key of its own, an Ed25519 key pair, separate from the signing key and from the release signing key.

- **Least authority.** A leaked cache signing key lets a thief upload objects and sign realisations. An object checks itself by its hash, so the thief adds bytes that nobody asks for. A realisation is trusted only by a principal whose substitution policy names the key, and only for a recipe. The thief cannot sign a system description (the signing key) or a checksum list of a release (the release signing key).
- **Its form** is the form of the signing key and of the keys of `cache-serve`: 64 hexadecimal digits for the seed, 64 for the public key. So the deployment passes the committed file to `--authorized-key` as it is.
- **Its files.** The seed is `cache_signing_key` in the key folder, readable by its owner only. Its public key is `resources/keys/cache_signing_key.public`, committed, so that the deployment authorises it and a substitution policy names it.
- **The secret of the workflow** is `CACHE_SIGNING_KEY`, in `secrets/production.yaml` and in the GitHub environment `cache`, which holds no other secret and has the rule of tags `v*` of the environment `release` (`secrets/README.md`). The four other keys are secrets of the environment `release`. A secret of an environment reaches only a job that names that environment, so the separation of the jobs is enforced by GitHub, not only by what each job reads. The workflow gives it to the tool as `CACHE_SIGNING_KEY_TEXT`; `CACHE_SIGNING_KEY` names the path of the key in the tool, as `SYSTEM_SIGNING_KEY` does.
- **The commands.** `key new <folder>` writes it with the other keys of a new folder. `key new cache <folder>` adds it alone to a folder that has the other keys. `key write cache <folder>` writes it from `CACHE_SIGNING_KEY_TEXT` and refuses a key whose public key is not the committed file: the upload would be refused at the server, after a whole build. `key show cache` prints the public key of the key that `CACHE_SIGNING_KEY` names, and says whether it is the committed one.
- **Refused: the signing key or the release signing key as the cache signing key.** A key that signs the realisations of a server on the internet sits in one more job and on one more path; its leak would then sign a system or a release.
- **Refused: a key for each machine of the publisher.** The publisher is one signer for a principal: one key to trust, one key to revoke. A machine of a principal signs its own builds with the key of the principal ([../features/recipes.md](../features/recipes.md), "The realisation").
- **Refused: `key write` of the release takes a fifth variable.** The job that builds holds the signing key, the firmware signing key and the release signing key, never the cache signing key; the job that uploads holds the cache signing key alone.
- **Refused: the cache signing key in the environment `release`.** Each job of that environment could then read it by naming it; a second environment makes the rule a fact of GitHub.

### The client

`tools/modustool` is the one client of the binary protocol: the commands use it, and the host tests of `cache-serve` drive the server through it.

- **One connection, one request at a time, one deadline for each exchange.** The send of a request and the read of its whole answer share one deadline, by default the hang bound of the tool (120 s). Each send and each read waits at most the time that remains, and the client checks the deadline between two reads: a server that sends one byte before each timeout still ends at the deadline (`Deadline_Passed`). A bound of each read alone let such a server hold the client for hours. A socket option that the system refuses refuses the exchange. The endpoint is `host:port` with the rule of `--endpoint` ([public_object_cache.md](public_object_cache.md), "One program"); the host name is resolved once.
- **The border of an answer.** The client reads the head of 12 bytes and refuses, before it allocates: a wrong magic, a version that is not 2, a kind or a status that names no member, a body past `MAX_RESPONSE_BODY_BYTES`, which is one frame, its proof and its head. It then reads the body whole or refuses the answer as cut. An answer whose kind is not the kind of the request is refused, and so is `Not_Found` or `Out_Of_Range` as the answer to a `Has` or a put: only a get finds nothing, or asks past the end.
- **The client trusts no server.** An object travels in frames of 1 MiB, and the client checks each frame against the hash of the whole object with the proof of the frame before it writes the frame ([../features/recipes.md](../features/recipes.md), "Objects of any size"). A tree is one frame and is checked with its tree hash. `cache-put` and `cache-get` stream a file of any size with a few buffers of one frame, and `cache-get` resumes from its part file. A get answered `Busy` asks again, and refuses a `Busy` that shows no progress. A realisation is kept only when it names the recipe that it asked for, its signer is the key that the caller gave, and its signature verifies. A refusal names its cause: `Hash_Mismatch`, `Untrusted_Signer`, `Bad_Signature`, `Damaged_Answer`, `Unreachable`, or the status of the server (`Not_Found`, `Out_Of_Range`, `Unauthorized`, ...).
- **Before a put,** the client refuses an object past the bound of its kind (`MAX_OBJECT_BYTES` for a blob, `MAX_TREE_PAYLOAD_BYTES` for a tree), so no request that the server must refuse leaves the host.

### What a release publishes

The release module catalog covers the union of the image selections. It
includes the kernel and the desktop's external Formula builder. Each module
has one recipe even when several profiles use it. The external builder binds
the compiler seed through the prepared chibicc tree. The shared graphics
trees are inputs because code can reach them through the system library.

Git records files, not empty directories. Omit empty descendants from
source trees and from the pins embedded in the Formula builder. Otherwise
a checkout that once held a deleted file can sign a different recipe from
a fresh checkout of the same commit.

The offline pack reuses the sorted index and object table of `modus_source`.
Its rows map recipe hashes to signed record hashes. Each record names the
tree containing `debug` and `module`. Only the record, tree and debug object
travel in the pack. The module bytes already belong to the image. Select
each by the recipe of the actual release checkout and compare its module
hash before signing the image. Test probes and extra scenario modules are
outside the release selection. The trusted key comes from the checkout,
never from the pack. A consumer needs no cache endpoint.

The publisher uses the release build programs and collects procedure ranges
from the same compiler workspace. It validates every module and debug object
before signing the first tree. This attests to the host release build. The
isolated Recipes machine tests a smaller selection independently. A reader
derives the recipes from its source checkout and verifies the signed trees
and frame proofs without the publisher's disk.

Before signing a release module, ask for its recipe. Only an explicit
`Not_Found` permits a new signature. An existing record must match the
locally built tree, the publisher key and every object frame. A conflicting
record or a transport error stops publication. Replacing a different tree
for the same recipe hides a non-reproducible build.

1. **Each file of the release boot image** (`build/boot_volume_release.image`, the signed image of the release volume): each module and each resource, as a blob, under the BLAKE3 hash that its entry states, the hash by which the loader finds it. The tool checks each hash against the bytes before any upload: a damaged image uploads nothing. The resources are published too: a machine that takes a system by its hashes needs the system description and the start list as much as the modules.
2. **The realisation of the cache test recipe**, its recipe object, its input and its output.
3. **The release tree and its signed release pointer**: a tree `files` naming each file of the boot image, a release tree naming `boot.image` (by hash) and `files`, and a signed `Release_Pointer` under the name `release` with the release number ([cache_browser.md](cache_browser.md), "The release pointers").

The cache test recipe is a recipe of the inputs tree builder with one input: the blob `cache_test`, a fixed text of the tool ("modus object cache test v1"). Its output is a tree of one entry. The realisation says "this recipe gave this tree", signed with the cache signing key.

- **Why this recipe.** The inputs tree builder is the one builder that a machine of `modus` realises today (`recipes.build`), and its output is a function of the input table: any reader computes the tree again and checks the claim with no trust in the signer. Its input is a constant, so its recipe hash is a constant: a check of the public cache needs no file of a release.
- **Refused: the recipe of the `collatz` lexicon.** Its builder is a module that only a sandbox starts, and no machine starts it yet (`Builder_Needs_Sandbox`): its realisation would be a signed claim that no reader can check.
- **Refused: a recipe over the modules of the release.** An input table holds 32 inputs at most, and the release image holds about 150 files; and its recipe hash changes at each release, so the check of the public cache would need the image.

Each put is preceded by `Has`, 64 hashes at a time: a second run of the publication uploads nothing that the cache holds, and a cache that holds a release costs three requests of `Has` for it.

### The commands

| Command | What it does |
|---|---|
| `cache-put <host:port> --key <seed file> blob <file>...` | Puts each file of any size as a blob, frame by frame, and prints its hash |
| `cache-put <host:port> --key <seed file> release <boot image>` | The publication of a release: the files of the image, then the cache test recipe |
| `cache-get <host:port> blob <hash> [<output file>]` | Gets a blob of any size and checks each frame against its hash; with an output file, it writes `<output file>.<hash>.part` and resumes it at the next run |
| `cache-get <host:port> realisation <recipe hash> --signer <public key file>` | Gets a realisation and checks its recipe, its signer and its signature |
| `cache-get <host:port> release <boot image> [--signer <public key file>]` | Checks each file of the image and the cache test recipe on the cache |
| `cache-get <host:port> test-recipe [--signer <public key file>]` | Checks the cache test recipe alone: its realisation, its tree computed again, and its input |

The default signer is `resources/keys/cache_signing_key.public`, read from the folder where the command starts; outside the repository, the command asks for `--signer`.

### The step of the release workflow

The job `cache` follows `publish`. The cache environment supplies the
signing seed only to the publication step. Its temporary file is private
and removed on exit. The verification step recomputes every recipe from
the checkout and reads each signed realisation and its four objects.


- **It holds the cache signing key alone.** The job `build` never sees the cache signing key; this job never sees the signing key, the firmware signing key or the release signing key.
- **A bound of the whole job**, `timeout-minutes`, beside the deadline of each exchange: a stall of the runner or of Nix ends too.
- **After `publish`.** The cache holds only the files of a release that GitHub published. A failure of the upload leaves the release published: the release is the files and their signature, and a machine never needs the cache to install it. The job `cache` fails, and the run of the workflow is red, with the refusal of the client in its log. A new run of that job alone uploads what is missing.
- **Refused: the upload inside the job `build`.** That job holds the signing key, the firmware signing key and the release signing key; one more key and one connection to the internet in it widen what a fault there can reach.

### The proofs

- **On loopback, in the host tests** (`cache_publish_test.odin`): a server on `127.0.0.1` with a throwaway key authorised; the publication of a small boot image; then `cache-get release` and `test-recipe` verify each object and the realisation. The same tests give the refused inputs first: an unauthorised key, a damaged image, a wrong signer, a server that answers a wrong hash, another recipe, a bad signature, a cut frame or record, an oversize head, an unknown kind or status, a nonzero reserved byte, a body on a status that is not Ok, a `Has` body of 7 or 9 bytes, `Not_Found` for a put, a server that never answers, a payload past its bound, a seed that another user can read or write. The recipe hash and the output hash of the cache test recipe are pinned as literals. No test uses the network or a real key.
- **On the public cache, by hand:** `modustool cache-get cache.modus.systems:5010 test-recipe`, and `cache-get cache.modus.systems:5010 release <image>`. They need the network, so no check runs them.

## Subtle points

- **The signer key is given by the caller, not taken from the answer.** A realisation carries the public key of its signer; a client that trusted that field would trust any key.
- **`Has` tells the cache which files the publisher holds.** The publisher publishes them in the next request anyway.
- **A put of an object that the cache holds is not an error**: the server writes it again with the same bytes. The `Has` before it saves the bytes, not a fault.
- **The key in the job.** Only the publication step receives the secret. Its temporary file in `$RUNNER_TEMP` is readable only by the runner account.

## State

Built: the client, `cache-put`, `cache-get`, the cache test recipe, `key new cache`, `key write cache`, `key show cache`, the job `cache` of the release workflow, and the host tests on loopback.

The cache signing key of the publisher exists: its public key is `resources/keys/cache_signing_key.public`, its seed is in `secrets/production.yaml` and in the environment `cache`.

The public cache accepts the publisher key. The module job is independent of release pointers.
