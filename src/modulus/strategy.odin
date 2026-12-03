package kernel

import "base:intrinsics"
import op "modus:contract/operation"
import "modulus:weighted_average"

// The EEVDF scheduler (docs/SCHEDULING.md). The generic code of schedule.odin
// keeps the list of each queue, the run locks, the balance between processors
// and the budgets; this file decides the order using EEVDF alone.
//
// Each procedure runs under the run lock of the queue that it receives.
// A thread that it reads is in that queue, or runs on the processor of that
// queue (its home is that processor): its fields are under the same lock.
// `move` holds the run locks of the two queues.

// How a thread became ready.
Ready_Kind :: enum u8 {
	New, // A new thread, or a thread whose strategy fields are zero.
	Woken, // A thread that waited.
	Back, // The thread that ran: its stint ended and it is still ready.
}

tick_cycles: u64

// strategy_start computes the tick length in cycles before the first thread.
strategy_start :: proc "contextless" () {
	tick_cycles = cycle_frequency / TICKS_PER_SECOND
}

// microseconds_to_cycles: at most 10^5 microseconds (REQUEST_LIMIT) times
// a frequency below 2^40: no overflow.
microseconds_to_cycles :: #force_inline proc "contextless" (value: u64) -> u64 {
	return value * cycle_frequency / 1_000_000
}

// thread_allowed says if a processor can run a thread: the thread has no
// placement, or the processor is in its set (docs/SCHEDULING.md, "The
// placement of a thread"). A thread with no placement costs one test of a
// byte of its hot line. Under the run lock of the home of the thread the
// answer is exact; with no lock it is a hint.
thread_allowed :: #force_inline proc "contextless" (thread: ^Thread, processor: u32) -> bool {
	return !thread.placement_restricted || thread.processors & (u64(1) << processor) != 0
}

// pick_allowed says if the processor `taker` can take a thread of the list
// of the queue of `home`.
pick_allowed :: #force_inline proc "contextless" (thread: ^Thread, home: u32, taker: u32) -> bool {
	return taker == home || thread_allowed(thread, taker)
}

// strategy_clear gives the strategy fields of a thread their zero values.
// The caller holds the run lock of its home.
strategy_clear :: proc "contextless" (thread: ^Thread) {
	thread.virtual = 0
	thread.virtual_deadline = 0
	thread.lag = 0
	thread.placed = false
}

// strategy_weight_raised gives a thread whose weight was raised the zero
// values of its strategy fields, and places it again as a new thread when
// it is in the list. The caller holds the run lock of its home.
strategy_weight_raised :: proc "contextless" (queue: ^Run_Queue, home: u32, thread: ^Thread) {
	strategy_clear(thread)
	if thread.queued {
		queue_strategy_ready(queue, home, thread, .New)
	}
}

// strategy_leaves_list keeps the lag of a thread that leaves the list of its
// queue with no stint (e.g. a stop of Thread_Control or a placement move).
// The caller holds the run lock of the queue; the thread is still in the list.
strategy_leaves_list :: proc "contextless" (queue: ^Run_Queue, home: u32, thread: ^Thread) {
	if !thread.placed {
		return
	}
	lag: i64
	if average, others := eevdf_average(queue, home, thread); others != 0 {
		distance := clamp(i64(average - thread.virtual), -KEY_LIMIT, KEY_LIMIT)
		lag = distance - distance * i64(thread.weight) / (others + i64(thread.weight))
	}
	bound := i64(eevdf_bound(thread))
	thread.lag = clamp(lag, -bound, bound)
}

// strategy_tick charges the time of the thread that runs on this processor
// under the run lock of the processor. true: the stint ends.
strategy_tick :: proc "contextless" (cpu: ^Processor, thread: ^Thread, cycles: u64) -> bool {
	queue := &run_queues[cpu.index]
	lock_take(&queue.lock, .Run)
	if !thread.placed {
		queue_strategy_ready(queue, cpu.index, thread, .New)
	}
	ended := eevdf_tick(queue, cpu, thread, cycles)
	lock_free(&queue.lock, .Run)
	cpu.slice_left -= min(cpu.slice_left, 1)
	return ended || cpu.slice_left == 0
}

// Arithmetic of the virtual times (docs/SCHEDULING.md, "Integer arithmetic
// and the overflow argument"). A virtual time is a u64 that can wrap: two
// of them compare by the sign of their difference.

CHARGE_LIMIT :: u64(1) << 32 // Cycles: the longest charge.
KEY_LIMIT :: weighted_average.KEY_LIMIT // Weighted cycles: the largest distance to the queue clock in an average.

before :: #force_inline proc "contextless" (a, b: u64) -> bool {
	return i64(a - b) < 0
}

// weighted gives the virtual time of a run: cycles * WEIGHT_FULL / weight.
weighted :: #force_inline proc "contextless" (cycles: u64, weight: u32) -> u64 {
	return min(cycles, CHARGE_LIMIT) * op.WEIGHT_FULL / u64(max(weight, 1))
}

// charge adds a run to the virtual time of a thread.
charge :: #force_inline proc "contextless" (thread: ^Thread, cycles: u64) {
	thread.virtual += weighted(cycles, thread.weight)
}

// floor_to keeps a thread at most at a distance under a virtual time.
floor_to :: #force_inline proc "contextless" (thread: ^Thread, floor: u64) {
	if before(thread.virtual, floor) {
		thread.virtual = floor
	}
}

