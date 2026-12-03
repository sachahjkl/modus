// Pure freestanding hardware register I/O, DMA memory mapping, and
// fault-injection verification harness shared by user-space hardware device
// services and host driver tests (src/md/features/device_services.md).
//
// Allocates no memory and calls no kernel operation.
package driver_harness

import "base:intrinsics"

// Format property: PCIe all-ones return values produced when a link drops or
// a device is surprise-unplugged.
SURPRISE_UNPLUG_16 :: u16(0xFFFF)
SURPRISE_UNPLUG_32 :: u32(0xFFFF_FFFF)
SURPRISE_UNPLUG_64 :: u64(0xFFFF_FFFF_FFFF_FFFF)

// Plan value: bounded trace log capacity for deterministic reset replay checks.
TRACE_CAPACITY :: 128

// is_surprise_unplug_16 reports whether a 16-bit hardware register read
// returned PCIe all-ones.
is_surprise_unplug_16 :: proc "contextless" (value: u16) -> bool {
	return value == SURPRISE_UNPLUG_16
}

// is_surprise_unplug_32 reports whether a 32-bit hardware register read
// returned PCIe all-ones.
is_surprise_unplug_32 :: proc "contextless" (value: u32) -> bool {
	return value == SURPRISE_UNPLUG_32
}

// is_surprise_unplug_64 reports whether a 64-bit hardware register read
// returned PCIe all-ones.
is_surprise_unplug_64 :: proc "contextless" (value: u64) -> bool {
	return value == SURPRISE_UNPLUG_64
}

// Register_IO abstracts 32-bit and 64-bit MMIO register accesses so hardware
// device services and host fault-injection harnesses execute one state machine.
Register_IO :: struct {
	read_32:  proc "contextless" (user: rawptr, offset: u64) -> u32,
	write_32: proc "contextless" (user: rawptr, offset: u64, value: u32),
	read_64:  proc "contextless" (user: rawptr, offset: u64) -> u64,
	write_64: proc "contextless" (user: rawptr, offset: u64, value: u64),
	user:     rawptr,
}

@(private = "file")
mmio_read_32 :: proc "contextless" (user: rawptr, offset: u64) -> u32 {
	return intrinsics.volatile_load((^u32)(uintptr(user) + uintptr(offset)))
}

@(private = "file")
mmio_write_32 :: proc "contextless" (user: rawptr, offset: u64, value: u32) {
	intrinsics.volatile_store((^u32)(uintptr(user) + uintptr(offset)), value)
}

@(private = "file")
mmio_read_64 :: proc "contextless" (user: rawptr, offset: u64) -> u64 {
	low := u64(mmio_read_32(user, offset))
	high := u64(mmio_read_32(user, offset + 4))
	return low | (high << 32)
}

@(private = "file")
mmio_write_64 :: proc "contextless" (user: rawptr, offset: u64, value: u64) {
	mmio_write_32(user, offset, u32(value))
	mmio_write_32(user, offset + 4, u32(value >> 32))
}

// mmio_register_io builds a live volatile MMIO Register_IO rooted at base.
mmio_register_io :: proc "contextless" (base: rawptr) -> Register_IO {
	return {
		read_32  = mmio_read_32,
		write_32 = mmio_write_32,
		read_64  = mmio_read_64,
		write_64 = mmio_write_64,
		user     = base,
	}
}

// Dma_Memory describes one contiguous DMA buffer with virtual and device/physical
// base addresses and byte length.
Dma_Memory :: struct {
	virt: uintptr,
	phys: u64,
	size: u64,
}

// dma_memory_valid reports whether dma describes a non-empty, page-aligned,
// non-wrapping DMA buffer.
dma_memory_valid :: proc "contextless" (dma: Dma_Memory) -> bool {
	if dma.virt == 0 || dma.phys == 0 || dma.size == 0 {
		return false
	}
	if (dma.phys & 0xFFF) != 0 || (dma.size & 0xFFF) != 0 {
		return false
	}
	if dma.size > max(u64) - dma.phys {
		return false
	}
	if uintptr(dma.size) > max(uintptr) - dma.virt {
		return false
	}
	return true
}

