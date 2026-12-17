# Native library caching and distribution

## Release reuse

GitHub isolates caches by tag. Use the preceding release in the tagged changelog as the source
instead. The Rust and VT archives have independent stamps. A hit copies the verified archive
unchanged. A missing file, a bad digest or a different stamp leaves that library for a cold build.
Use a manual release run to rebuild both libraries after a toolchain or packaging change.

The toolkit's Rust static library (`native/trame` -> `trame_native.lib` on Windows, `libtrame_native.a` on Linux) bundles text shaping, Mermaid, AccessKit (Windows), WebP, PDF, file search, and JPEG decoding. Cold fat-LTO builds take 7 minutes on Linux and 20 minutes on Windows, so every build path avoids compiling Rust unless `native/` actually changed.

## Source stamp

The canonical source stamp (`native_source_stamp`, `STAMP`) is the SHA-256 of every `src/**`, `Cargo.toml`, and `Cargo.lock` across the eight crates under `native/` (sorted by path) followed by the OS default feature list (`NATIVE_DEFAULT`). Because it excludes `tools/trame/native.fm` and machine paths, the same 64-hex stamp is produced by:

- `flake.nix` (`packages.x86_64-linux.native`, restricted to `./native` via `lib.fileset`)
- `tk native_package` (GitHub Release archives)
- `tk build_native` on any developer or CI machine

Because `trame_native` is a static archive, an archive compiled with all OS default features satisfies any downstream program that requests a subset (`-features:text,mermaid`), since the linker pulls only referenced symbols.

## Four-tier resolution (`tk build_native`)

1. **`TRAME_NATIVE_PREBUILT`**: If set (e.g. a Nix store path from `nix build .#native`) and its `STAMP` matches the current `native/` source stamp, copy its archive into `build/native/` and write `STAMP`.
2. **Local `build/native/`**: If the existing library and `STAMP` match the current sources (and requested profile), skip compilation.
3. **GitHub Release auto-fetch**: Unless `-force`, `TRAME_NATIVE_BUILD_LOCAL=1`, or an explicit non-release
   profile is set, try the current release. A tag can exist before its checksum arrives. Only in that case,
   try the preceding release from the checkout's changelog once. Verify the SHA-256 and the embedded
   stamp against the current sources. Never substitute another archive after a verification failure.
4. **Local `cargo build`**: Compile locally with `--release` (fat LTO, `codegen-units = 1` for shipping releases) or `--profile ci` (`lto = false`, `codegen-units = 16` for CI and non-release development builds via `-profile:ci` / `-fallback-profile:ci` / `TRAME_NATIVE_PROFILE=ci`). On Windows, `llvm-nm --defined-only -A` locates every archive member defining `rust_eh_personality` so symbol renaming works both with and without fat LTO.

## Release archives and glibc floor

- **Windows**: `release.yml` builds `trame-native-windows-x64.zip` (`trame_native.lib` + `STAMP`) and `.sha256` with `TRAME_NATIVE_BUILD_LOCAL=1` and full release fat LTO.
- **Linux**: `release.yml` compiles `libtrame_native.a` inside `debian:bookworm` (glibc 2.36) so the static archive links on Ubuntu 22.04+, Debian 12+, NixOS, Arch, and Fedora without newer glibc symbol dependencies, then packages `trame-native-linux-x64.tar.gz` (`libtrame_native.a` + `STAMP`) and `.sha256`.
- **Nix**: `ci.yml` builds and pushes `.#formula`, `.#shokado`, `.#native`, `.#test-fonts`, and `devShells.default` to `https://cache.froment.software` so Nix flakes reuse exact store paths without building Rust.

## The part vt: libghostty-vt

`trame:vt`'s emulation is Ghostty's, a Zig library: `tk build_native -features:vt` makes `libghostty-vt.a`
(`ghostty-vt-static.lib`) beside `trame_native` in `build/native` (tools/trame/native_vt.fm).

- **Its own library, not a part of trame_native.** Zig builds it, not cargo: one archive would tie a change of a crate to a
  rebuild of Ghostty, and the reverse. A program links both: Zig's `compiler_rt` and Rust's `compiler_builtins` define the
  same builtins. Linux takes them once already (`--allow-multiple-definition`). Windows does not: see the next point.
