type: Fixed

**Intel `rdseed` retries in the `random` test and cross-CPU QMP boot-snapshot fallback.** The `random` machine test no longer requires zero transient `rdseed` underflow retries (which Intel hardware DRNG emits legitimately while collecting all 8 good 64-bit hardware entropy values), and `main_*` test shards now fall back cleanly to a cold boot when a substituted QMP snapshot was captured on another CPU vendor.
