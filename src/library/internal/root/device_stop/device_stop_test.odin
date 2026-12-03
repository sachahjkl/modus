#+build !freestanding
package device_stop

import "core:testing"
import "modus:contract/call_outcome"

// Sound_Device start decision: busy refuses first even if absence is reported,
// absent device starts without sound handles, present idle device starts the
// driver, and only Nothing_Has_That_Name permits a silent start after driver_start.
@(test)
sound_device_start_decision_handles_busy_absent_and_present :: proc(t: ^testing.T) {
	testing.expect_value(t, sound_device_start_decide(true, true), Sound_Device_Start_Action.Refuse_Busy)
	testing.expect_value(t, sound_device_start_decide(true, false), Sound_Device_Start_Action.Refuse_Busy)
	testing.expect_value(t, sound_device_start_decide(false, false), Sound_Device_Start_Action.Start_Without_Sound)
	testing.expect_value(t, sound_device_start_decide(false, true), Sound_Device_Start_Action.Start_Driver)

	for outcome in call_outcome.Call_Outcome {
		testing.expect_value(t, sound_device_driver_status_allows_silent(outcome), outcome == .Nothing_Has_That_Name)
	}
}

// Stopping a slot with no live process does nothing and leaves state untouched.
@(test)
stop_without_process_does_nothing :: proc(t: ^testing.T) {
	active := true
	actions := stop_decide(false, true, &active)
	testing.expect_value(t, actions, Stop_Actions{})
	testing.expect(t, active)

	actions_nil := stop_decide(false, true, nil)
	testing.expect_value(t, actions_nil, Stop_Actions{})
}

// A non-driver process stops without touching PCI Bus Master, and reap_decide
// schedules no device cleanup for it.
@(test)
non_driver_never_touches_bus_master :: proc(t: ^testing.T) {
	active := true
	stop := stop_decide(true, false, &active)
	testing.expect_value(t, stop, Stop_Actions{disable_bus_master_before_stop = false, stop_process = true})
	testing.expect(t, active)

	reap := reap_decide(false, &active)
	testing.expect_value(t, reap, Reap_Actions{})
	testing.expect(t, active)
}

// Stopping a live device service turns off Bus Master before Process_Stop,
// and neither a repeated stop nor the later reap turns it off a second time.
@(test)
device_service_turns_bus_master_off_before_stop :: proc(t: ^testing.T) {
	active := true
	first := stop_decide(true, true, &active)
	testing.expect_value(t, first, Stop_Actions{disable_bus_master_before_stop = true, stop_process = true})
	testing.expect(t, !active)

	second := stop_decide(true, true, &active)
	testing.expect_value(t, second, Stop_Actions{disable_bus_master_before_stop = false, stop_process = true})
	testing.expect(t, !active)

	reap := reap_decide(true, &active)
	testing.expect_value(t, reap, Reap_Actions{disable_bus_master = false, close_queues = true})
	testing.expect(t, !active)
}

// A device service that stopped on its own still gets Bus Master turned off
// during reap before its queue memory closes, and only once.
@(test)
self_stopped_device_service_turns_bus_master_off_at_reap :: proc(t: ^testing.T) {
	active := true
	first := reap_decide(true, &active)
	testing.expect_value(t, first, Reap_Actions{disable_bus_master = true, close_queues = true})
	testing.expect(t, !active)

	second := reap_decide(true, &active)
	testing.expect_value(t, second, Reap_Actions{disable_bus_master = false, close_queues = true})
}

// A nil state pointer is refused cleanly without crashing.
@(test)
nil_bus_master_pointer_is_safe :: proc(t: ^testing.T) {
	testing.expect_value(t, stop_decide(true, true, nil), Stop_Actions{disable_bus_master_before_stop = false, stop_process = true})
	testing.expect_value(t, reap_decide(true, nil), Reap_Actions{disable_bus_master = false, run_flr = false, close_queues = true})
	testing.expect_value(t, reap_decide(true, nil, true), Reap_Actions{disable_bus_master = false, run_flr = true, close_queues = true})
}

