#+build !freestanding
#+build !modus
package memory_pressure

import "core:testing"

@(test)
memory_pressure_hysteresis_cycle :: proc(t: ^testing.T) {
	LIMIT :: u64(1000)

	// Rising: stays Normal through 79%, enters High at 80%, Critical at 95%.
	lvl := Level.Normal
	lvl = next_level(lvl, 0, LIMIT, false)
	testing.expect_value(t, lvl, Level.Normal)
	lvl = next_level(lvl, 700, LIMIT, false)
	testing.expect_value(t, lvl, Level.Normal)
	lvl = next_level(lvl, 799, LIMIT, false)
	testing.expect_value(t, lvl, Level.Normal)
	lvl = next_level(lvl, 800, LIMIT, false)
	testing.expect_value(t, lvl, Level.High)

	// Falling from High: stays High at 70%..79%, drops to Normal at 69%.
	lvl = next_level(lvl, 750, LIMIT, false)
	testing.expect_value(t, lvl, Level.High)
	lvl = next_level(lvl, 700, LIMIT, false)
	testing.expect_value(t, lvl, Level.High)
	lvl = next_level(lvl, 699, LIMIT, false)
	testing.expect_value(t, lvl, Level.Normal)

	// Rising straight to Critical at 95%.
	lvl = next_level(lvl, 950, LIMIT, false)
	testing.expect_value(t, lvl, Level.Critical)

	// Falling from Critical: stays Critical at 85%..94%, drops to High at 84%, Normal below 70%.
	lvl = next_level(lvl, 900, LIMIT, false)
	testing.expect_value(t, lvl, Level.Critical)
	lvl = next_level(lvl, 850, LIMIT, false)
	testing.expect_value(t, lvl, Level.Critical)
	lvl = next_level(lvl, 849, LIMIT, false)
	testing.expect_value(t, lvl, Level.High)
	lvl = next_level(lvl, 699, LIMIT, false)
	testing.expect_value(t, lvl, Level.Normal)

	// Direct Critical -> Normal drop when usage drops sharply below 70%.
	lvl = next_level(.Critical, 500, LIMIT, false)
	testing.expect_value(t, lvl, Level.Normal)

	// Reclaim exhausted forces Critical immediately even at low usage.
	lvl = next_level(.Normal, 400, LIMIT, true)
	testing.expect_value(t, lvl, Level.Critical)

	// Zero limit always returns Normal unless reclaim_exhausted.
	testing.expect_value(t, next_level(.High, 0, 0, false), Level.Normal)
	testing.expect_value(t, next_level(.Normal, 0, 0, true), Level.Critical)

	// Large 64-bit counts do not overflow.
	huge := u64(100) << 54
	testing.expect_value(t, next_level(.Normal, (huge / 100) * 80, huge, false), Level.High)
	testing.expect_value(t, next_level(.High, (huge / 100) * 95, huge, false), Level.Critical)
	testing.expect_value(t, next_level(.Critical, (huge / 100) * 69, huge, false), Level.Normal)
}
