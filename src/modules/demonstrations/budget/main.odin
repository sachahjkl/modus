// A demonstration of budgets: a process holds only what it was given, and
// each resource has a limit.
//
// No operation creates an object from nothing: a budget pays for each
// memory object, each process and each thread. The root service gave this
// process a budget. The process creates objects until the kernel refuses,
// then frees them: each page returns. Then it takes a part of its budget
// for a new budget, and closes it: what the new budget held returns, and
// this budget pays for the objects that live.
//
// **What it is for.** It shows that memory is supplied by the caller: a
// [budget](term:budget) is a handle that pays for each page, each process
// and each thread, and the kernel refuses with `No_Budget`, never with a
// hidden allocation, when it cannot pay. It also shows that a process can
// split its budget, and that a closed budget gives back what it held.
//
// **What a reader sees.** Start it from the start menu, or with
// `start("budget")` in the console. The window has one row for each step,
// with its answer: the pages of the budget from the root service; memory
// objects of 64 pages until `No_Budget`, then all of them closed; threads
// until `No_Budget`; a part of the budget given to a new budget, then that
// budget closed. The log gets `budget: ok, <count> memory objects then no
// budget, <count> threads then no budget, each page returned`, or
// `budget: wrong answer: ...` for a step that gave another answer.
//
// **Its grants**: none. Its budget from the root service holds 1280 pages,
// 1 process and 4 threads: the limits that the steps reach.
package budget

import "base:intrinsics"
import "modus:contract/call_outcome"
import "modus:display"
import "modus:graphics"
import "modus:interface"
import op "modus:contract/operation"
import "modus:contract/value_kinds"
import "modus:system"

// The tool counts the module, its load, its stacks and 4 threads, its window at the largest scale.
MODULE_BUDGET :: system.Stated_Budget{threads = 4, window_width = WIDTH, window_height = HEIGHT}

// The window is built with the interface package (docs/INTERFACE.md).
window_memory: interface.Window_Memory(512, 8192)

LINE :: 22
ANSWER_X :: 336
BAR_X :: 560
BAR_WIDTH :: 150
// The size of the window is two literals, because the tool counts its
// pictures from them; each assertion keeps a literal equal to its layout.
WIDTH :: 774
#assert(WIDTH == BAR_X + BAR_WIDTH + 64)
ROW_CAPACITY :: 15
HEIGHT :: 420
#assert(HEIGHT == 12 + 3 * LINE + ROW_CAPACITY * LINE + 12)

BOX_PAGES :: 512
OBJECT_PAGES :: 64
// Format property: the kernel handle table holds HANDLE_TABLE_CAPACITY entries,
// so any budget exhaustion fits in this table.
OBJECT_CAPACITY :: op.HANDLE_TABLE_CAPACITY
THREAD_CAPACITY :: 8
PART_PAGES :: 256
FIRST_PAGES :: 200
SECOND_PAGES :: 100


// One step of the process: what it asked, the answer of the kernel, and
// the pages that the budget holds after the step.
Row :: struct {
	text:    string,
	buffer:  [40]u8,
	count:   int, // The bytes of the answer in buffer.
	refused: bool, // The answer ends with a refusal of the kernel.
	correct: bool, // The answer and the pages are what the rules give.
	pages:   u64,
}

rows: [ROW_CAPACITY]Row
row_count: int
objects: [OBJECT_CAPACITY]system.Handle
release: u32 // The threads of the test wait while this word is 0.
pressure_watch_page: ^op.Budget_Pressure_Page
pressure_seen: [4]u32
pressure_seen_count: u32
pressure_watch_ready: u32

