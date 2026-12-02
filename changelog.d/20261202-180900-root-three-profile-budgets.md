type: Changed

**Three-profile root budgets and elastic applications**: The root service now separates strict system services (`limit == reserved`), elastic system services directly under root, and interactive applications, sessions, and disk processes under an elastic `apps` container capped below machine headroom. Applications grow and shrink arenas directly through `Memory_Commit` and `Memory_Decommit`, replacing `Budget_Grow`, `start(name, "unbounded")`, and Shift+Enter unbounded start.
