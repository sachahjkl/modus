type: Added

**Prebuilt Nix toolchain binary cache and instant `nix run .#try` VM launcher.** `flake.nix` now advertises the public Nix binary cache at `https://cache.froment.software`, to which each secret-free CI job pushes what it builds, so developers and CI jobs download prebuilt LLVM, Odin, QEMU, and OVMF derivations instead of compiling them from source, `nix run github:sachahjkl/modus` downloads `modustool`, and exposes `apps.x86_64-linux.try` to download, Ed25519-verify, and boot the latest signed release image in stock Nixpkgs QEMU without building any compiler.