// pressure_watcher waits on the read-only Budget_Pressure_Page.level word via
// Word_Wait and records the 3 expected transitions: High(1), Critical(2), Normal(0).
pressure_watcher :: proc "c" (parameter: rawptr) -> ! {
	page := pressure_watch_page
	prev := intrinsics.atomic_load(&page.level)
	intrinsics.atomic_store(&pressure_watch_ready, 1)
	system.word_wake(&pressure_watch_ready, 1)
	deadline := system.time() + 3000
	for intrinsics.atomic_load(&pressure_seen_count) < 3 && system.time() < deadline {
		cur := intrinsics.atomic_load(&page.level)
		if cur != prev {
			idx := intrinsics.atomic_load(&pressure_seen_count)
			if idx < len(pressure_seen) {
				pressure_seen[idx] = cur
				intrinsics.atomic_store(&pressure_seen_count, idx + 1)
				system.word_wake(&pressure_seen_count, 1)
			}
			prev = cur
			continue
		}
		system.word_wait(&page.level, prev, deadline)
	}
	system.thread_stop()
}

pages_left :: proc "contextless" () -> u64 {
	amounts, _ := system.budget_read()
	return amounts.pages
}

pages_sub_used :: proc "contextless" () -> u64 {
	bounds, _ := system.budget_read_pages()
	return bounds.sub_used
}

pages_charge :: proc "contextless" () -> u64 {
	bounds, _ := system.budget_read_pages()
	return bounds.charge
}

budget_free_pages :: proc "contextless" (budget: system.Handle) -> u64 {
	amounts, _ := system.budget_read(budget)
	return amounts.pages
}

note :: proc "contextless" (text: string, refused: bool, correct: bool, parts: ..system.Part) {
	row := &rows[row_count]
	row_count += 1
	row.text = text
	row.count = len(system.format(row.buffer[:], ..parts))
	row.refused = refused
	row.correct = correct
	row.pages = pages_left()
}

// wait_release is the entry of a thread that waits, then ends.
wait_release :: proc "c" (parameter: rawptr) -> ! {
	for release == 0 {
		system.word_wait(&release, 0)
	}
	system.thread_stop()
}

