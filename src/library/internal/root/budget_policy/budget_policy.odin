// Pure three-profile budget policy for the root service
// (src/md/features/module_budget_request.md):
//
// 1. Strict_System (`reserved = start_floor`, `limit = start_floor`, under root):
//    Secret-handling services (`unlock`, `tpm`) and fixed-memory drivers.
// 2. Elastic_System (`reserved = start_floor`, `limit = planned_limit`, under root):
//    Dynamic system services (`storage`, `compositor`, `wiring`, `powerbox`,
//    `network`, `remote`, `remote_display`, `console`, `recipes`, `debugger`,
//    `plans`, `collector`, `manual`, etc.).
// 3. App (`reserved = floor`, `limit = apps.limit` or tighter plan cap, under apps):
//    Interactive applications, demonstrations, tests, and disk processes.
//
// This package allocates no memory and calls no kernel operation.
package budget_policy

import "modus:contract/root_plan_values"

// Three root-managed budget profiles.
Profile :: enum u8 {
	Strict_System  = 0,
	Elastic_System = 1,
	App            = 2,
}

// Minimum system headroom held outside the `apps` container ceiling (128 MiB)
// so recovery and system tools (`unlock`, `console`, `monitor`, `debugger`)
// start on a 1 GiB machine even when applications exhaust `apps`.
SYSTEM_HEADROOM_MIN_PAGES :: u64(32_768)

// Strict system modules: secret-handling services (zero shared pool, zero
// side-channel) and fixed-memory drivers whose working set stays static.
@(rodata)
STRICT_SYSTEM_MODULES := [?]string {
	"block",
	"boot",
	"date",
	"devices",
	"dom_terminal",
	"entropy",
	"frame",
	"gpu_device",
	"grid_terminal",
	"input",
	"iommu_device",
	"module_files",
	"pages",
	"serial_terminal",
	"sound",
	"terminal",
	"tpm",
	"unlock",
	"usb_hid",
	"usb_xhci",
}

// Elastic system modules: directly under root, reserving only `start_floor`
// at boot and growing elastically up to their planned limit from root's pool.
@(rodata)
ELASTIC_SYSTEM_MODULES := [?]string {
	"assemble",
	"c_builder",
	"c_compiler",
	"collector",
	"compositor",
	"console",
	"debugger",
	"debugger_window",
	"declaration_eval",
	"disk_processes",
	"edit",
	"guest_builder",
	"host",
	"inspect",
	"lexicons",
	"linux",
	"log",
	"manual",
	"monitor",
	"network",
	"plans",
	"powerbox",
	"principals",
	"recipes",
	"remote",
	"remote_display",
	"root",
	"settings",
	"start_policy",
	"storage",
	"wiring",
}

// profile_of classifies a boot-image module name into one of the three budget
// profiles. Disk processes always use .App (their name is untrusted).
profile_of :: proc "contextless" (name: string) -> Profile {
	for item in STRICT_SYSTEM_MODULES {
		if item == name {
			return .Strict_System
		}
	}
	for item in ELASTIC_SYSTEM_MODULES {
		if item == name {
			return .Elastic_System
		}
	}
	return .App
}

// is_system_module reports whether `name` belongs to Tier 1 (`src/modules/system/*`),
// which keeps the strict full start Floor and `system.ready()` peak check.
is_system_module :: proc "contextless" (name: string) -> bool {
	return profile_of(name) != .App
}

// apps_limit_of computes the page ceiling of the `apps` container from
// `machine_pages` and `headroom_parts` (parts of 1024 reserved outside `apps`,
// defaulting to root_plan_values.SYSTEM_HEADROOM_PARTS_DEFAULT).
apps_limit_of :: proc "contextless" (machine_pages: u64, headroom_parts: u64) -> u64 {
	if machine_pages <= 1 {
		return 0
	}
	parts := headroom_parts
	if parts == 0 || parts > root_plan_values.SYSTEM_HEADROOM_PARTS_MOST {
		parts = root_plan_values.SYSTEM_HEADROOM_PARTS_DEFAULT
	}
	scaled := u64((u128(machine_pages) * u128(parts)) / u128(root_plan_values.BUDGET_SHARE_PARTS_WHOLE))
	floor := min(SYSTEM_HEADROOM_MIN_PAGES, machine_pages / 2)
	headroom := max(scaled, floor)
	if headroom >= machine_pages {
		return 0
	}
	return machine_pages - headroom
}

// process_bounds_of resolves `(reserved, limit)` for a started process given
// its profile, start floor, optional plan limit (0 when none), default elastic
// limit (used for Elastic_System with no explicit plan row), parent container
// limit, and optional plan strict override (`budget_strict = 1`).
process_bounds_of :: proc "contextless" (
	profile: Profile,
	floor_pages: u64,
	planned_limit: u64,
	default_elastic_limit: u64,
	parent_limit: u64,
	strict_override: bool,
) -> (reserved: u64, limit: u64) {
	reserved = floor_pages
	if profile == .Strict_System || strict_override {
		return reserved, reserved
	}
	switch profile {
	case .Strict_System:
		return reserved, reserved
	case .Elastic_System:
		target := planned_limit != 0 ? planned_limit : default_elastic_limit
		limit = max(reserved, target)
		if parent_limit != 0 {
			limit = min(limit, max(reserved, parent_limit))
		}
		return reserved, limit
	case .App:
		if planned_limit != 0 {
			limit = max(reserved, planned_limit)
			if parent_limit != 0 {
				limit = min(limit, max(reserved, parent_limit))
			}
			return reserved, limit
		}
		return reserved, max(reserved, parent_limit)
	}
	return reserved, reserved
}
