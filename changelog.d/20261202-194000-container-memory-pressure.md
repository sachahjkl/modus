type: Added

**Container memory pressure word and desktop warning**: `Budget_Read` now supports `.Pressure_Page` (zero new kernel operations), returning a read-only shared page with an atomic pressure level word (`Normal`, `High`, `Critical` with hysteresis on non-reclaimable usage and reclaim exhaustion) that wakes `Word_Wait` subscribers on transitions. The root service monitors the `apps` container pressure page and notifies the desktop compositor on `Critical`.
