type: Changed

**Shard GitHub Actions machine tests across four parallel runners.** `flake.nix` exposes `systemBuild`, `bootSnapshot`, `hostChecks`, and four strided `machineShards` (`shard1`..`shard4`) on `checks.x86_64-linux.boot-test`, and `.github/workflows/ci.yml` splits checks into `static`, `build`, a 4-way `machines` matrix restoring the built Nix store cache, and a final `check` job while keeping local `nix flake check` unchanged.
