package machine

import "core:testing"
import "modustool:build"

// formula_all_scenario_steps covers 100% Formula boot verification, Formula
// kernel and SMP bringup, Formula root and system services, GUI applications
// (`imports`, `clock`, `notes`, `files`), console calls (`math`, `agenda` +
// `replace("calendar", "calendar_fixed")`, `ghostty_vt`), and clean shutdown.
@(test)
formula_all_scenario_steps_cover_full_formula_os :: proc(t: ^testing.T) {
	steps := formula_all_scenario_steps()
	testing.expect(t, len(steps) >= 60, "scenario covers full 100% Formula boot, services, GUI apps, console calls, and shutdown")

	has_boot_started := false
	has_boot_verified := false
	has_boot_ok := false
	has_kernel_ok := false
	has_smp := false
	has_root_ok := false
	has_compositor_ok := false
	has_compositor_frame := false
	has_storage_ok := false
	has_usable := false
	has_imports_launch := false
	has_imports_ok := false
	has_clock_launch := false
	has_clock_ok := false
	has_notes_launch := false
	has_notes_ok := false
	has_files_launch := false
	has_files_ok := false
	has_math_result := false
	has_agenda_replace := false
	has_ghostty_vt := false
	has_shutdown := false
	for step in steps {
		switch {
		case step.kind == .Wait && step.text == "boot program: started":
			has_boot_started = true
		case step.kind == .Wait && step.text == "boot program: the kernel and each module and resource have the hash of the system description":
			has_boot_verified = true
		case step.kind == .Wait && step.text == "boot program: ok":
			has_boot_ok = true
		case step.kind == .Wait && step.text == "kernel: ok":
			has_kernel_ok = true
		case step.kind == .Wait && step.text == "kernel: boot: kernel: other processors: ":
			has_smp = true
		case step.kind == .Wait && step.text == "root: ok":
			has_root_ok = true
		case step.kind == .Wait && step.text == "compositor: ok ":
			has_compositor_ok = true
		case step.kind == .Wait && step.text == "compositor: first frame":
			has_compositor_frame = true
		case step.kind == .Wait && step.text == "storage: ok, a new disk: ":
			has_storage_ok = true
		case step.kind == .Wait && step.text == "start_policy: each needed row runs: the machine is usable":
			has_usable = true
		case step.kind == .Launch && step.text == "imports":
			has_imports_launch = true
		case step.kind == .Wait && step.text == "imports: ok, 12 cases":
			has_imports_ok = true
		case step.kind == .Launch && step.text == "clock":
			has_clock_launch = true
		case step.kind == .Wait && step.text == "clock: ok, the first frame is drawn":
			has_clock_ok = true
		case step.kind == .Launch && step.text == "notes":
			has_notes_launch = true
		case step.kind == .Wait && step.text == "notes: ok, the first picture is presented":
			has_notes_ok = true
		case step.kind == .Launch && step.text == "files":
			has_files_launch = true
		case step.kind == .Wait && step.text == "files: first picture presented":
			has_files_ok = true
		case step.kind == .Wait && step.text == "[console] 1036":
			has_math_result = true
		case step.kind == .Type && step.text == `replace("calendar", "calendar_fixed")`:
			has_agenda_replace = true
		case step.kind == .Type && step.text == `vt = isolate("ghostty_vt")`:
			has_ghostty_vt = true
		case step.kind == .Wait && step.text == "kernel: the machine stops with code 0":
			has_shutdown = true
		}
	}
	testing.expect(t, has_boot_started, "verifies boot program start")
	testing.expect(t, has_boot_verified, "verifies Ed25519 and BLAKE3 boot checks")
	testing.expect(t, has_boot_ok, "verifies boot program ok")
	testing.expect(t, has_kernel_ok, "verifies Formula kernel startup")
	testing.expect(t, has_smp, "verifies SMP bringup")
	testing.expect(t, has_root_ok, "verifies Formula root service")
	testing.expect(t, has_compositor_ok, "verifies Formula compositor startup")
	testing.expect(t, has_compositor_frame, "verifies Formula compositor first frame")
	testing.expect(t, has_storage_ok, "verifies Formula storage service")
	testing.expect(t, has_usable, "verifies machine usable mark")
	testing.expect(t, has_imports_launch && has_imports_ok, "verifies Formula imports 12 cases")
	testing.expect(t, has_clock_launch && has_clock_ok, "verifies Formula clock first frame")
	testing.expect(t, has_notes_launch && has_notes_ok, "verifies Formula notes first picture")
	testing.expect(t, has_files_launch && has_files_ok, "verifies Formula files first picture")
	testing.expect(t, has_math_result, "verifies Formula math console result 1036")
	testing.expect(t, has_agenda_replace, "verifies Formula agenda + replace(calendar, calendar_fixed)")
	testing.expect(t, has_ghostty_vt, "verifies Formula ghostty_vt console execution")
	testing.expect(t, has_shutdown, "verifies clean shutdown with code 0")
}

// formula_all is registered in `test_parts` with its scenario runner and volume.
@(test)
formula_all_test_part_is_registered :: proc(t: ^testing.T) {
	part, found := test_part_find("formula_all")
	testing.expect(t, found, "formula_all test part exists in test_parts")
	if !found {
		return
	}
	testing.expect(t, part.run != nil, "formula_all test part registers its run procedure")
	testing.expect_value(t, len(part.volumes), 1)
	if len(part.volumes) == 1 {
		testing.expect_value(t, part.volumes[0], build.BOOT_VOLUME)
	}
	testing.expect_value(t, len(part.procedures), 1)
	if len(part.procedures) == 1 {
		testing.expect_value(t, part.procedures[0], "formula_all_tests_run")
	}
}
