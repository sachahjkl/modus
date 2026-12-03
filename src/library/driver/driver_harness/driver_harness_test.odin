#+build !freestanding
package driver_harness

import "core:testing"

@(private = "file")
Fake_Registers :: struct {
	words: [16]u32,
}

@(private = "file")
fake_read_32 :: proc "contextless" (user: rawptr, offset: u64) -> u32 {
	regs := (^Fake_Registers)(user)
	if offset / 4 >= len(regs.words) {
		return 0
	}
	return regs.words[offset / 4]
}

@(private = "file")
fake_write_32 :: proc "contextless" (user: rawptr, offset: u64, value: u32) {
	regs := (^Fake_Registers)(user)
	if offset / 4 < len(regs.words) {
		regs.words[offset / 4] = value
	}
}

@(private = "file")
fake_read_64 :: proc "contextless" (user: rawptr, offset: u64) -> u64 {
	return u64(fake_read_32(user, offset)) | (u64(fake_read_32(user, offset + 4)) << 32)
}

@(private = "file")
fake_write_64 :: proc "contextless" (user: rawptr, offset: u64, value: u64) {
	fake_write_32(user, offset, u32(value))
	fake_write_32(user, offset + 4, u32(value >> 32))
}

@(test)
dma_memory_bounds_and_overflow_refusals :: proc(t: ^testing.T) {
	// Zero/unaligned/wrapping DMA descriptors are refused.
	testing.expect(t, !dma_memory_valid({}))
	testing.expect(t, !dma_memory_valid({virt = 0x1000, phys = 0x1001, size = 0x1000}))
	testing.expect(t, !dma_memory_valid({virt = 0x1000, phys = 0x1000, size = 0x800}))
	testing.expect(t, !dma_memory_valid({virt = 0x1000, phys = max(u64) - 0xFFF, size = 0x2000}))

	dma := Dma_Memory{virt = 0x1000_0000, phys = 0x2000_0000, size = 0x4000}
	testing.expect(t, dma_memory_valid(dma))

	// Refusal edges: zero length, below base, past end, overflow.
	_, ok := dma_phys_to_virt(dma, dma.phys, 0)
	testing.expect(t, !ok)
	_, ok = dma_phys_to_virt(dma, dma.phys - 0x1000, 0x1000)
	testing.expect(t, !ok)
	_, ok = dma_phys_to_virt(dma, dma.phys + 0x3000, 0x2000)
	testing.expect(t, !ok)
	_, ok = dma_phys_to_virt(dma, dma.phys, max(u64) - dma.phys + 1)
	testing.expect(t, !ok)

	// Valid edge translations: start, middle, exact end.
	v0, ok0 := dma_phys_to_virt(dma, dma.phys, 0x1000)
	testing.expect(t, ok0)
	testing.expect_value(t, v0, dma.virt)
	v1, ok1 := dma_phys_to_virt(dma, dma.phys + 0x3000, 0x1000)
	testing.expect(t, ok1)
	testing.expect_value(t, v1, dma.virt + 0x3000)
}

@(test)
fault_injector_surprise_unplug_forced_read_and_reset_replay :: proc(t: ^testing.T) {
	regs := Fake_Registers{words = {0 = 0x1234_5678, 1 = 0x9ABC_DEF0, 7 = 0x0000_0001}}
	backend := Register_IO{read_32 = fake_read_32, write_32 = fake_write_32, read_64 = fake_read_64, write_64 = fake_write_64, user = &regs}

	inj: Fault_Injector
	fault_injector_init(&inj, backend)
	io := fault_injector_io(&inj)

	// Delayed surprise unplug: first read succeeds, second returns 0xFFFF_FFFF and writes drop.
	fault_injector_arm_surprise_unplug(&inj, after_reads = 1)
	testing.expect_value(t, io.read_32(io.user, 0), u32(0x1234_5678))
	unplugged := io.read_32(io.user, 0)
	testing.expect(t, is_surprise_unplug_32(unplugged))
	testing.expect(t, is_surprise_unplug_64(io.read_64(io.user, 0)))
	io.write_32(io.user, 0, 0xDEAD_BEEF)
	testing.expect_value(t, regs.words[0], u32(0x1234_5678)) // Dropped write did not reach backend.
	testing.expect_value(t, inj.injected_faults, u64(3))

	// Forced read at one specific offset (for example CSTS.CFS = 0x2 at offset 0x1C).
	fault_injector_clear(&inj)
	fault_injector_arm_forced_read(&inj, 0x1C, 0x2, after_reads = 1)
	testing.expect_value(t, io.read_32(io.user, 0x1C), u32(0x0000_0001))
	testing.expect_value(t, io.read_32(io.user, 0x1C), u32(0x0000_0002))
	testing.expect_value(t, io.read_32(io.user, 0x00), u32(0x1234_5678)) // Other offset unaffected.

	// Drop writes at specific offset.
	fault_injector_arm_drop_writes(&inj, match_offset = true, offset = 0x14)
	io.write_32(io.user, 0x14, 0xCAFE)
	io.write_32(io.user, 0x10, 0xBEEF)
	testing.expect_value(t, regs.words[5], u32(0))
	testing.expect_value(t, regs.words[4], u32(0xBEEF))

	// Deterministic reset replay: two identical sequences match across reset.
	fault_injector_mark_reset(&inj)
	testing.expect_value(t, inj.reset_count, u32(1))
	io.write_32(io.user, 0x14, 1)
	_ = io.read_32(io.user, 0x1C)

	inj_replay: Fault_Injector
	fault_injector_init(&inj_replay, backend)
	io_replay := fault_injector_io(&inj_replay)
	io_replay.write_32(io_replay.user, 0x14, 1)
	_ = io_replay.read_32(io_replay.user, 0x1C)
	testing.expect(t, fault_injector_trace_matches(&inj, &inj_replay))
}
