#+build !freestanding
#+build !modus
package disk_process

import "core:testing"

// The budget of the disk processes takes half of the free pages of the
// root service past the reserves, up to its ceiling, and is not made
// below the floor of the process that asks.
@(test)
the_budget_of_the_disk_processes_is_a_ceiling :: proc(t: ^testing.T) {
	ceiling := PROCESSES_BUDGET.pages
	cases := [?]struct {
		held, reserved, floor: u64,
		pages:                 u64,
		fits:                  bool,
	} {
		// Refusals first: nothing held, a floor one page past the half,
		// reserves that hold everything, an odd last page.
		{0, 0, 0, 0, false},
		{0, 0, 119, 0, false},
		{1, 0, 0, 0, false},
		{238, 0, 120, 119, false},
		{100_000, 100_000, 1, 0, false},
		{100_000, max(u64), 1, 0, false},
		{30_000, 20_000, 5_001, 5_000, false},
		// The floor exactly at the half, and less than the plan: the half.
		{238, 0, 119, 119, true},
		{28_914, 0, 119, 14_457, true},
		{30_000, 20_000, 5_000, 5_000, true},
		// The root service holds exactly the ceiling: half of it.
		{ceiling, 0, 119, ceiling / 2, true},
		// Exactly twice the ceiling, one page less, and more: the ceiling holds.
		{2 * ceiling, 0, 119, ceiling, true},
		{2 * ceiling - 1, 0, 119, ceiling - 1, true},
		{2 * ceiling + 1, 0, 119, ceiling, true},
		{max(u64), 0, 119, ceiling, true},
		// A floor above the ceiling never fits.
		{max(u64), 0, ceiling + 1, ceiling, false},
	}
	for item in cases {
		pages, fits := processes_budget_pages(ceiling, item.held, item.reserved, item.floor)
		testing.expectf(t, pages == item.pages && fits == item.fits, "held %d, reserved %d, floor %d: %d pages, fits %v; want %d, %v", item.held, item.reserved, item.floor, pages, fits, item.pages, item.fits)
	}
}