- **Windows: the program links a copy of the Rust library without the builtins libghostty-vt defines**
  (`toolbox.vt_dedup`, after the program's `prepare`, before every compiler command of a program with `Feature.Vt`). LLVM writes these builtins in COFF as weak
  externals (`.weak.<symbol>.default` records): radlink refuses the second one (Error 024) and link.exe stops (LNK1227),
  `/FORCE:MULTIPLE` or not. The rule, Tower's (where it was found): a `compiler_builtins-*` member of the
  Rust library goes when one of its symbols is one of libghostty-vt's, constant pools (`__xmm@`, `__real@`...), weak
  aliases and `__imp_` aside. libghostty-vt keeps its `compiler_rt.obj`: one object of every builtin, which it needs
  (`__extendxftf2`) and which cannot be split. The libraries: the toolkit's `trame_native.lib` when the program links its
  Rust parts, else the program's own (`Link.rust_libs`, with `native_carried`).
  - **The archive is written by the toolbox**, not by `lib.exe /REMOVE`: no tool of MSVC's to find on the path, and the
    step and its test run on Linux too. Both linker members are written again (the first in big-endian, the second
    sorted by name), the long names kept as they are; an archive with members it does not know (`/<ECSYMBOLS>/`) is
    refused, not guessed.
  - **Every entry of the symbol table stays but those of the members taken out**, its member found by its offset and
    moved to where that member now starts. Never by its name: the members of an import library all bear the DLL's name
    (windows-sys's and std's short import objects, `__NULL_IMPORT_DESCRIPTOR`, `<dll>_NULL_THUNK_DATA`). By the name,
    0.380.1 pointed each of their symbols at the first member of that name, and radlink found no `__imp_ProcessPrng`.
    The second linker member must name as many symbols as the first, else the archive is refused.
  - **A copy, never the library itself.** The original stays as cargo, the release archive or Nix made it, byte for
    byte. A CI cache keyed on the Rust library's inputs then holds what those inputs make, whatever vt_dedup's version.
    In place (0.381.0 and before), the cache stored the stripped file, and its key had to name vt_dedup's code too.
  - **The copy is the program's `build/vt_dedup/<name>.lib`**, beside `<name>.stamp`. It is a product of the
    program's build: it depends on libghostty-vt and on the strip rule too, not only on the Rust sources. The toolkit's
    `build/native` stays the cache of the Rust build, and a checkout of the toolkit shared by programs is not written.
    The copy keeps the original's file name: the linker's messages name a library the reader knows.
  - **Its stamp: the SHA-256 of `VT_DEDUP_VERSION`, of the Rust library and of libghostty-vt**, content hashes as every
    stamp of the toolbox, not times. The same stamp: nothing is written. Else the copy goes to a sibling temp file, the
    stamp is removed, the temp file is renamed over the copy, then the stamp is written. A build stopped halfway leaves
    a copy without a stamp, which the next build writes again; never a stamp beside a copy it does not describe. A
    change of the strip rule raises `VT_DEDUP_VERSION`.
  - **The link names the copy through a define and a collection.** Formula gives the linker each foreign import as a full
    path, so a library path (`/LIBPATH`) cannot stand in for it, and a foreign import refuses an absolute path. Each
    foreign import of a Rust library reads its path from a define named after the file, `<STEM>_LIB` (`TRAME_NATIVE_LIB`,
    `TOWER_NATIVE_LIB`), whose default is the original's relative path. For each copy made, `windows_flags` gives
    `-collection:trame_vt_dedup=<absolute build/vt_dedup>` and `-define:<STEM>_LIB=trame_vt_dedup:<name>.lib`. A collection
    path is the one path a define can give that resolves the same from every package. Without `Feature.Vt`, on Linux,
    or in a build command without `windows_flags`, the original links as before.
  - **A program's own library (`Link.rust_libs`) reads its define the same way.** If it does not, Formula warns that the
    define is unused and the link stops on the builtins (LNK1227).
  - **An executable that links the copy links libghostty-vt too**: the builtins taken out are there only. Only the
    program's own build commands get `windows_flags`. The thumbnail provider (`thumbnailer_command`) links the
    original, whose builtins are whole, and needs no `trame:vt`; one that imported `trame:vt` would link both and fail.
  - **No `/FORCE:MULTIPLE` with `Feature.Vt`.** It covers only strong duplicates, and the builtins are the only
    duplicates of the two libraries; Tower links without it since the strip. Kept, it would hide a real duplicate
    and make link.exe warn that the image may not run (LNK4088). `Link.force_multiple` stays for a program that wants it.
- **Its stamp is its pin** (`VT_STAMP`: `ghostty <commit> zig <version> <target> ReleaseFast`): no source of it is in this
  repository to hash. A new commit or Zig is a new stamp.
- **The same four tiers**, with its own files: `TRAME_NATIVE_PREBUILT`'s `lib/libghostty-vt.a` and `lib/VT_STAMP`, then
  `build/native`, then the release archive `trame-vt-<os>-x64` (its `.sha256`, its `VT_STAMP`), then Zig in `build/vt`. A
  separate archive: a program that needs only one of the libraries downloads only that one, and each is checked by its
  own stamp.
- **Nix:** `.#vt` builds it from the same commit with Zig 0.17.0 pinned by its release's SHA-256 (nixpkgs 26.05 has no
  Zig 0.17); Ghostty's Zig packages are one fixed-output derivation. `.#native` joins `.#native-rust` and `.#vt`: one
  `TRAME_NATIVE_PREBUILT` serves both, and a change of one rebuilds only that one.
- **Linux release:** built on the runner, not in debian:bookworm: Zig targets `x86_64-linux-gnu` with its own glibc
  headers, so the archive does not depend on the build machine's glibc.

## Refused

- Skipping `STAMP` verification on downloaded archives: an unreleased edit to `native/` on a branch still carries the last released `ui.VERSION` and must never link a stale archive silently.
- Putting `.#native` inside `devShells.default`: developers editing `native/` locally would block on a sandboxed Nix Rust rebuild just to enter `nix develop`.
- Keeping fat LTO in CI/dev builds: fat LTO costs 10x wall-clock time on Windows for zero correctness benefit in tests.
- libghostty-vt inside `libtrame_native.a` (a Rust crate that builds it through Zig): cargo would run Zig at each build of
  the crates, and the stamp of the Rust sources would say nothing of Ghostty's pin.
- Removing `compiler_rt.obj` from libghostty-vt instead of members of the Rust library: it is one object with every
  builtin, some of which (`__extendxftf2`) Rust's `compiler_builtins` does not define.
- Stripping the Rust library in place: a build input changed by a later step. A cache of the library keyed on its
  sources stored the stripped file, so its key had to name vt_dedup's code too, and a fresh library and a stripped one
  bore the same name and stamp.
- The copy named in `-extra-linker-flags`: the original stays on the line through its foreign import, with its
  builtins, and which one the linker takes a member from depends on the order of the line.
- A define with a path relative to the importing file: the toolbox does not know where a program's import is, and two
  drives have no relative path.
- Zig from a second, unstable nixpkgs input: the flake keeps one nixpkgs; Zig's own release, pinned as `tk` pins it, is
  the same binary on every path.
