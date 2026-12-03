package machine

import "core:fmt"
import "core:strings"
import "core:testing"

// formula_boot_scenario_steps generates the full boot verification, HTTP
// module_files receive, isolated call host execution (asserting 42), and clean
// shutdown sequence with no leaked strings.
@(test)
formula_boot_scenario_steps_cover_boot_and_first_module :: proc(t: ^testing.T) {
	owned := make([dynamic]string)
	defer {
		for text in owned {
			delete(text)
		}
		delete(owned)
	}
	sample_hash := strings.repeat("a", 64, context.temp_allocator)
	steps := formula_boot_scenario_steps(8192, sample_hash, &owned)
	testing.expect(t, len(steps) >= 20, "scenario includes boot, module_files receive, isolate_memory, call, and shutdown")

	has_boot_verified := false
	has_receive := false
	has_stored := false
	has_isolate := false
	has_call_answer := false
	has_expected_42 := false
	has_shutdown := false
	expected_stored := fmt.tprintf("8192 bytes, the BLAKE3 hash of its bytes %s", sample_hash)
	for step in steps {
		switch {
		case step.kind == .Wait && step.text == "boot program: the kernel and each module and resource have the hash of the system description":
			has_boot_verified = true
		case step.kind == .Type && step.text == `module_files.receive("answer", "/answer.module")`:
			has_receive = true
		case step.kind == .Wait && strings.contains(step.text, expected_stored):
			has_stored = true
		case step.kind == .Type && step.text == `a = isolate_memory("answer", f, n)`:
			has_isolate = true
		case step.kind == .Type && step.text == "a.answer()":
			has_call_answer = true
		case step.kind == .Wait && step.text == "[console] 42":
			has_expected_42 = true
		case step.kind == .Wait && step.text == "kernel: the machine stops with code 0":
			has_shutdown = true
		}
	}
	testing.expect(t, has_boot_verified, "verifies Ed25519 and BLAKE3 boot checks")
	testing.expect(t, has_receive, "fetches answer.module over HTTP via module_files")
	testing.expect(t, has_stored, "verifies stored byte count and BLAKE3 hash")
	testing.expect(t, has_isolate, "isolates answer.module in a call host")
	testing.expect(t, has_call_answer, "calls exported answer() procedure")
	testing.expect(t, has_expected_42, "asserts return value 42")
	testing.expect(t, has_shutdown, "asserts clean shutdown")
}
