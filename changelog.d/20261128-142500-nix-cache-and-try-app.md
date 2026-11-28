type: Added

**Prebuilt Nix toolchain binary cache and instant `nix run .#try` VM launcher.** `flake.nix` now advertises the public Nix binary cache at `https://cache.homelab.sacha.house` (populated through `packages.x86_64-linux.toolchain`) so developers and secret-free CI jobs download prebuilt LLVM, Odin, QEMU, and OVMF derivations instead of compiling them from source, and exposes `apps.x86_64-linux.try` to download, Ed25519-verify, and boot the latest signed release image in stock Nixpkgs QEMU without building any compiler.