// clock_advance moves the queue clock up to a virtual time, never back.
clock_advance :: #force_inline proc "contextless" (queue: ^Run_Queue, virtual: u64) {
	if before(queue.virtual, virtual) {
		queue.virtual = virtual
	}
}

// EEVDF: the average virtual time V of the queue, with the thread that runs
// on its processor; a thread is eligible when its virtual time is not
// above V; among the eligible threads, the earliest virtual deadline runs.
// The deadline is the virtual time plus the request in weighted cycles.
// The lag (V minus the virtual time) is kept across a wait, within two
// requests (at least one tick), and across a move.

eevdf_slice :: #force_inline proc "contextless" (thread: ^Thread) -> u64 {
	return weighted(microseconds_to_cycles(u64(thread.request)), thread.weight)
}

eevdf_bound :: #force_inline proc "contextless" (thread: ^Thread) -> u64 {
	return max(2 * eevdf_slice(thread), weighted(tick_cycles, thread.weight))
}

eevdf_average :: proc "contextless" (queue: ^Run_Queue, home: u32, without: ^Thread = nil) -> (average: u64, weight: i64) {
	clock := queue.virtual
	sum: weighted_average.Weighted_Sum
	add :: #force_inline proc "contextless" (thread: ^Thread, clock: u64, sum: ^weighted_average.Weighted_Sum) {
		if thread.placed {
			weighted_average.add(sum, thread.weight, i64(thread.virtual - clock))
		}
	}
	for index := queue.head; index != 0; index = threads[index].queue_next {
		if &threads[index] != without && !budget_spent(threads[index].budget) {
			add(&threads[index], clock, &sum)
		}
	}
	if cpu := processors[home]; cpu != nil {
		if running := cpu.current; running != 0 && &threads[running] != without {
			add(&threads[running], clock, &sum)
		}
	}
	if sum.weights == 0 {
		return clock, 0
	}
	return clock + u64(weighted_average.mean(sum)), i64(sum.weights)
}

eevdf_place :: proc "contextless" (queue: ^Run_Queue, home: u32, thread: ^Thread, lag: i64) {
	average, total := eevdf_average(queue, home)
	scaled := lag
	if total != 0 {
		scaled = lag + lag * i64(thread.weight) / total
	}
	thread.virtual = average - u64(scaled)
	thread.virtual_deadline = thread.virtual + eevdf_slice(thread)
	thread.placed = true
}

eevdf_lag :: #force_inline proc "contextless" (thread: ^Thread, average: u64) -> i64 {
	bound := i64(eevdf_bound(thread))
	return clamp(i64(average - thread.virtual), -bound, bound)
}

queue_strategy_ready :: proc "contextless" (queue: ^Run_Queue, home: u32, thread: ^Thread, kind: Ready_Kind) {
	switch {
	case !thread.placed || kind == .New:
		eevdf_place(queue, home, thread, 0)
	case kind == .Woken:
		eevdf_place(queue, home, thread, thread.lag)
	}
}

queue_strategy_pick :: proc "contextless" (queue: ^Run_Queue, home: u32, taker: u32) -> ^Thread {
	if queue.head == 0 {
		return nil
	}
	for index := queue.head; index != 0; index = threads[index].queue_next {
		thread := &threads[index]
		floor_to(thread, queue.virtual - eevdf_bound(thread))
	}
	average, _ := eevdf_average(queue, home)
	best, least: ^Thread
	for index := queue.head; index != 0; index = threads[index].queue_next {
		thread := &threads[index]
		if !pick_allowed(thread, home, taker) || budget_spent(thread.budget) {
			continue
		}
		if least == nil || before(thread.virtual, least.virtual) {
			least = thread
		}
		if !before(average, thread.virtual) && (best == nil || before(thread.virtual_deadline, best.virtual_deadline)) {
			best = thread
		}
	}
	if least != nil {
		clock_advance(queue, least.virtual)
	}
	return best != nil ? best : least
}

eevdf_tick :: proc "contextless" (queue: ^Run_Queue, cpu: ^Processor, thread: ^Thread, cycles: u64) -> bool {
	charge(thread, cycles)
	if queue.count == 0 {
		clock_advance(queue, thread.virtual)
	}
	if before(thread.virtual, thread.virtual_deadline) {
		return false
	}
	thread.virtual_deadline = thread.virtual + eevdf_slice(thread)
	return queue.count != 0
}

queue_strategy_stopping :: proc "contextless" (queue: ^Run_Queue, cpu: ^Processor, thread: ^Thread, cycles: u64, waits: bool) {
	charge(thread, cycles)
	if waits {
		average, _ := eevdf_average(queue, cpu.index)
		thread.lag = eevdf_lag(thread, average)
	}
}

queue_strategy_wake_preempts :: proc "contextless" (queue: ^Run_Queue, home: u32, running: ^Thread, woken: ^Thread) -> bool {
	if !running.placed {
		return false
	}
	average, _ := eevdf_average(queue, home)
	if before(average, woken.virtual) {
		return false
	}
	return before(woken.virtual_deadline, running.virtual_deadline) || before(average, running.virtual)
}

queue_strategy_move :: proc "contextless" (from: ^Run_Queue, from_home: u32, to: ^Run_Queue, to_home: u32, thread: ^Thread) {
	average, _ := eevdf_average(from, from_home)
	eevdf_place(to, to_home, thread, eevdf_lag(thread, average))
}