// dma_phys_to_virt translates a device/physical span [phys, phys + length) inside
// dma into its mapped virtual address, refusing out-of-range or wrapping spans.
dma_phys_to_virt :: proc "contextless" (dma: Dma_Memory, phys: u64, length: u64) -> (virt: uintptr, ok: bool) {
	if !dma_memory_valid(dma) || length == 0 || phys < dma.phys || length > max(u64) - phys {
		return 0, false
	}
	offset := phys - dma.phys
	if offset > dma.size || length > dma.size - offset {
		return 0, false
	}
	return dma.virt + uintptr(offset), true
}

// Closed set of fault-injection modes supported by Fault_Injector.
Fault_Mode :: enum u8 {
	None             = 0,
	Surprise_Unplug  = 1, // All reads return 0xFFFF_FFFF / 0xFFFF_FFFF_FFFF_FFFF and writes are dropped.
	Drop_Writes      = 2, // Writes (globally or to target_offset) are silently dropped to induce timeouts.
	Force_Read_Value = 3, // Reads (globally or at target_offset) return forced_value (for example CSTS.CFS).
}

// One recorded register access for deterministic reset replay verification.
Io_Trace_Entry :: struct {
	sequence:    u64,
	offset:      u64,
	value:       u64,
	is_write:    bool,
	width_bytes: u8,
	faulted:     bool,
}

// Fault_Injector wraps a backend Register_IO to inject deterministic hardware
// faults and record register traces with zero heap allocation.
Fault_Injector :: struct {
	backend:             Register_IO,
	mode:                Fault_Mode,
	trigger_after_reads: u32,
	match_offset:        bool,
	target_offset:       u64,
	forced_value:        u64,
	read_count:          u64,
	write_count:         u64,
	injected_faults:     u64,
	reset_count:         u32,
	trace:               [TRACE_CAPACITY]Io_Trace_Entry,
	trace_count:         int,
	trace_dropped:       u64,
}

// fault_injector_init initializes inj around backend with no active fault.
fault_injector_init :: proc "contextless" (inj: ^Fault_Injector, backend: Register_IO) {
	if inj == nil {
		return
	}
	inj^ = {backend = backend}
}

// fault_injector_arm_surprise_unplug arms PCIe all-ones reads and dropped writes
// after after_reads normal reads.
fault_injector_arm_surprise_unplug :: proc "contextless" (inj: ^Fault_Injector, after_reads: u32 = 0) {
	if inj == nil {
		return
	}
	inj.mode = .Surprise_Unplug
	inj.trigger_after_reads = after_reads
	inj.match_offset = false
	inj.target_offset = 0
	inj.forced_value = SURPRISE_UNPLUG_64
}

// fault_injector_arm_forced_read arms a forced register read value at offset
// (or on every offset when match_offset is false) after after_reads matching reads.
fault_injector_arm_forced_read :: proc "contextless" (inj: ^Fault_Injector, offset: u64, value: u64, after_reads: u32 = 0, match_offset: bool = true) {
	if inj == nil {
		return
	}
	inj.mode = .Force_Read_Value
	inj.trigger_after_reads = after_reads
	inj.match_offset = match_offset
	inj.target_offset = offset
	inj.forced_value = value
}

// fault_injector_arm_drop_writes drops register writes (globally or at offset)
// so tests can exercise controller disable/enable/command timeouts.
fault_injector_arm_drop_writes :: proc "contextless" (inj: ^Fault_Injector, match_offset: bool = false, offset: u64 = 0) {
	if inj == nil {
		return
	}
	inj.mode = .Drop_Writes
	inj.trigger_after_reads = 0
	inj.match_offset = match_offset
	inj.target_offset = offset
}

// fault_injector_clear disarms active faults while preserving trace history.
fault_injector_clear :: proc "contextless" (inj: ^Fault_Injector) {
	if inj == nil {
		return
	}
	inj.mode = .None
	inj.trigger_after_reads = 0
	inj.match_offset = false
	inj.target_offset = 0
	inj.forced_value = 0
}

// fault_injector_mark_reset disarms faults, increments reset_count, and clears
// the trace buffer so the caller can record a deterministic post-reset replay.
fault_injector_mark_reset :: proc "contextless" (inj: ^Fault_Injector) {
	if inj == nil {
		return
	}
	fault_injector_clear(inj)
	inj.reset_count += 1
	inj.trace_count = 0
	inj.trace_dropped = 0
}

