// The stop order of a device service (src/md/features/device_services.md):
// the root service turns PCI Bus Master off before calling Process_Stop on
// every device service, so a device makes no access to memory between the
// stop of its service and the reap, also on a machine with no IOMMU. When a
// device service stops on its own, the reap turns Bus Master off before
// closing its queue memory.
package device_stop

import "modus:contract/call_outcome"

// What the root service does when a process with the start grant Sound_Device
// starts (src/md/features/missing_hardware.md): a second process is refused
// while another holds the device, a soundless machine starts the process with
// no sound handles, and a machine with a sound device starts the sound service.
Sound_Device_Start_Action :: enum u8 {
	Start_Driver,
	Start_Without_Sound,
	Refuse_Busy,
}

// sound_device_start_decide chooses the start action for a process with the
// grant Sound_Device. A busy sound device refuses a second holder first.
sound_device_start_decide :: proc "contextless" (device_busy, sound_device_present: bool) -> Sound_Device_Start_Action {
	if device_busy {
		return .Refuse_Busy
	}
	if !sound_device_present {
		return .Start_Without_Sound
	}
	return .Start_Driver
}

// sound_device_driver_status_allows_silent reports whether a driver_start
// outcome means the sound device is absent so the client can start without
// sound handles. Every other refusal stops the start.
sound_device_driver_status_allows_silent :: proc "contextless" (status: call_outcome.Call_Outcome) -> bool {
	return status == .Nothing_Has_That_Name
}

// Stop_Actions names what the root service does when it stops a started
// process: disable_bus_master_before_stop runs before stop_process.
Stop_Actions :: struct {
	disable_bus_master_before_stop: bool,
	stop_process:                   bool,
}

// Reap_Actions names what the root service does when it reaps a stopped
// device service in strict teardown order:
// 1. disable_bus_master (if the service stopped on its own with Bus Master on),
// 2. run_flr (after Process_Stop / IOMMU domain teardown, if FLR-capable),
// 3. close_queues (release DMA memory).
Reap_Actions :: struct {
	disable_bus_master: bool,
	run_flr:            bool,
	close_queues:       bool,
}

// Revoke_Actions names the strict live-revocation teardown sequence executed
// immediately when a principal revokes an active Device_Grant:
// 1. disable_bus_master (stops DMA before Process_Stop),
// 2. stop_process (Process_Stop tears down the kernel IOMMU domain),
// 3. run_flr (PCIe Function-Level Reset after IOMMU teardown).
Revoke_Actions :: struct {
	disable_bus_master: bool,
	stop_process:       bool,
	run_flr:            bool,
}

// live_revoke_decide gives the immediate live-revocation teardown actions for
// an active device service and clears bus_master_active and flr_capable once
// scheduled so subsequent reap will not run a duplicate Bus Master clear or FLR.
live_revoke_decide :: proc "contextless" (has_process, is_driver: bool, bus_master_active: ^bool, flr_capable: ^bool) -> Revoke_Actions {
	if !has_process || !is_driver {
		return {}
	}
	disable := bus_master_active != nil && bus_master_active^
	if disable {
		bus_master_active^ = false
	}
	flr := flr_capable != nil && flr_capable^
	if flr {
		flr_capable^ = false
	}
	return {
		disable_bus_master = disable,
		stop_process       = true,
		run_flr            = flr,
	}
}

// stop_decide gives the actions for stopping a started process and clears
// bus_master_active once Bus Master is scheduled to be turned off.
stop_decide :: proc "contextless" (has_process, is_driver: bool, bus_master_active: ^bool) -> Stop_Actions {
	if !has_process {
		return {}
	}
	disable := is_driver && bus_master_active != nil && bus_master_active^
	if disable {
		bus_master_active^ = false
	}
	return {disable_bus_master_before_stop = disable, stop_process = true}
}

// reap_decide gives the actions for reaping a stopped process, clears
// bus_master_active if the device service stopped on its own while Bus Master
// was still on, and schedules PCIe FLR before DMA queues are released when
// flr_capable is true.
reap_decide :: proc "contextless" (is_driver: bool, bus_master_active: ^bool, flr_capable: bool = false) -> Reap_Actions {
	if !is_driver {
		return {}
	}
	disable := bus_master_active != nil && bus_master_active^
	if disable {
		bus_master_active^ = false
	}
	return {disable_bus_master = disable, run_flr = flr_capable, close_queues = true}
}

// Plan values: bounded exponential restart backoff for failing device services
// so a crashing or wedged device cannot storm the root service or IOMMU.
RESTART_BACKOFF_INITIAL_MS :: u64(250)
RESTART_BACKOFF_MAX_MS :: u64(16_000)
RESTART_FAILURE_LIMIT :: u32(5)

// Bounded restart backoff state for one PCI device slot.
Restart_Backoff :: struct {
	consecutive_failures: u32,
	next_allowed_ms:      u64,
	exhausted:            bool,
}

// restart_backoff_record_failure records one device service failure at now_ms,
// doubles the backoff delay up to RESTART_BACKOFF_MAX_MS, and marks the device
// exhausted once consecutive_failures reaches RESTART_FAILURE_LIMIT.
restart_backoff_record_failure :: proc "contextless" (state: ^Restart_Backoff, now_ms: u64) -> (delay_ms: u64, exhausted: bool) {
	if state == nil {
		return 0, true
	}
	if state.exhausted {
		return 0, true
	}
	state.consecutive_failures += 1
	if state.consecutive_failures >= RESTART_FAILURE_LIMIT {
		state.exhausted = true
		state.next_allowed_ms = max(u64)
		return 0, true
	}
	shift := min(state.consecutive_failures - 1, u32(16))
	delay := RESTART_BACKOFF_INITIAL_MS << uint(shift)
	if delay > RESTART_BACKOFF_MAX_MS {
		delay = RESTART_BACKOFF_MAX_MS
	}
	state.next_allowed_ms = delay > max(u64) - now_ms ? max(u64) : now_ms + delay
	return delay, false
}

// restart_backoff_can_start reports whether a restart is permitted at now_ms.
restart_backoff_can_start :: proc "contextless" (state: ^Restart_Backoff, now_ms: u64) -> bool {
	if state == nil || state.exhausted {
		return false
	}
	return now_ms >= state.next_allowed_ms
}

// restart_backoff_reset clears failure history after a healthy run or manual reset.
restart_backoff_reset :: proc "contextless" (state: ^Restart_Backoff) {
	if state == nil {
		return
	}
	state^ = {}
}
