# Self-contained Git packs

The binary reader has no repository or transport. Only the pack supplies bases.
Callers bound both object count and expanded bytes with slices. The byte store
holds inflated entries and reconstructed objects. No result escapes on error;
discard the work buffers after a refusal.
On success, the byte count lets the caller reuse the unused suffix for the tree walk.

Check the SHA-1 trailer before expanding data. Frame entries by the exact Deflate
end and Adler-32, never by scanning for a header. A delta entry declares its
program size, not its result size. Check both independently.
Git's `patch_delta` requires at least four program bytes. Two size fields
alone cannot describe a delta to an empty object.

Index offset dependencies by exact earlier entry starts. Bucket reference
dependencies by the requested object ID and compare all 20 bytes on a match.
Drain ready bases iteratively after parsing the whole pack. This permits later
bases and long chains without recursion or a repeated scan of every entry.
A stalled chain is a missing base. Only reconstructed contents and the inherited
type enter the canonical object hash.