// entry runs each step of the demonstration once, writes the summary line,
// then keeps the window open until the process is stopped. Each step checks
// its answer against the budget that it read before (`system.budget_read`):
// the count of objects that the pages pay for, the pages left, and each
// page back after the close. With no window, it stops with `Failed`.
@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	window, ok := display.open(ctx, WIDTH, HEIGHT, "budget")
	if !ok {
		system.stop(.Failed)
	}
	// Signal the first state of work before the demonstration spends the whole
	// budget on purpose, and wait until the starter has closed its side of the
	// ready ring so those pages do not return during the object loop.
	had_ready := ctx.handles[op.CONTEXT_READY_RING] != 0
	before_ready := pages_sub_used()
	system.ready_at_end()
	if had_ready {
		deadline := system.time() + system.ANSWER_BOUND_MILLISECONDS
		for pages_sub_used() >= before_ready && system.time() < deadline {
			system.sleep(system.time() + 1)
		}
	}
	start, _ := system.budget_read()
	start_bounds, _ := system.budget_read_pages()
	start_used := start_bounds.sub_used
	start_charge := start_bounds.charge
	self_update_status := system.budget_update(system.own_budget(), 0, 1)
	note("the budget from the root service", false, start.pages != 0 && start_bounds.limit >= start_bounds.reserved && self_update_status == .Grant_Or_Right_Missing, start.pages, " pages")

	// Memory objects inside a bounded 512-page child budget until it cannot pay.
	box, box_status := system.budget_create({pages = BOX_PAGES, limit_pages = BOX_PAGES})
	object_count: u64
	status := call_outcome.Call_Outcome.Succeeded
	for box_status == .Succeeded && object_count < OBJECT_CAPACITY {
		objects[object_count], status = system.memory_create(OBJECT_PAGES, box)
		if status != .Succeeded {
			break
		}
		object_count += 1
	}
	// An object also pays for its frame list (operation.memory_cost).
	cost := op.memory_cost(OBJECT_PAGES)
	note("create memory objects of 64 pages", true, box_status == .Succeeded && status == .Budget_Or_Capacity_Exhausted && object_count == BOX_PAGES / cost && budget_free_pages(box) == BOX_PAGES % cost, object_count, " done, then no budget")
	for object in objects[:object_count] {
		system.close(object)
	}
	if box != 0 {
		system.close(box)
	}
	note("close these memory objects", false, pages_sub_used() == start_used && pages_charge() == start_charge, "each page returns")

	// Threads, until the budget cannot pay.
	threads: [THREAD_CAPACITY]system.Thread
	thread_count: u64
	for thread_count < THREAD_CAPACITY {
		threads[thread_count], status = system.thread_start(wait_release, nil)
		if status != .Succeeded {
			break
		}
		thread_count += 1
	}
	note("start threads", true, status == .Budget_Or_Capacity_Exhausted && thread_count == start.threads, thread_count, " done, then no budget")
	release = 1
	system.word_wake(&release, THREAD_CAPACITY)
	for thread in threads[:thread_count] {
		system.thread_wait(thread)
	}
	after_threads, _ := system.budget_read()
	note("end these threads", false, after_threads.threads == start.threads && pages_sub_used() == start_used && pages_charge() == start_charge, "each page returns")

	// A part of the budget becomes a new strict child budget.
	part, part_status := system.budget_create({pages = PART_PAGES, limit_pages = PART_PAGES})
	note("take 256 pages for a new budget", false, part_status == .Succeeded && budget_free_pages(part) == PART_PAGES, "done")
	first, first_status := system.memory_create(FIRST_PAGES, part)
	note("create 200 pages with the new budget", false, first_status == .Succeeded && budget_free_pages(part) == PART_PAGES - op.memory_cost(FIRST_PAGES), "done")
	_, second_status := system.memory_create(SECOND_PAGES, part)
	note("create 100 pages more with it", true, second_status == .Budget_Or_Capacity_Exhausted, "no budget")
	system.close(part)
	note("close the new budget, keep the memory", false, pages_sub_used() == start_used + op.memory_cost(FIRST_PAGES), "this budget pays for it")
	system.close(first)
	note("close the memory", false, pages_sub_used() == start_used && pages_charge() == start_charge, "each page returns")

	// The budget paid for one process: this one.
	_, status = system.call(.Process_Create, u64(system.own_budget()), 0, 0)
	note("create a process", true, status == .Budget_Or_Capacity_Exhausted, "no budget")

	// Two-bound elastic hierarchy: isolated sandbox -> elastic container (0..640)
	// with elastic A (64..640), tight S (128..128), and elastic B (64..640).
	CONTAINER_LIMIT :: u64(640)
	sandbox, sb_status := system.budget_create({pages = CONTAINER_LIMIT, limit_pages = CONTAINER_LIMIT})
	container, ct_status := system.budget_create({pages = 0, limit_pages = CONTAINER_LIMIT}, from = sandbox)
	child_a, a_status := system.budget_create({pages = 64, limit_pages = CONTAINER_LIMIT}, from = container)
	child_s, s_status := system.budget_create({pages = 128, limit_pages = 128}, from = container)
	child_b, b_status := system.budget_create({pages = 64, limit_pages = CONTAINER_LIMIT}, from = container)
	arena_a, aa_status := system.memory_create(512, child_a, {.Uncommitted})
	a_meta := op.memory_cost(512) - 512
	a_target := (64 - a_meta) + (CONTAINER_LIMIT - 64 - 128 - 64)
	t0 := system.time()
	a_committed: u64 = 0
	a_grow_ok := sb_status == .Succeeded && ct_status == .Succeeded && a_status == .Succeeded && s_status == .Succeeded && b_status == .Succeeded && aa_status == .Succeeded && a_target > 64
	for a_grow_ok && a_committed < a_target {
		chunk := min(u64(64), a_target - a_committed)
		r := [1]op.Page_Range{{first = a_committed, page_count = chunk}}
		changed, c_status := system.memory_commit(arena_a, r[:], child_a)
		if c_status != .Succeeded || changed != chunk {
			a_grow_ok = false
			break
		}
		a_committed += chunk
	}
	grow_ms := system.time() - t0
	over_range := [1]op.Page_Range{{first = a_committed, page_count = 1}}
	_, over_status := system.memory_commit(arena_a, over_range[:], child_a)

	// Tight sibling S commits reserved pages unconditionally while container is full.
	arena_s, as_status := system.memory_create(100, child_s, {.Uncommitted})
	s_range := [1]op.Page_Range{{first = 0, page_count = 100}}
	s_changed, s_commit_status := system.memory_commit(arena_s, s_range[:], child_s)

	// Elastic sibling B commits inside its own reserve, then fails elastic commit.
	arena_b, ab_status := system.memory_create(160, child_b, {.Uncommitted})
	b_res_range := [1]op.Page_Range{{first = 0, page_count = 32}}
	b_res_changed, b_res_status := system.memory_commit(arena_b, b_res_range[:], child_b)
	b_ela_range := [1]op.Page_Range{{first = 32, page_count = 64}}
	_, b_ela_fail_status := system.memory_commit(arena_b, b_ela_range[:], child_b)

	day1_part1_ok := a_grow_ok && grow_ms < 500 && over_status == .Budget_Or_Capacity_Exhausted && as_status == .Succeeded && s_commit_status == .Succeeded && s_changed == 100 && ab_status == .Succeeded && b_res_status == .Succeeded && b_res_changed == 32 && b_ela_fail_status == .Budget_Or_Capacity_Exhausted
	note("elastic arena, tight sibling, ceiling", true, day1_part1_ok, "reserved kept, elastic capped")

	// Decommit in A returns pages immediately; B commits after cooldown with no handle close.
	decommit_range := [1]op.Page_Range{{first = 128, page_count = 192}}
	decommitted, dec_status := system.memory_decommit(arena_a, decommit_range[:])
	b_recovered := false
	recovery_deadline := system.time() + 3000
	for system.time() < recovery_deadline {
		changed, st := system.memory_commit(arena_b, b_ela_range[:], child_b)
		if st == .Succeeded && changed == 64 {
			b_recovered = true
			break
		}
		system.sleep(system.time() + 50)
	}

	// Grandchild G grows elastically under A without any root ring, then live Budget_Update.
	grandchild, g_status := system.budget_create({pages = 0, limit_pages = 128}, from = child_a)
	arena_g, ag_status := system.memory_create(128, grandchild, {.Uncommitted})
	g_range := [1]op.Page_Range{{first = 0, page_count = 64}}
	g_changed, g_commit_status := system.memory_commit(arena_g, g_range[:], grandchild)
	upd_raise_status := system.budget_update(grandchild, 16, 256)
	g_bounds, g_bounds_status := system.budget_read_pages(grandchild)
	upd_low_status := system.budget_update(grandchild, 16, 32)

	if arena_g != 0 { system.close(arena_g) }
	if grandchild != 0 { system.close(grandchild) }
	if arena_b != 0 { system.close(arena_b) }
	if child_b != 0 { system.close(child_b) }
	if arena_s != 0 { system.close(arena_s) }
	if child_s != 0 { system.close(child_s) }
	if arena_a != 0 { system.close(arena_a) }
	if child_a != 0 { system.close(child_a) }
	if container != 0 { system.close(container) }
	if sandbox != 0 { system.close(sandbox) }

	day1_part2_ok := dec_status == .Succeeded && decommitted == 192 && b_recovered && g_status == .Succeeded && ag_status == .Succeeded && g_commit_status == .Succeeded && g_changed == 64 && upd_raise_status == .Succeeded && g_bounds_status == .Succeeded && g_bounds.reserved == 16 && g_bounds.limit == 256 && upd_low_status == .Wrong_State && pages_sub_used() == start_used && pages_charge() == start_charge
	note("decommit, grandchild, budget_update", false, day1_part2_ok, "elastic returned, bounds updated")

	// Layer 3: purgeable/reclaimable memory (.Reclaimable / .Pin) + synchronous
	// reclaim before refusal cooldown + strict budget protection.
	r_sandbox, rsb_st := system.budget_create({pages = CONTAINER_LIMIT, limit_pages = CONTAINER_LIMIT})
	r_container, rct_st := system.budget_create({pages = 0, limit_pages = CONTAINER_LIMIT}, from = r_sandbox)
	r_a, ra_st := system.budget_create({pages = 64, limit_pages = CONTAINER_LIMIT}, from = r_container)
	r_s, rs_st := system.budget_create({pages = 128, limit_pages = 128}, from = r_container)
	r_b, rb_st := system.budget_create({pages = 64, limit_pages = CONTAINER_LIMIT}, from = r_container)
	cache_a, rca_st := system.memory_create(512, r_a, {.Uncommitted})
	cache_map, rcm_st := system.memory_map(cache_a, {.Write})
	r_ok := rsb_st == .Succeeded && rct_st == .Succeeded && ra_st == .Succeeded && rs_st == .Succeeded && rb_st == .Succeeded && rca_st == .Succeeded && rcm_st == .Succeeded
	if r_ok {
		// 1. Intact round-trip under no pressure: sentinel values survive .Reclaimable -> .Pin.
		p256 := [1]op.Page_Range{{first = 0, page_count = 256}}
		c256, c256_st := system.memory_commit(cache_a, p256[:], r_a)
		words := ([^]u64)(cache_map)
		if c256_st == .Succeeded && c256 == 256 {
			for p in u64(0) ..< 256 {
				words[p * (system.PAGE_SIZE / size_of(u64))] = 0xCAFE_0000 + p
			}
			m256, m256_st := system.memory_reclaimable(cache_a, p256[:])
			intact0, disc0, pin0_st := system.memory_pin(cache_a, p256[:])
			data_intact := m256_st == .Succeeded && m256 == 256 && pin0_st == .Succeeded && intact0 == 256 && disc0 == 0
			for p in u64(0) ..< 256 {
				if !data_intact {
					break
				}
				if words[p * (system.PAGE_SIZE / size_of(u64))] != 0xCAFE_0000 + p {
					data_intact = false
				}
			}
			r_ok &&= data_intact
		} else {
			r_ok = false
		}

		// 2. Fill container to 100% with reclaimable pages in r_a + strict cache in r_s.
		rest := [1]op.Page_Range{{first = 256, page_count = a_target - 256}}
		crest, crest_st := system.memory_commit(cache_a, rest[:], r_a)
		r_ok &&= crest_st == .Succeeded && crest == a_target - 256
		for p in u64(256) ..< a_target {
			if !r_ok {
				break
			}
			words[p * (system.PAGE_SIZE / size_of(u64))] = 0xCAFE_0000 + p
		}
		all_a := [1]op.Page_Range{{first = 0, page_count = a_target}}
		mall, mall_st := system.memory_reclaimable(cache_a, all_a[:])
		r_ok &&= mall_st == .Succeeded && mall == a_target

		cache_s, rcs_st := system.memory_create(96, r_s, {.Uncommitted})
		s64 := [1]op.Page_Range{{first = 0, page_count = 64}}
		cs64, cs64_st := system.memory_commit(cache_s, s64[:], r_s)
		ms64, ms64_st := system.memory_reclaimable(cache_s, s64[:])
		r_ok &&= rcs_st == .Succeeded && cs64_st == .Succeeded && cs64 == 64 && ms64_st == .Succeeded && ms64 == 64

		// 3. Elastic sibling r_b commits 300 pages in ONE call -> succeeds on first try via sync reclaim!
		r_arena_b, rab_st := system.memory_create(320, r_b, {.Uncommitted})
		b300 := [1]op.Page_Range{{first = 0, page_count = 300}}
		rt0 := system.time()
		cb300, cb300_st := system.memory_commit(r_arena_b, b300[:], r_b)
		r_elapsed := system.time() - rt0
		r_ok &&= rab_st == .Succeeded && cb300_st == .Succeeded && cb300 == 300 && r_elapsed < 500

		// 4. r_a calls Pin and observes explicit discarded pages; strict r_s stays 100% intact!
		intact1, disc1, pin1_st := system.memory_pin(cache_a, all_a[:])
		r_ok &&= pin1_st == .Succeeded && disc1 >= 237 && intact1 + disc1 == a_target
		s_intact, s_disc, spin_st := system.memory_pin(cache_s, s64[:])
		r_ok &&= spin_st == .Succeeded && s_intact == 64 && s_disc == 0

		if r_arena_b != 0 { system.close(r_arena_b) }
		if cache_s != 0 { system.close(cache_s) }
	}
	if cache_map != nil { system.memory_unmap(cache_map) }
	if cache_a != 0 { system.close(cache_a) }
	if r_b != 0 { system.close(r_b) }
	if r_s != 0 { system.close(r_s) }
	if r_a != 0 { system.close(r_a) }
	if r_container != 0 { system.close(r_container) }
	if r_sandbox != 0 { system.close(r_sandbox) }
	r_ok &&= pages_sub_used() == start_used && pages_charge() == start_charge
	note("reclaimable cache, sync reclaim, pin", false, r_ok, "intact, sync reclaimed, pinned")

	// Layer 4: container memory pressure word (Normal/High/Critical with
	// hysteresis, non-reclaimable accounting, read-only page, and Word_Wait).
	P_LIMIT :: u64(1000)
	p_sandbox, psb_st := system.budget_create({pages = P_LIMIT, limit_pages = P_LIMIT})
	p_container, pct_st := system.budget_create({pages = 0, limit_pages = P_LIMIT}, from = p_sandbox)
	p_child, pch_st := system.budget_create({pages = 0, limit_pages = P_LIMIT}, from = p_container)
	p_mem, pm_st := system.budget_read_pressure_page(p_container)
	_, p_bad_map_st := system.memory_map(p_mem, {.Write})
	p_ptr, p_map_st := system.memory_map(p_mem, {})
	p_arena, pa_st := system.memory_create(1024, p_child, {.Uncommitted})
	p_ok := psb_st == .Succeeded && pct_st == .Succeeded && pch_st == .Succeeded && pm_st == .Succeeded && p_bad_map_st == .Grant_Or_Right_Missing && p_map_st == .Succeeded && pa_st == .Succeeded
	if p_ok {
		p_page := (^op.Budget_Pressure_Page)(p_ptr)
		p_ok &&= intrinsics.atomic_load(&p_page.level) == u32(op.Memory_Pressure_Level.Normal)
		pressure_watch_page = p_page
		pressure_seen = {}
		intrinsics.atomic_store(&pressure_seen_count, 0)
		intrinsics.atomic_store(&pressure_watch_ready, 0)
		watcher, w_st := system.thread_start(pressure_watcher, nil)
		p_ok &&= w_st == .Succeeded
		if w_st == .Succeeded {
			wait_until_count :: proc "contextless" (target: u32) -> bool {
				dl := system.time() + 2000
				for intrinsics.atomic_load(&pressure_seen_count) < target && system.time() < dl {
					system.word_wait(&pressure_seen_count, intrinsics.atomic_load(&pressure_seen_count), dl)
				}
				return intrinsics.atomic_load(&pressure_seen_count) >= target
			}
			ready_dl := system.time() + 2000
			for intrinsics.atomic_load(&pressure_watch_ready) == 0 && system.time() < ready_dl {
				system.word_wait(&pressure_watch_ready, 0, ready_dl)
			}
			// 75% stays Normal.
			_, st1 := system.memory_commit(p_arena, []op.Page_Range{{first = 0, page_count = 750}}, p_child)
			p_ok &&= st1 == .Succeeded && intrinsics.atomic_load(&p_page.level) == u32(op.Memory_Pressure_Level.Normal)
			// 81% enters High -> wakes watcher (1).
			_, st2 := system.memory_commit(p_arena, []op.Page_Range{{first = 750, page_count = 60}}, p_child)
			p_ok &&= st2 == .Succeeded && intrinsics.atomic_load(&p_page.level) == u32(op.Memory_Pressure_Level.High) && wait_until_count(1)
			// 73% stays High (hysteresis 70%..80%).
			_, st3 := system.memory_decommit(p_arena, []op.Page_Range{{first = 730, page_count = 80}})
			p_ok &&= st3 == .Succeeded && intrinsics.atomic_load(&p_page.level) == u32(op.Memory_Pressure_Level.High)
			// 96% enters Critical -> wakes watcher (2).
			_, st4 := system.memory_commit(p_arena, []op.Page_Range{{first = 730, page_count = 230}}, p_child)
			p_ok &&= st4 == .Succeeded && intrinsics.atomic_load(&p_page.level) == u32(op.Memory_Pressure_Level.Critical) && wait_until_count(2)
			// 89% stays Critical (hysteresis 85%..95%).
			_, st5 := system.memory_decommit(p_arena, []op.Page_Range{{first = 890, page_count = 70}})
			p_ok &&= st5 == .Succeeded && intrinsics.atomic_load(&p_page.level) == u32(op.Memory_Pressure_Level.Critical)
			// Marking 300 pages Reclaimable drops non-reclaimable to 59% -> Normal -> wakes watcher (3).
			_, st6 := system.memory_reclaimable(p_arena, []op.Page_Range{{first = 0, page_count = 300}})
			p_ok &&= st6 == .Succeeded && intrinsics.atomic_load(&p_page.level) == u32(op.Memory_Pressure_Level.Normal) && wait_until_count(3)

			system.thread_wait(watcher)
			p_ok &&= pressure_seen[0] == u32(op.Memory_Pressure_Level.High) && pressure_seen[1] == u32(op.Memory_Pressure_Level.Critical) && pressure_seen[2] == u32(op.Memory_Pressure_Level.Normal) && intrinsics.atomic_load(&p_page.transitions) >= 3
		}
	}
	if p_ptr != nil { system.memory_unmap(p_ptr) }
	if p_mem != 0 { system.close(p_mem) }
	if p_arena != 0 { system.close(p_arena) }
	if p_child != 0 { system.close(p_child) }
	if p_container != 0 { system.close(p_container) }
	if p_sandbox != 0 { system.close(p_sandbox) }
	p_ok &&= pages_sub_used() == start_used && pages_charge() == start_charge
	note("memory pressure word & word_wait", false, p_ok, "Normal->High->Critical->Normal")

	wrong: u64
	for &row in rows[:row_count] {
		if !row.correct {
			wrong += 1
			system.log_fact(.Info, Wrong_Answer{pages = row.pages, step = value_kinds.text_field(row.text, 48), answer = value_kinds.text_field(string(row.buffer[:row.count]), 48)})
		}
	}
	if wrong == 0 {
		system.log_fact(.Info, Budget_Held{memory_objects = u64(object_count), threads = u64(thread_count)})
	}

	for {
		frame := interface.window_frame_start(&window_memory, &window)
		// Each line is a line of a table: its text 3 pixels under its top.
		column := interface.column_of({12, 9, WIDTH - 24, HEIGHT - 9})
		interface.cell_text(&frame, interface.column_take(&column, LINE), "no object comes from nothing: a budget pays for each page,", graphics.colors.dim)
		interface.cell_text(&frame, interface.column_take(&column, LINE), "each process and each thread. what ends returns to its budget.", graphics.colors.dim)
		interface.column_take(&column, LINE / 2)
		sizes := [3]interface.Size{interface.pixels(ANSWER_X - 12), interface.pixels(BAR_X - ANSWER_X), interface.share()}
		cells: [3]interface.Area
		interface.row_split(interface.column_take(&column, LINE), sizes[:], cells[:])
		interface.cell_text(&frame, cells[0], "the process asks", graphics.colors.dim)
		interface.cell_text(&frame, cells[1], "the kernel answers", graphics.colors.dim)
		interface.cell_text(&frame, cells[2], "pages of the budget", graphics.colors.dim)
		for &row, index in rows[:row_count] {
			line := interface.column_take(&column, LINE)
			interface.table_band(&frame, {line.x - 6, line.y, line.width + 12, line.height}, index)
			interface.row_split(line, sizes[:], cells[:])
			interface.cell_text(&frame, cells[0], row.text, graphics.colors.text)
			// The expected answer, a refusal too, is the expected answer of
			// the rules; another answer is a check that did not pass. The
			// words of the answer say whether it is a refusal.
			color := row.correct ? graphics.colors.process : graphics.colors.failed
			interface.cell_text(&frame, cells[1], string(row.buffer[:row.count]), color)
			// The pages of a budget are memory.
			interface.bar_with_value(&frame, cells[2], BAR_WIDTH, row.pages, start.pages, graphics.colors.memory)
		}
		interface.window_frame_end(&window_memory.drawing, &frame, &window)
		display.wait(&window)
		for _ in interface.window_next_event(&window_memory.drawing, &window) {
		}
	}
}
