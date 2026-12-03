package machine

import "core:testing"

// formula_modules_scenario_steps covers Formula boot verification, real
// Formula-compiled `src/modules/system/` boot services, wired record streams,
// multi-import modules (`agenda` + `replace`, `imports`), isolated and direct
// console calls across `math`, `calendar`, `calendar_fixed`, `calendar_changed`,
// and `ghostty_vt`, error record reporting, and clean shutdown.
@(test)
formula_modules_scenario_steps_cover_real_modules :: proc(t: ^testing.T) {
	steps := formula_modules_scenario_steps()
	testing.expect(t, len(steps) >= 60, "scenario covers boot, system services, multi-import modules, console modules, and shutdown")

	has_boot_verified := false
	has_compositor := false
	has_terminal := false
	has_settings := false
	has_disk_processes := false
	has_devices := false
	has_principals := false
	has_block := false
	has_wiring := false
	has_input := false
	has_date := false
	has_start_policy := false
	has_wired_writer := false
	has_wired_reader := false
	has_agenda_replace := false
	has_imports_launch := false
	has_clock_launch := false
	has_notes_launch := false
	has_files_launch := false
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
		case step.kind == .Wait && step.text == "compositor: first frame":
			has_compositor = true
		case step.kind == .Wait && step.text == "terminal: ok, console writes in a ring of ":
			has_terminal = true
		case step.kind == .Wait && step.text == "settings: the boot pass: no settings kept: the defaults: ":
			has_settings = true
		case step.kind == .Wait && step.text == "disk_processes: ready":
			has_disk_processes = true
		case step.kind == .Wait && step.text == "devices: ready, known identities ":
			has_devices = true
		case step.kind == .Wait && step.text == "principals: ready with ":
			has_principals = true
		case step.kind == .Wait && step.text == "block: ok, ":
			has_block = true
		case step.kind == .Wait && step.text == "wiring: ready, read-only boot image ":
			has_wiring = true
		case step.kind == .Wait && step.text == "input: ok, the mouse has ":
			has_input = true
		case step.kind == .Wait && step.text == "date: ok, ":
			has_date = true
		case step.kind == .Wait && step.text == "start_policy: each needed row runs: the machine is usable":
			has_start_policy = true
		case step.kind == .Wait && step.text == "wired_writer: wrote 16 numbers to 1 reader, and ended numbers":
			has_wired_writer = true
		case step.kind == .Wait && step.text == "wired_reader: read the joined record of 0, the 16 numbers of wired_writer in order, and a clean end":
			has_wired_reader = true
		case step.kind == .Type && step.text == `replace("calendar", "calendar_fixed")`:
			has_agenda_replace = true
		case step.kind == .Launch && step.text == "imports":
			has_imports_launch = true
		case step.kind == .Launch && step.text == "clock":
			has_clock_launch = true
		case step.kind == .Launch && step.text == "notes":
			has_notes_launch = true
		case step.kind == .Launch && step.text == "files":
			has_files_launch = true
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
	testing.expect(t, has_compositor, "verifies Formula-compiled compositor display service")
	testing.expect(t, has_terminal, "verifies Formula-compiled terminal service")
	testing.expect(t, has_settings, "verifies Formula-compiled settings service")
	testing.expect(t, has_disk_processes, "verifies Formula-compiled disk_processes service")
	testing.expect(t, has_devices, "verifies Formula-compiled devices system service")
	testing.expect(t, has_principals, "verifies Formula-compiled principals system service")
	testing.expect(t, has_block, "verifies Formula-compiled block system service")
	testing.expect(t, has_wiring, "verifies Formula-compiled wiring system service")
	testing.expect(t, has_input, "verifies Formula-compiled input system service")
	testing.expect(t, has_date, "verifies Formula-compiled date system service")
	testing.expect(t, has_start_policy, "verifies Formula-compiled start_policy system service")
	testing.expect(t, has_wired_writer, "verifies Formula-compiled wired_writer record stream")
	testing.expect(t, has_wired_reader, "verifies Formula-compiled wired_reader record stream")
	testing.expect(t, has_agenda_replace, "verifies Formula-compiled agenda with live calendar replacement")
	testing.expect(t, has_imports_launch, "verifies Formula-compiled imports inside 256 KiB stack")
	testing.expect(t, has_clock_launch, "verifies Formula-compiled multi-import clock GUI module")
	testing.expect(t, has_notes_launch, "verifies Formula-compiled notes application")
	testing.expect(t, has_files_launch, "verifies Formula-compiled files application")
	testing.expect(t, has_math_isolate, "isolates real math module")
	testing.expect(t, has_math_roman, "verifies math.roman + math.reverse output")
	testing.expect(t, has_math_error, "verifies math.square_root error record")
	testing.expect(t, has_calendar, "loads real calendar module")
	testing.expect(t, has_calendar_fixed, "isolates real calendar_fixed module")
	testing.expect(t, has_calendar_changed, "loads real calendar_changed module")
	testing.expect(t, has_ghostty_vt, "isolates real ghostty_vt module")
	testing.expect(t, has_shutdown, "verifies clean shutdown")
}
