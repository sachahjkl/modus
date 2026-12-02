type: Added

**Synchronous purgeable memory (`Reclaimable` and `Pin`)**: `Memory_Commit` now supports `.Reclaimable` and `.Pin` on single-process `Uncommitted` objects with zero new kernel operations. Under memory pressure on an elastic container or machine limit, the kernel synchronously reclaims oldest reclaimable pages before latching refusal cooldown or failing an allocation, never reclaiming from strict (`limit == reserved`) budgets or letting applications reclaim from system services, and `.Pin` reports exact `(intact, discarded)` page counts.
