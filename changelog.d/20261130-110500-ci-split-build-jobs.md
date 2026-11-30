type: Fixed

**CI and release workflows split heavy builds across separate runners.** `systemBuild`, host tests, and `reproducibleCheck` now run in separate `--max-jobs 1` GitHub Actions jobs instead of competing inside one 16 GB runner, preventing OOM kills when a commit rebuilds the system, and `ci.yml` ignores `v*` tag pushes already checked by `release.yml`.
