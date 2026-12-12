# Signed self-updater and Minisign 2 (`formula upgrade`)

The compiler updates itself and its bundled `library/` directory from a signed release archive with `formula upgrade`. Cryptographic verification uses post-quantum Minisign 2 (`SLH-DSA-SHA2-128s`, FIPS 205) implemented directly in `std:crypto/minisign2` and `std:crypto/slh_dsa`, with zero external C libraries.

## Why Minisign 2 (`SLH-DSA-SHA2-128s`)

- **Post-quantum and hash-based.** `SLH-DSA-SHA2-128s` (NIST FIPS 205, adopted by `minisign 2.0.0`) relies solely on SHA-256. It needs no elliptic-curve arithmetic, no big-integer modular math, and no lattice assumptions.
- **Compact embedded public key.** A Minisign 2 public key is 32 bytes (`base64("SL" || key_id[8] || pk[32])`, 56 characters starting with `U0`), matching Ed25519's copy-and-paste footprint.
- **Signed trusted comment binds release identity.** Minisign 2 signs `SHA256(archive_bytes) || trusted_comment` under FIPS 205 context `"minisign"`. Putting `file:`, `version:`, and `platform:` inside `trusted_comment` prevents downgrade replays, cross-platform swaps, and asset redirection without a separate manifest file.
- **Wire compatible with `jedisct1/minisign 2.0.0`.** Archives signed by `formulatool sign` verify under upstream `minisign -V`, and archives signed by upstream `minisign -S` verify under `std:crypto/minisign2` and `formula upgrade`.

## Verification order

`formula upgrade` enforces every check before extracting any archive entry or touching the installed files:

1. Reject read-only Nix store installations (`/nix/store/...`) with a direct message to update via Nix.
2. Require a valid embedded public key (`FORMULA_UPDATE_PUBKEY`, or explicit `--public-key` for offline/custom tests).
3. Fetch or load the release archive (`formula-<ver>-<platform>.tar.gz` on Linux, `.zip` on Windows) and its detached `.minisig2` signature.
4. Verify the Minisign 2 `SLH-DSA-SHA2-128s` signature against the embedded key (`key_id` and 32-byte `pk`).
5. Parse the cryptographically verified `trusted comment` (`timestamp:<unix>\tfile:<name>\tversion:<ver>\tplatform:<platform>`) and check:
   - `file:` equals the exact expected archive filename for the target version and host platform;
   - `platform:` equals the host platform (`linux-x64` or `windows-x64`; `linux-amd64` or `windows-amd64` from step 6 of [../infrastructure/backends.md](../infrastructure/backends.md), which names the platforms as the values of `--target`);
   - `version:` equals the target release version and is strictly newer than the running compiler version (or equal when `--force` is passed; downgrades are refused).
6. Extract the verified archive with `std:compress/gzip` + `std:archive/tar` (Linux) or `std:archive/zip` (Windows) into a sibling staging folder, rejecting `..`, absolute paths, and symlinks.
7. Confirm the staged bundle contains both the `formula` binary and `library/`, and run the staged binary with `--version` to confirm it executes and reports the expected version.
8. Atomically swap `library/` and the executable (`rename` on Linux; move running `formula.exe` to `formula.exe.old`, move staged `formula.exe` into place, and remove `formula.exe.old` on next startup on Windows), rolling back on error.
9. Print an empty line, then one last line, `What changed: https://formula.modus.systems/changelog#<version>`: the section of the installed version on the changelog page ([../infrastructure/documentation.md](../infrastructure/documentation.md), "The changelog page"; scene 8 of [recordings.md](recordings.md)).

## Transport

- `http://` URLs (local servers and automated tests) use `std:net/http` directly with zero external tools.
- `https://` URLs use system `curl` (present on Linux and built into Windows 10/11 as `curl.exe`) so OS root certificates, TLS 1.3, redirects, and proxy environment variables work reliably. The transport is untrusted; Minisign 2 verification decides trust.
- `--from-file <archive> [--signature <archive.minisig2>]` installs an offline verified archive with no network access.

## Key and release tooling

- The production release signing keypair is stored SOPS-encrypted (age) in `secrets/release-signing.yaml` (configured by `.sops.yaml`). Its Minisign 2 public key (`U0yMkw0l60VjsSNqH+93oiqYcrKOwcxSUVD+9pkhLnDKRaMeHCXSf4iE`) is embedded as the default `FORMULA_UPDATE_PUBKEY` in `src/driver/upgrade.fm`, and its secret key is provisioned to GitHub Actions as `FORMULA_SIGNING_KEY`.
- `formulatool keygen` generates an OS-random `SLH-DSA-SHA2-128s` Minisign 2 keypair (`minisign2.pub` and a `0600` hex secret key for `FORMULA_SIGNING_KEY`).
- `formulatool sign` signs a release archive with the bound trusted comment and self-verifies the result.
- `formulatool verify` verifies any file and `.minisig2` signature against a Minisign 2 public key.
- `.github/workflows/release.yml` signs both Linux and Windows archives when `FORMULA_SIGNING_KEY` is configured and uploads `*.minisig2` alongside the release archives.

## Refused alternatives

- **Unsigned SHA-256 checksums alone.** A compromised mirror, CDN, or GitHub token can replace both archive and `.sha256` together.
- **Spawning external `minisign` to verify.** Users install the portable `formula` archive without `minisign` installed; verification belongs inside `std:crypto/minisign2` and the compiler binary.
- **Updating only the binary without `library/`.** The compiler and standard library evolve together (`std:*` intrinsics and modules match compiler semantics); both swap together in one staged transaction.
