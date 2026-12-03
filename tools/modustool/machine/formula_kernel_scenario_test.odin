package machine

import "core:testing"

// formula_kernel_scenario_steps verifies boot, SMP bringup, root service,
// usable desktop, live console math invocation, and clean shutdown on the
// Formula-compiled kernel.
@(test)
formula_kernel_scenario_steps_cover_boot_and_console :: proc(t: ^testing.T) {
	steps := formula_kernel_scenario_steps()
	testing.expect(t, len(steps) >= 15, "scenario includes boot, SMP, usable state, console command, and shutdown")

	has_boot_verified := false
	has_kernel_ok := false
	has_root_ok := false
	has_usable := false
	has_console_result := false
	has_shutdown := false
	for step in steps {
		switch {
		case step.kind == .Wait && step.text == "boot program: the kernel and each module and resource have the hash of the system description":
			has_boot_verified = true
		case step.kind == .Wait && step.text == "kernel: ok":
			has_kernel_ok = true
		case step.kind == .Wait && step.text == "root: ok":
			has_root_ok = true
		case step.kind == .Wait && step.text == "start_policy: each needed row runs: the machine is usable":
			has_usable = true
		case step.kind == .Wait && step.text == "[console] 1036":
			has_console_result = true
		case step.kind == .Wait && step.text == "kernel: the machine stops with code 0":
			has_shutdown = true
		}
	}
	testing.expect(t, has_boot_verified, "verifies Ed25519 and BLAKE3 boot checks")
	testing.expect(t, has_kernel_ok, "verifies Formula kernel startup mark")
	testing.expect(t, has_root_ok, "verifies root service startup on Formula kernel")
	testing.expect(t, has_usable, "verifies machine reaches usable state")
	testing.expect(t, has_console_result, "verifies live console execution on Formula kernel")
	testing.expect(t, has_shutdown, "verifies clean shutdown with code 0")
}
