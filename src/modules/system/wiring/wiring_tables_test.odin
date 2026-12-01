#+build !freestanding
package wiring

import "core:testing"
import "modus:contract/call_outcome"
import "modus:system"

// The fakes of the reservation: each test thread has its own counts, as
// the runner runs the tests on several threads.
@(thread_local, private = "file")
fake_creates: int
@(thread_local, private = "file")
fake_creates_before_refusal: int
@(thread_local, private = "file")
fake_budget_pages: u64
@(thread_local, private = "file")
fake_budget_status: call_outcome.Call_Outcome
@(thread_local, private = "file")
fake_reserved_pages: u64
// The bytes that a fake arena names: no push reaches them.
@(private = "file")
fake_bytes: [64]u8

@(private = "file")
fake_budget :: proc "contextless" () -> (pages: u64, status: call_outcome.Call_Outcome) {
	return fake_budget_pages, fake_budget_status
}

@(private = "file")
fake_arena_create :: proc "contextless" (reserve_pages: u64) -> (arena: system.Arena, status: call_outcome.Call_Outcome) {
	fake_creates += 1
	fake_reserved_pages = reserve_pages
	if fake_creates > fake_creates_before_refusal {
		return {}, .Budget_Or_Capacity_Exhausted
	}
	// An arena with no memory object: arena_end then makes no call.
	return system.arena_of_reservation(&fake_bytes[0], reserve_pages, nil), .Succeeded
}

@(private = "file")
fake_tables :: proc() -> Wiring_Tables {
	fake_creates = 0
	fake_creates_before_refusal = max(int)
	fake_budget_pages = 300
	fake_budget_status = .Succeeded
	return {reservation = {budget_pages = fake_budget, arena_create = fake_arena_create}}
}

@(private = "file")
arenas_of :: proc(tables: ^Wiring_Tables) -> [7]^system.Arena {
	return {&tables.processes, &tables.handles, &tables.wirings, &tables.end_memory, &tables.ring_memory, &tables.ring_capacity, &tables.actions}
}

// A growth of the wirings before the first growth of the processes is
// refused and reserves nothing: no process can pay it.
@(test)
test_wirings_grow_before_processes_refused :: proc(t: ^testing.T) {
	tables := fake_tables()
	testing.expect(t, wirings_grow(&tables, 1, 0) == nil)
	testing.expect(t, wirings_grow(&tables, 1, -1) == nil)
	testing.expect(t, !tables.reserved)
	testing.expect_value(t, fake_creates, 0)
	testing.expect_value(t, tables.wiring_count, 0)
}

// A budget that cannot be read, or that holds no page, reserves nothing.
@(test)
test_reserve_refused_budget :: proc(t: ^testing.T) {
	tables := fake_tables()
	fake_budget_status = .Argument_Refused
	testing.expect(t, !wiring_tables_reserve(&tables))
	fake_budget_status = .Succeeded
	fake_budget_pages = 0
	testing.expect(t, !wiring_tables_reserve(&tables))
	testing.expect(t, !tables.reserved)
	testing.expect_value(t, fake_creates, 0)
}

// A refusal at each arena k ends the arenas 0 to k - 1, leaves the tables
// unreserved, and the next growth tries again and reserves all seven, each
// as large as the budget, rounded to a frame list.
@(test)
test_reserve_refusal_at_each_arena_then_retry :: proc(t: ^testing.T) {
	for refused in 0 ..< 7 {
		tables := fake_tables()
		fake_creates_before_refusal = refused
		testing.expect(t, !wiring_tables_reserve(&tables))
		testing.expect(t, !tables.reserved)
		testing.expect_value(t, fake_creates, refused + 1)
		for arena in arenas_of(&tables) {
			testing.expectf(t, arena.base == nil, "a refusal at arena %d left an arena", refused)
		}
		fake_creates_before_refusal = max(int)
		testing.expect(t, wiring_tables_reserve(&tables))
		testing.expect(t, tables.reserved)
		for arena in arenas_of(&tables) {
			testing.expect(t, arena.base != nil)
			testing.expect(t, arena.exact_commits)
		}
		testing.expect_value(t, fake_reserved_pages, system.arena_reservation_pages(300))
		// Reserved tables make no second reservation.
		creates := fake_creates
		testing.expect(t, wiring_tables_reserve(&tables))
		testing.expect_value(t, fake_creates, creates)
	}
}
