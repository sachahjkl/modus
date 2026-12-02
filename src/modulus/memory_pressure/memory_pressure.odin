// Pure container memory pressure state machine with hysteresis
// (src/md/features/module_budget_request.md).
//
// Pressure is computed from non-reclaimable pages in a budget's subtree
// against its page ceiling `limit`:
//   - Normal (0):   drops from High or Critical below 70%
//   - High (1):     enters at or above 80%; drops from Critical below 85%
//   - Critical (2): enters at or above 95% or when synchronous reclaim is
//                   exhausted on this budget
//
// This package holds no global state and imports nothing, so every rule runs
// under host tests and in the freestanding x86-64 and wasm64p32 kernels.
package memory_pressure

// Container memory pressure state matching `operation.Memory_Pressure_Level`.
Level :: enum u32 {
	Normal   = 0,
	High     = 1,
	Critical = 2,
}

NORMAL_EXIT_PERCENT :: u64(70)
HIGH_ENTER_PERCENT :: u64(80)
CRITICAL_EXIT_PERCENT :: u64(85)
CRITICAL_ENTER_PERCENT :: u64(95)

// at_least_percent reports whether `used / limit >= pct / 100` without overflow.
@(private = "file")
at_least_percent :: proc "contextless" (used, limit, pct: u64) -> bool {
	if limit == 0 {
		return false
	}
	return u128(used) * 100 >= u128(limit) * u128(pct)
}

// next_level computes the next pressure level from `current`, current
// `non_reclaimable` pages in the container subtree, container `limit`, and
// whether synchronous reclaim was just exhausted on this container.
next_level :: proc "contextless" (current: Level, non_reclaimable: u64, limit: u64, reclaim_exhausted: bool) -> Level {
	if reclaim_exhausted {
		return .Critical
	}
	if limit == 0 {
		return .Normal
	}
	used := min(non_reclaimable, limit)
	if at_least_percent(used, limit, CRITICAL_ENTER_PERCENT) {
		return .Critical
	}
	if !at_least_percent(used, limit, NORMAL_EXIT_PERCENT) {
		return .Normal
	}
	// Between 70% (inclusive) and 95% (exclusive): apply hysteresis.
	switch current {
	case .Normal:
		if at_least_percent(used, limit, HIGH_ENTER_PERCENT) {
			return .High
		}
		return .Normal
	case .High:
		return .High
	case .Critical:
		if !at_least_percent(used, limit, CRITICAL_EXIT_PERCENT) {
			return .High
		}
		return .Critical
	}
	return .Normal
}
