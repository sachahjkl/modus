// The tables of the wiring service (src/md/features/module_outputs.md, "The
// bounds of the wirings"): no count of them is fixed. Each table grows in an
// arena of the budget of the service, never moves, and the tables beside it
// grow with it, so an index of a process or of a wiring names one entry of
// each. A wiring needs a registered process, so the growth of the processes
// reserves the arenas before any growth of the wirings; a growth of the
// wirings before it pushes into zero arenas, which refuse.
package wiring

import "base:intrinsics"
import "internal:wiring/wiring_core"
import "modus:contract/call_outcome"
import "modus:system"

// The calls of the reservation of the arenas: the kernel in the service,
// fakes in a host test, which has no kernel.
Wiring_Reservation :: struct {
	budget_pages: proc "contextless" () -> (pages: u64, status: call_outcome.Call_Outcome),
	arena_create: proc "contextless" (reserve_pages: u64) -> (arena: system.Arena, status: call_outcome.Call_Outcome),
}

Wiring_Tables :: struct {
	reservation:    Wiring_Reservation,
	processes:      system.Arena,
	handles:        system.Arena,
	wirings:        system.Arena,
	end_memory:     system.Arena,
	ring_memory:    system.Arena,
	ring_capacity:  system.Arena,
	actions:        system.Arena,
	process_count:  int,
	wiring_count:   int,
	reserved:       bool, // The arenas exist: the first growth reserved them.
}

wiring_tables := Wiring_Tables {
	reservation = {budget_pages = kernel_budget_pages, arena_create = kernel_arena_create},
}

@(private = "file")
kernel_budget_pages :: proc "contextless" () -> (pages: u64, status: call_outcome.Call_Outcome) {
	amounts: system.Budget_Amounts
	amounts, status = system.budget_read()
	return amounts.pages, status
}

@(private = "file")
kernel_arena_create :: proc "contextless" (reserve_pages: u64) -> (arena: system.Arena, status: call_outcome.Call_Outcome) {
	return system.arena_create(reserve_pages)
}

// wiring_tables_port gives the port of the tables. The arenas are reserved
// at the first growth, which comes with the first registration, after the
// first state of work: the tables are the state of the work, and their
// frame lists and page tables are no part of the floor of the start
// (src/md/features/module_budget_request.md, "The peak of a budget").
wiring_tables_port :: proc "contextless" () -> wiring_core.Wiring_Tables_Port {
	return {user = &wiring_tables, processes_grow = processes_grow, wirings_grow = wirings_grow}
}

// wiring_tables_reserve reserves the seven arenas from the budget that the
// service holds at its first growth, each as large as that budget, so a
// table never outgrows its arena before the budget refuses its pages. A
// reservation that the kernel refuses ends the arenas that this call made
// and gives false: the growth is refused with its cause, and the next
// growth tries again.
@(private)
wiring_tables_reserve :: proc "contextless" (tables: ^Wiring_Tables) -> bool {
	if tables.reserved {
		return true
	}
	budget_pages, read := tables.reservation.budget_pages()
	if read != .Succeeded || budget_pages == 0 {
		return false
	}
	pages := system.arena_reservation_pages(budget_pages)
	arenas := [?]^system.Arena{&tables.processes, &tables.handles, &tables.wirings, &tables.end_memory, &tables.ring_memory, &tables.ring_capacity, &tables.actions}
	for arena, index in arenas {
		made, status := tables.reservation.arena_create(pages)
		if status != .Succeeded {
			for made_before in arenas[:index] {
				_ = system.arena_end(made_before)
			}
			return false
		}
		// Exact commits keep each of the seven small tables to one page per
		// growth instead of committing ARENA_GROWTH_STEP_FIRST_PAGES each.
		made.exact_commits = true
		arena^ = made
	}
	tables.reserved = true
	return true
}

// arena_extend pushes the entries of a table past its count, zeroed: the
// pushes of one arena follow one another, so the table stays whole.
@(private = "file")
arena_extend :: proc "contextless" (arena: ^system.Arena, $T: typeid, before, count: int) -> bool {
	if count <= before {
		return true
	}
	size := u64(count - before) * size_of(T)
	added, status := system.arena_push(arena, size, align_of(T))
	if status != .Succeeded {
		return false
	}
	intrinsics.mem_zero(added, int(size))
	return true
}

@(private = "file")
processes_grow :: proc "contextless" (user: rawptr, count: int) -> []wiring_core.Process_Entry {
	tables := (^Wiring_Tables)(user)
	if count > tables.process_count {
		if !wiring_tables_reserve(tables) {
			return nil
		}
		// Each table of a process grows, or none counts the new entries.
		if !arena_extend(&tables.processes, wiring_core.Process_Entry, tables.process_count, count) {
			return nil
		}
		if !arena_extend(&tables.handles, Process_Handles, tables.process_count, count) {
			_ = system.arena_pop(&tables.processes, u64(count - tables.process_count) * size_of(wiring_core.Process_Entry))
			return nil
		}
		tables.process_count = count
		process_handles = ([^]Process_Handles)(tables.handles.base)[:count]
		// The wait of the loop holds the wiring ring of each process. A
		// growth that the budget does not pay keeps its places.
		_ = system.wait_set_grow(&wiring_wait, wiring_wait_words(count))
	}
	return ([^]wiring_core.Process_Entry)(tables.processes.base)[:tables.process_count]
}

// wirings_grow grows the tables of the wirings from the service's own budget
// (Memory_Commit requires the budget that created each arena), after verifying
// that the asker holds a wiring budget so an asker without one cannot grow them.
@(private)
wirings_grow :: proc "contextless" (user: rawptr, count: int, payer: int) -> []wiring_core.Wiring_Entry {
	tables := (^Wiring_Tables)(user)
	if count > tables.wiring_count {
		if payer < 0 || payer >= len(process_handles) || process_handles[payer].asker_budget == 0 {
			return nil
		}
		arenas := [?]^system.Arena{&tables.wirings, &tables.end_memory, &tables.ring_memory, &tables.ring_capacity, &tables.actions}
		before := tables.wiring_count
		grown := arena_extend(&tables.wirings, wiring_core.Wiring_Entry, before, count) && arena_extend(&tables.end_memory, system.Handle, before, count) && arena_extend(&tables.ring_memory, system.Handle, before, count) && arena_extend(&tables.ring_capacity, u32, before, count) && arena_extend(&tables.actions, wiring_core.Stop_Action, before, count)
		if !grown {
			// The tables that grew give their entries back: they keep one
			// length.
			sizes := [?]u64{size_of(wiring_core.Wiring_Entry), size_of(system.Handle), size_of(system.Handle), size_of(u32), size_of(wiring_core.Stop_Action)}
			for arena, index in arenas {
				pushed := arena.used_bytes - u64(before) * sizes[index]
				_ = system.arena_pop(arena, pushed)
			}
			return nil
		}
		tables.wiring_count = count
		wiring_end_memory = ([^]system.Handle)(tables.end_memory.base)[:count]
		wiring_ring_memory = ([^]system.Handle)(tables.ring_memory.base)[:count]
		wiring_ring_capacity = ([^]u32)(tables.ring_capacity.base)[:count]
		stop_actions = ([^]wiring_core.Stop_Action)(tables.actions.base)[:count]
	}
	return ([^]wiring_core.Wiring_Entry)(tables.wirings.base)[:tables.wiring_count]
}
