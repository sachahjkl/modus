#+build !freestanding
package bar

import "core:testing"

@(test)
picker_wait_bounds_every_waiting_stage_and_saturates :: proc(t: ^testing.T) {
	// Saturating deadline arithmetic never wraps on large clocks.
	testing.expect_value(t, picker_deadline_of(1000, 10000), u64(11000))
	testing.expect_value(t, picker_deadline_of(max(u64) - 5, 10000), max(u64))

	// Idle/settled stages neither clamp the loop deadline nor trigger timeout actions.
	for settled in ([?]Picker_Stage{.None, .Ready, .No_List}) {
		testing.expect(t, !picker_stage_waits(settled))
		testing.expect_value(t, picker_wait_deadline(settled, 500, 9000), u64(9000))
		testing.expect_value(t, picker_timeout_action(settled, 9000, 500), Picker_Timeout_Action.None)
	}

	// Each waiting stage clamps loop deadline, stays silent one ms before the
	// bound, and returns its exact recovery action at and past the bound.
	cases := [?]struct {
		stage:  Picker_Stage,
		action: Picker_Timeout_Action,
	}{
		{.Opening, .Abandon_Open},
		{.Paging, .Cancel_Page},
		{.Picking, .Refuse_Pick},
	}
	for item in cases {
		testing.expect(t, picker_stage_waits(item.stage))
		testing.expect_value(t, picker_wait_deadline(item.stage, 2500, 9000), u64(2500))
		testing.expect_value(t, picker_wait_deadline(item.stage, 9000, 2500), u64(2500))
		testing.expect_value(t, picker_timeout_action(item.stage, 2499, 2500), Picker_Timeout_Action.None)
		testing.expect_value(t, picker_timeout_action(item.stage, 2500, 2500), item.action)
		testing.expect_value(t, picker_timeout_action(item.stage, max(u64), 2500), item.action)
	}
}
