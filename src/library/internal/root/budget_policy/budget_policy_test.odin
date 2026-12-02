#+build !freestanding
#+build !modus
package budget_policy

import "core:os"
import "core:testing"
import "modus:contract/root_plan_values"

@(test)
every_system_module_is_classified_and_disjoint :: proc(t: ^testing.T) {
	// Strict and elastic lists must be disjoint.
	for s in STRICT_SYSTEM_MODULES {
		for e in ELASTIC_SYSTEM_MODULES {
			testing.expectf(t, s != e, "%s appears in both STRICT_SYSTEM_MODULES and ELASTIC_SYSTEM_MODULES", s)
		}
	}
	// Every directory in src/modules/system/ must appear in STRICT or ELASTIC.
	entries, err := os.read_all_directory_by_path("src/modules/system", context.temp_allocator)
	if !testing.expect(t, err == nil, "src/modules/system is readable") {
		return
	}
	for entry in entries {
		if entry.type != .Directory {
			continue
		}
		testing.expectf(t, is_system_module(entry.name), "system module %s is not classified in budget_policy", entry.name)
	}
	// Applications and demonstrations must classify as App.
	for folder in ([2]string{"src/modules/applications", "src/modules/demonstrations"}) {
		app_entries, app_err := os.read_all_directory_by_path(folder, context.temp_allocator)
		if !testing.expectf(t, app_err == nil, "%s is readable", folder) {
			continue
		}
		for entry in app_entries {
			if entry.type != .Directory {
				continue
			}
			testing.expectf(t, profile_of(entry.name) == .App, "non-system module %s classified as system", entry.name)
		}
	}
}

@(test)
apps_limit_preserves_system_headroom :: proc(t: ^testing.T) {
	// 1 GiB machine (~252,000 pages): default 20% headroom leaves ~201,551 pages for apps,
	// keeping ~50,449 pages (> 128 MiB floor) strictly outside apps.
	ONE_GIB :: u64(252_000)
	lim := apps_limit_of(ONE_GIB, root_plan_values.SYSTEM_HEADROOM_PARTS_DEFAULT)
	testing.expect(t, lim > 190_000 && lim < 210_000)
	testing.expect(t, ONE_GIB - lim >= SYSTEM_HEADROOM_MIN_PAGES)

	// Small headroom percentage still enforces the 128 MiB minimum floor on 1 GiB.
	lim_min := apps_limit_of(ONE_GIB, 16)
	testing.expect_value(t, ONE_GIB - lim_min, SYSTEM_HEADROOM_MIN_PAGES)

	// Tiny machine (e.g. 16 MiB = 4096 pages) caps headroom at half, never underflows.
	lim_small := apps_limit_of(4096, root_plan_values.SYSTEM_HEADROOM_PARTS_DEFAULT)
	testing.expect_value(t, lim_small, u64(2048))
}

@(test)
process_bounds_follow_the_three_profiles :: proc(t: ^testing.T) {
	// Strict system service: reserved == limit == floor even if plan/parent are larger.
	r, l := process_bounds_of(.Strict_System, 500, 4000, 1000, 200_000, false)
	testing.expect(t, r == 500 && l == 500)

	// Elastic system service without plan row uses default_elastic_limit, reserving only floor.
	r, l = process_bounds_of(.Elastic_System, 500, 0, 1024, 200_000, false)
	testing.expect(t, r == 500 && l == 1024)

	// Elastic system service with plan row uses planned_limit, capped by parent_limit.
	r, l = process_bounds_of(.Elastic_System, 500, 64_000, 1024, 200_000, false)
	testing.expect(t, r == 500 && l == 64_000)

	// App without plan row gets reserved = floor and limit = apps.limit.
	r, l = process_bounds_of(.App, 300, 0, 1024, 200_000, false)
	testing.expect(t, r == 300 && l == 200_000)

	// App with tighter plan ceiling gets capped at planned_limit.
	r, l = process_bounds_of(.App, 300, 16_384, 1024, 200_000, false)
	testing.expect(t, r == 300 && l == 16_384)

	// Explicit strict override forces limit == reserved on any profile.
	r, l = process_bounds_of(.App, 300, 16_384, 1024, 200_000, true)
	testing.expect(t, r == 300 && l == 300)
}