// FLR is scheduled at reap for FLR-capable drivers only, never for non-drivers.
@(test)
reap_schedules_flr_only_for_flr_capable_drivers :: proc(t: ^testing.T) {
	active := true
	testing.expect_value(t, reap_decide(false, &active, true), Reap_Actions{})
	testing.expect(t, active)

	// Managed stop cleared Bus Master first; reap runs FLR before closing DMA queues.
	stop := stop_decide(true, true, &active)
	testing.expect_value(t, stop, Stop_Actions{disable_bus_master_before_stop = true, stop_process = true})
	testing.expect_value(t, reap_decide(true, &active, true), Reap_Actions{disable_bus_master = false, run_flr = true, close_queues = true})

	// Self-stopped FLR-capable driver clears Bus Master, runs FLR, then closes queues.
	active = true
	testing.expect_value(t, reap_decide(true, &active, true), Reap_Actions{disable_bus_master = true, run_flr = true, close_queues = true})
	testing.expect(t, !active)
}

// Bounded restart backoff doubles delays up to RESTART_BACKOFF_MAX_MS,
// refuses starts before next_allowed_ms, stops permanently at
// RESTART_FAILURE_LIMIT, handles u64 timestamp saturation, and resets cleanly.
@(test)
restart_backoff_bounds_saturation_and_reset :: proc(t: ^testing.T) {
	// Nil pointer fails closed.
	testing.expect(t, !restart_backoff_can_start(nil, 0))
	delay, exhausted := restart_backoff_record_failure(nil, 0)
	testing.expect(t, delay == 0 && exhausted)

	state: Restart_Backoff
	testing.expect(t, restart_backoff_can_start(&state, 0))

	expected_delays := [?]u64{250, 500, 1000, 2000}
	now := u64(1000)
	for expected, idx in expected_delays {
		d, ex := restart_backoff_record_failure(&state, now)
		testing.expect_value(t, d, expected)
		testing.expect(t, !ex)
		testing.expect_value(t, state.consecutive_failures, u32(idx + 1))
		testing.expect(t, !restart_backoff_can_start(&state, now + expected - 1))
		testing.expect(t, restart_backoff_can_start(&state, now + expected))
		now += expected
	}

	// Fifth consecutive failure exhausts the backoff budget permanently.
	d_final, ex_final := restart_backoff_record_failure(&state, now)
	testing.expect_value(t, d_final, u64(0))
	testing.expect(t, ex_final)
	testing.expect(t, !restart_backoff_can_start(&state, max(u64)))
	// Repeated failure after exhaustion stays exhausted without wrapping.
	d_again, ex_again := restart_backoff_record_failure(&state, now)
	testing.expect(t, d_again == 0 && ex_again)

	// Reset restores clean startability; near-max(u64) timestamp saturates without wrap.
	restart_backoff_reset(&state)
	testing.expect(t, restart_backoff_can_start(&state, 0))
	_, ex_sat := restart_backoff_record_failure(&state, max(u64) - 10)
	testing.expect(t, !ex_sat)
	testing.expect_value(t, state.next_allowed_ms, max(u64))
}

@(test)
live_revoke_clears_bus_master_stops_and_runs_flr_once :: proc(t: ^testing.T) {
	bm := true
	flr := true
	testing.expect_value(t, live_revoke_decide(false, true, &bm, &flr), Revoke_Actions{})
	testing.expect(t, bm && flr)
	testing.expect_value(t, live_revoke_decide(true, false, &bm, &flr), Revoke_Actions{})
	testing.expect(t, bm && flr)

	// Live revocation disables Bus Master, stops process, and schedules FLR immediately.
	testing.expect_value(t, live_revoke_decide(true, true, &bm, &flr), Revoke_Actions{disable_bus_master = true, stop_process = true, run_flr = true})
	testing.expect(t, !bm && !flr)

	// Subsequent reap closes queues only (no duplicate Bus Master clear or FLR).
	testing.expect_value(t, reap_decide(true, &bm, flr), Reap_Actions{disable_bus_master = false, run_flr = false, close_queues = true})
}
