#+build !freestanding
#+build !modus
package reclaim_queue

import "core:testing"

@(test)
reclaim_queue_fifo_lru_and_remove :: proc(t: ^testing.T) {
	links: [16]Link
	q: Queue
	testing.expect(t, check_invariants(&q, links[:]))

	// Pushing 0 or out-of-range is a safe no-op.
	push_tail(&q, links[:], 0)
	push_tail(&q, links[:], 99)
	testing.expect_value(t, q.count, u32(0))
	testing.expect(t, check_invariants(&q, links[:]))

	// FIFO insertion order: 3 -> 7 -> 2.
	push_tail(&q, links[:], 3)
	push_tail(&q, links[:], 7)
	push_tail(&q, links[:], 2)
	testing.expect_value(t, q.count, u32(3))
	testing.expect_value(t, q.head, u32(3))
	testing.expect_value(t, next_of(links[:], 3), u32(7))
	testing.expect_value(t, next_of(links[:], 7), u32(2))
	testing.expect_value(t, next_of(links[:], 2), u32(0))
	testing.expect_value(t, q.tail, u32(2))
	testing.expect(t, check_invariants(&q, links[:]))

	// Re-pushing head moves it to tail (MRU): 7 -> 2 -> 3.
	push_tail(&q, links[:], 3)
	testing.expect_value(t, q.head, u32(7))
	testing.expect_value(t, next_of(links[:], 7), u32(2))
	testing.expect_value(t, next_of(links[:], 2), u32(3))
	testing.expect_value(t, q.tail, u32(3))
	testing.expect(t, check_invariants(&q, links[:]))

	// Re-pushing tail is a no-op.
	push_tail(&q, links[:], 3)
	testing.expect_value(t, q.count, u32(3))
	testing.expect(t, check_invariants(&q, links[:]))

	// Remove middle (2): 7 -> 3.
	remove(&q, links[:], 2)
	testing.expect_value(t, q.count, u32(2))
	testing.expect_value(t, q.head, u32(7))
	testing.expect_value(t, next_of(links[:], 7), u32(3))
	testing.expect_value(t, q.tail, u32(3))
	testing.expect(t, check_invariants(&q, links[:]))

	// Idempotent remove of unqueued slot.
	remove(&q, links[:], 2)
	testing.expect_value(t, q.count, u32(2))
	testing.expect(t, check_invariants(&q, links[:]))

	// Remove head (7) then last (3).
	remove(&q, links[:], 7)
	testing.expect_value(t, q.head, u32(3))
	testing.expect_value(t, q.tail, u32(3))
	testing.expect(t, check_invariants(&q, links[:]))

	remove(&q, links[:], 3)
	testing.expect_value(t, q.count, u32(0))
	testing.expect_value(t, q.head, u32(0))
	testing.expect_value(t, q.tail, u32(0))
	testing.expect(t, check_invariants(&q, links[:]))
}

@(test)
reclaim_queue_randomized_stress :: proc(t: ^testing.T) {
	links: [64]Link
	q: Queue
	seed := u64(0x5eed_cafe_beef_1234)
	next_rand :: proc(s: ^u64) -> u64 {
		x := s^
		x ~= x << 13
		x ~= x >> 7
		x ~= x << 17
		s^ = x
		return x
	}
	for step in 0 ..< 2000 {
		idx := u32(1 + next_rand(&seed) % 63)
		if next_rand(&seed) % 3 == 0 {
			remove(&q, links[:], idx)
		} else {
			push_tail(&q, links[:], idx)
		}
		if !check_invariants(&q, links[:]) {
			testing.expectf(t, false, "invariants broken at step %d", step)
			return
		}
	}
	for q.head != 0 {
		remove(&q, links[:], q.head)
		testing.expect(t, check_invariants(&q, links[:]))
	}
	testing.expect_value(t, q.count, u32(0))
}
