package machine

import "core:testing"

// formula_modules_scenario_steps covers Formula boot verification, isolated and
// direct calls across `math`, `calendar`, `calendar_fixed`, `calendar_changed`,
// and `ghostty_vt`, error record reporting, and clean shutdown.
@(test)
formula_modules_scenario_steps_cover_real_modules :: proc(t: ^testing.T) {
	steps := formula_modules_scenario_steps()
	testing.expect(t, len(steps) >= 40, "scenario covers boot, all real Formula modules, and shutdown")

	has_boot_verified := false
	has_math_isolate := false
	has_math_roman := false
	has_math_error := false
	has_calendar := false
	has_calendar_fixed := false
	has_calendar_changed := false
	has_ghostty_vt := false
	has_shutdown := false
	for step in steps {
		switch {
		case step.kind == .Wait && step.text == "boot program: the kernel and each module and resource have the hash of the system description":
			has_boot_verified = true
		case step.kind == .Type && step.text == `m = isolate("math")`:
			has_math_isolate = true
		case step.kind == .Wait && step.text == "[console] IVXXMMXV":
			has_math_roman = true
		case step.kind == .Wait && step.text == "[console] error: m.square_root: the argument value has -4; it must have at least 0":
			has_math_error = true
		case step.kind == .Type && step.text == `c = load("calendar")`:
			has_calendar = true
		case step.kind == .Type && step.text == `cf = isolate("calendar_fixed")`:
			has_calendar_fixed = true
		case step.kind == .Type && step.text == `cc = load("calendar_changed")`:
			has_calendar_changed = true
		case step.kind == .Type && step.text == `vt = isolate("ghostty_vt")`:
			has_ghostty_vt = true
		case step.kind == .Wait && step.text == "kernel: the machine stops with code 0":
			has_shutdown = true
		}
	}
	testing.expect(t, has_boot_verified, "verifies Ed25519 and BLAKE3 boot checks")
	testing.expect(t, has_math_isolate, "isolates real math module")
	testing.expect(t, has_math_roman, "verifies math.roman + math.reverse output")
	testing.expect(t, has_math_error, "verifies math.square_root error record")
	testing.expect(t, has_calendar, "loads real calendar module")
	testing.expect(t, has_calendar_fixed, "isolates real calendar_fixed module")
	testing.expect(t, has_calendar_changed, "loads real calendar_changed module")
	testing.expect(t, has_ghostty_vt, "isolates real ghostty_vt module")
	testing.expect(t, has_shutdown, "verifies clean shutdown")
}