@(private = "file")
trace_record :: proc "contextless" (inj: ^Fault_Injector, offset, value: u64, is_write: bool, width: u8, faulted: bool) {
	seq := inj.read_count + inj.write_count
	if inj.trace_count < TRACE_CAPACITY {
		inj.trace[inj.trace_count] = {
			sequence    = seq,
			offset      = offset,
			value       = value,
			is_write    = is_write,
			width_bytes = width,
			faulted     = faulted,
		}
		inj.trace_count += 1
	} else {
		inj.trace_dropped += 1
	}
}

@(private = "file")
read_should_fault :: proc "contextless" (inj: ^Fault_Injector, offset: u64) -> bool {
	if inj.mode != .Surprise_Unplug && inj.mode != .Force_Read_Value {
		return false
	}
	if inj.match_offset && offset != inj.target_offset {
		return false
	}
	if inj.trigger_after_reads > 0 {
		inj.trigger_after_reads -= 1
		return false
	}
	return true
}

@(private = "file")
inj_read_32 :: proc "contextless" (user: rawptr, offset: u64) -> u32 {
	inj := (^Fault_Injector)(user)
	inj.read_count += 1
	if read_should_fault(inj, offset) {
		inj.injected_faults += 1
		val := inj.mode == .Surprise_Unplug ? SURPRISE_UNPLUG_32 : u32(inj.forced_value)
		trace_record(inj, offset, u64(val), false, 4, true)
		return val
	}
	val := inj.backend.read_32 != nil ? inj.backend.read_32(inj.backend.user, offset) : 0
	trace_record(inj, offset, u64(val), false, 4, false)
	return val
}

@(private = "file")
inj_read_64 :: proc "contextless" (user: rawptr, offset: u64) -> u64 {
	inj := (^Fault_Injector)(user)
	inj.read_count += 1
	if read_should_fault(inj, offset) {
		inj.injected_faults += 1
		val := inj.mode == .Surprise_Unplug ? SURPRISE_UNPLUG_64 : inj.forced_value
		trace_record(inj, offset, val, false, 8, true)
		return val
	}
	val := inj.backend.read_64 != nil ? inj.backend.read_64(inj.backend.user, offset) : 0
	trace_record(inj, offset, val, false, 8, false)
	return val
}

@(private = "file")
inj_write_32 :: proc "contextless" (user: rawptr, offset: u64, value: u32) {
	inj := (^Fault_Injector)(user)
	inj.write_count += 1
	if (inj.mode == .Surprise_Unplug && inj.trigger_after_reads == 0) || (inj.mode == .Drop_Writes && (!inj.match_offset || offset == inj.target_offset)) {
		inj.injected_faults += 1
		trace_record(inj, offset, u64(value), true, 4, true)
		return
	}
	if inj.backend.write_32 != nil {
		inj.backend.write_32(inj.backend.user, offset, value)
	}
	trace_record(inj, offset, u64(value), true, 4, false)
}

@(private = "file")
inj_write_64 :: proc "contextless" (user: rawptr, offset: u64, value: u64) {
	inj := (^Fault_Injector)(user)
	inj.write_count += 1
	if (inj.mode == .Surprise_Unplug && inj.trigger_after_reads == 0) || (inj.mode == .Drop_Writes && (!inj.match_offset || offset == inj.target_offset)) {
		inj.injected_faults += 1
		trace_record(inj, offset, value, true, 8, true)
		return
	}
	if inj.backend.write_64 != nil {
		inj.backend.write_64(inj.backend.user, offset, value)
	}
	trace_record(inj, offset, value, true, 8, false)
}

// fault_injector_io returns a Register_IO wired through inj.
fault_injector_io :: proc "contextless" (inj: ^Fault_Injector) -> Register_IO {
	return {
		read_32  = inj_read_32,
		write_32 = inj_write_32,
		read_64  = inj_read_64,
		write_64 = inj_write_64,
		user     = inj,
	}
}

// fault_injector_trace_matches reports whether two injectors recorded identical
// offset/value/direction/width sequences (ignoring absolute sequence numbers),
// verifying deterministic reset replay.
fault_injector_trace_matches :: proc "contextless" (a, b: ^Fault_Injector) -> bool {
	if a == nil || b == nil || a.trace_count != b.trace_count || a.trace_dropped != b.trace_dropped {
		return false
	}
	for i in 0 ..< a.trace_count {
		ea, eb := a.trace[i], b.trace[i]
		if ea.offset != eb.offset || ea.value != eb.value || ea.is_write != eb.is_write || ea.width_bytes != eb.width_bytes || ea.faulted != eb.faulted {
			return false
		}
	}
	return true
}
