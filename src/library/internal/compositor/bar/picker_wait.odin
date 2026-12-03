// Pure hang-bound state logic for the compositor's client of the powerbox
// store picker ring: ensures every in-flight Open, Page, or Pick request has
// a bounded deadline so a stalled or stopped powerbox never leaves the trusted
// picker waiting indefinitely.
package bar

// Closed set of stages of the trusted display store picker client.
Picker_Stage :: enum u8 {
	None    = 0,
	Opening = 1, // Open waits for the store list from powerbox.
	Ready   = 2, // A validated page is shown.
	Paging  = 3, // Page waits while the previous page stays shown.
	Picking = 4, // Pick waits before closing the prompt.
	No_List = 5, // No list arrived within the bound, or no powerbox runs.
}

// Closed set of actions taken when a waiting picker request passes its bound.
Picker_Timeout_Action :: enum u8 {
	None         = 0,
	Abandon_Open = 1, // Record abandoned Open tag so any late dialog is closed, and show No_List.
	Cancel_Page  = 2, // Close the open picker dialog and show No_List.
	Refuse_Pick  = 3, // Close the open picker dialog and refuse the pending store share prompt.
}

// picker_stage_waits reports whether the picker has an in-flight command
// waiting on an answer from the powerbox service.
@(require_results)
picker_stage_waits :: proc "contextless" (stage: Picker_Stage) -> bool {
	switch stage {
	case .Opening, .Paging, .Picking:
		return true
	case .None, .Ready, .No_List:
		return false
	}
	return false
}

// picker_deadline_of computes the saturating deadline of a picker request.
@(require_results)
picker_deadline_of :: proc "contextless" (now_milliseconds, bound_milliseconds: u64) -> u64 {
	if now_milliseconds > max(u64) - bound_milliseconds {
		return max(u64)
	}
	return now_milliseconds + bound_milliseconds
}

// picker_wait_deadline clamps the compositor loop deadline to the picker's
// bound whenever a picker request is in flight.
@(require_results)
picker_wait_deadline :: proc "contextless" (stage: Picker_Stage, picker_deadline, loop_deadline: u64) -> u64 {
	if !picker_stage_waits(stage) {
		return loop_deadline
	}
	return min(loop_deadline, picker_deadline)
}

// picker_timeout_action returns the recovery action once now_milliseconds
// reaches picker_deadline while a command is waiting.
@(require_results)
picker_timeout_action :: proc "contextless" (stage: Picker_Stage, now_milliseconds, picker_deadline: u64) -> Picker_Timeout_Action {
	if !picker_stage_waits(stage) || now_milliseconds < picker_deadline {
		return .None
	}
	switch stage {
	case .Opening:
		return .Abandon_Open
	case .Paging:
		return .Cancel_Page
	case .Picking:
		return .Refuse_Pick
	case .None, .Ready, .No_List:
		return .None
	}
	return .None
}
