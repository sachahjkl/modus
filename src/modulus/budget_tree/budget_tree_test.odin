#+build !freestanding
#+build !modus
package budget_tree

import "core:odin/ast"
import "core:odin/parser"
import "core:os"
import "core:strings"
import "core:testing"

@(test)
day_one_breaking_scenario :: proc(t: ^testing.T) {
	nodes: [16]Node
	ROOT :: u32(1)
	S :: u32(2)
	APPS :: u32(3)
	A :: u32(4)
	B :: u32(5)
	S2 :: u32(6)
	C :: u32(7)

	TOTAL :: u64(1000)
	HEADROOM :: u64(200)
	APPS_LIMIT :: TOTAL - HEADROOM // 800

	init_root(nodes[:], ROOT, TOTAL)
	testing.expect(t, check_invariants(nodes[:], ROOT, TOTAL))

	// System service S: tight (reserved == limit == 100), commits 40 of its 100.
	testing.expect_value(t, create_child(nodes[:], ROOT, S, 100, 0, 10, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, nodes[S].limit, u64(100))
	testing.expect_value(t, spend(nodes[:], S, 40, 10, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)

	// Apps container: reserved = 0, limit = 800.
	testing.expect_value(t, create_child(nodes[:], ROOT, APPS, 0, APPS_LIMIT, 10, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)

	// Elastic apps A and B under apps: reserved = 50 each, limit = APPS_LIMIT.
	testing.expect_value(t, create_child(nodes[:], APPS, A, 50, APPS_LIMIT, 10, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], APPS, B, 50, APPS_LIMIT, 10, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect(t, check_invariants(nodes[:], ROOT, TOTAL))

	// A commits repeatedly past reserved all the way to apps.limit - B.reserved = 750.
	// Succeeding elastic commits never stall or latch cooldown.
	for _ in 0 ..< 15 {
		testing.expect_value(t, spend(nodes[:], A, 50, 10, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
		testing.expect_value(t, nodes[A].elastic_cooldown_until_ms, u64(0))
		testing.expect_value(t, nodes[A].elastic_refusals, u64(0))
	}
	testing.expect_value(t, nodes[A].own, u64(750))
	testing.expect_value(t, nodes[APPS].charge, u64(800))

	// One more page for A exhausts apps.limit (B's 50 reserved pages stay protected).
	testing.expect_value(t, spend(nodes[:], A, 1, 10, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Shared_Pool)
	testing.expect_value(t, nodes[A].elastic_refusals, u64(1))
	testing.expect_value(t, nodes[A].elastic_cooldown_until_ms, u64(10 + ELASTIC_REFUSAL_COOLDOWN_MS))

	// While A holds apps.limit:
	// 1. S commits its remaining 60 reserved pages: succeeds unconditionally.
	testing.expect_value(t, spend(nodes[:], S, 60, 10, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, nodes[S].own, u64(100))
	// 2. Root starts a new system process S2 (reserved = 80) from system headroom: succeeds.
	testing.expect_value(t, create_child(nodes[:], ROOT, S2, 80, 80, 10, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, spend(nodes[:], S2, 80, 10, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	// 3. B commits its own 50 reserved pages: succeeds unconditionally.
	testing.expect_value(t, spend(nodes[:], B, 50, 10, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	// 4. B attempts elastic commit: refused with Shared_Pool and latches cooldown.
	testing.expect_value(t, spend(nodes[:], B, 10, 20, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Shared_Pool)
	testing.expect_value(t, nodes[B].elastic_refusals, u64(1))
	testing.expect_value(t, nodes[B].elastic_cooldown_until_ms, u64(20 + ELASTIC_REFUSAL_COOLDOWN_MS))
	// Retrying during cooldown returns Cooldown without extending deadline.
	testing.expect_value(t, spend(nodes[:], B, 10, 500, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Cooldown)
	testing.expect_value(t, nodes[B].elastic_cooldown_until_ms, u64(20 + ELASTIC_REFUSAL_COOLDOWN_MS))

	// A returns half its arena (375 pages) via Memory_Decommit.
	give_back(nodes[:], A, 375)
	testing.expect_value(t, nodes[A].own, u64(375))
	testing.expect_value(t, nodes[APPS].charge, u64(425))
	testing.expect(t, check_invariants(nodes[:], ROOT, TOTAL))

	// During B's cooldown, B's elastic commit is still refused.
	testing.expect_value(t, spend(nodes[:], B, 200, 1019, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Cooldown)
	// Once cooldown elapses, B immediately commits the freed elastic pages.
	testing.expect_value(t, spend(nodes[:], B, 200, 1020, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, nodes[B].own, u64(250))

	// A creates child budget C (reserved = 0, limit = APPS_LIMIT) and C grows elastically.
	testing.expect_value(t, create_child(nodes[:], A, C, 0, APPS_LIMIT, 1020, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, spend(nodes[:], C, 100, 1020, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, nodes[C].own, u64(100))
	testing.expect_value(t, nodes[A].sub_used, u64(475))
	testing.expect_value(t, nodes[A].charge, u64(475))
	testing.expect_value(t, nodes[APPS].charge, u64(725))
	testing.expect(t, check_invariants(nodes[:], ROOT, TOTAL))
}

@(test)
cooldown_never_triggers_on_own_limit_or_reserved :: proc(t: ^testing.T) {
	nodes: [8]Node
	ROOT :: u32(1)
	TIGHT :: u32(2)
	ELASTIC :: u32(3)
	SIBLING :: u32(4)

	init_root(nodes[:], ROOT, 500)
	testing.expect_value(t, create_child(nodes[:], ROOT, TIGHT, 100, 100, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], ROOT, ELASTIC, 100, 300, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], ROOT, SIBLING, 0, 500, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)

	// Tight budget hitting its own limit never latches cooldown.
	testing.expect_value(t, spend(nodes[:], TIGHT, 101, 50, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Own_Limit)
	testing.expect_value(t, nodes[TIGHT].elastic_cooldown_until_ms, u64(0))
	testing.expect_value(t, nodes[TIGHT].elastic_refusals, u64(0))

	// Elastic budget hitting its own limit never latches cooldown.
	testing.expect_value(t, spend(nodes[:], ELASTIC, 301, 50, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Own_Limit)
	testing.expect_value(t, nodes[ELASTIC].elastic_cooldown_until_ms, u64(0))
	testing.expect_value(t, nodes[ELASTIC].elastic_refusals, u64(0))

	// Sibling takes the remaining 300 pages of root pool.
	testing.expect_value(t, spend(nodes[:], SIBLING, 300, 50, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)

	// Elastic fails on shared pool -> cooldown latches.
	testing.expect_value(t, spend(nodes[:], ELASTIC, 150, 50, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Shared_Pool)
	testing.expect_value(t, nodes[ELASTIC].elastic_cooldown_until_ms, u64(1050))
	testing.expect_value(t, nodes[ELASTIC].elastic_refusals, u64(1))

	// Even during cooldown, spends strictly inside ELASTIC.reserved succeed immediately.
	testing.expect_value(t, spend(nodes[:], ELASTIC, 40, 60, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, spend(nodes[:], ELASTIC, 60, 60, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, nodes[ELASTIC].own, u64(100))
	testing.expect(t, check_invariants(nodes[:], ROOT, 500))
}

@(test)
parent_reservation_shields_grandparent_from_elastic_child :: proc(t: ^testing.T) {
	nodes: [8]Node
	ROOT :: u32(1)
	PARENT :: u32(2)
	CHILD :: u32(3)
	HOG :: u32(4)

	init_root(nodes[:], ROOT, 400)
	testing.expect_value(t, create_child(nodes[:], ROOT, PARENT, 200, 400, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], ROOT, HOG, 0, 400, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	// Hog consumes all remaining 200 unreserved pages of root.
	testing.expect_value(t, spend(nodes[:], HOG, 200, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)

	// Child under PARENT has reserved = 0, limit = 400.
	// Spending up to 200 is absorbed by PARENT.reserved without needing any pages from ROOT.
	testing.expect_value(t, create_child(nodes[:], PARENT, CHILD, 0, 400, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, spend(nodes[:], CHILD, 200, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, nodes[PARENT].charge, u64(200))
	testing.expect_value(t, nodes[CHILD].elastic_refusals, u64(0))

	// Page 201 spills past PARENT.reserved into ROOT (exhausted by HOG).
	testing.expect_value(t, spend(nodes[:], CHILD, 1, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Shared_Pool)
	testing.expect_value(t, nodes[CHILD].elastic_refusals, u64(1))
	testing.expect(t, check_invariants(nodes[:], ROOT, 400))
}

@(test)
mid_tree_release_reparents_live_objects_and_grandchildren :: proc(t: ^testing.T) {
	nodes: [8]Node
	ROOT :: u32(1)
	MID :: u32(2)
	GRAND_A :: u32(3)
	GRAND_B :: u32(4)

	init_root(nodes[:], ROOT, 1000)
	testing.expect_value(t, create_child(nodes[:], ROOT, MID, 300, 800, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, spend(nodes[:], MID, 50, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], MID, GRAND_A, 100, 400, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], MID, GRAND_B, 0, 400, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, spend(nodes[:], GRAND_A, 30, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, spend(nodes[:], GRAND_B, 40, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	// MID: own = 50, child_sub_used = 70, sub_used = 120, child_charge = 140, charge = max(300, 190) = 300.
	testing.expect_value(t, nodes[ROOT].charge, u64(300))
	testing.expect_value(t, nodes[ROOT].sub_used, u64(120))
	testing.expect(t, check_invariants(nodes[:], ROOT, 1000))

	// Release MID: MID's unused reservation (300 - 190 = 110) returns to ROOT immediately;
	// MID.own (50) moves to ROOT.own; GRAND_A and GRAND_B reparent to ROOT.
	release_child(nodes[:], MID)
	testing.expect(t, !nodes[MID].live)
	testing.expect_value(t, nodes[GRAND_A].parent, ROOT)
	testing.expect_value(t, nodes[GRAND_B].parent, ROOT)
	testing.expect_value(t, nodes[ROOT].own, u64(50))
	testing.expect_value(t, nodes[ROOT].sub_used, u64(120))
	testing.expect_value(t, nodes[ROOT].charge, u64(190))
	testing.expect(t, check_invariants(nodes[:], ROOT, 1000))

	// Returning reparented objects and grandchildren brings ROOT back to zero.
	give_back(nodes[:], GRAND_A, 30)
	give_back(nodes[:], GRAND_B, 40)
	release_child(nodes[:], GRAND_A)
	release_child(nodes[:], GRAND_B)
	give_back(nodes[:], ROOT, 50)
	testing.expect_value(t, nodes[ROOT].own, u64(0))
	testing.expect_value(t, nodes[ROOT].sub_used, u64(0))
	testing.expect_value(t, nodes[ROOT].charge, u64(0))
	testing.expect(t, check_invariants(nodes[:], ROOT, 1000))
}

@(test)
bounds_validation_and_peak_tracking :: proc(t: ^testing.T) {
	nodes: [8]Node
	ROOT :: u32(1)
	CHILD :: u32(2)
	GRAND :: u32(3)

	init_root(nodes[:], ROOT, 1000)

	// limit_arg != 0 && limit_arg < reserved -> Invalid_Bounds.
	testing.expect_value(t, create_child(nodes[:], ROOT, CHILD, 100, 50, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Invalid_Bounds)
	// limit_arg > parent.limit -> Parent_Limit.
	testing.expect_value(t, create_child(nodes[:], ROOT, CHILD, 100, 1001, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Parent_Limit)
	// limit_arg == 0 defaults to reserved.
	testing.expect_value(t, create_child(nodes[:], ROOT, CHILD, 100, 0, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, nodes[CHILD].limit, u64(100))

	// Spend, carve reserved grandchild, return, spend again: peak_used holds high-water demand.
	testing.expect_value(t, spend(nodes[:], CHILD, 30, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, nodes[CHILD].peak_used, u64(30))
	testing.expect_value(t, create_child(nodes[:], CHILD, GRAND, 40, 40, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, nodes[CHILD].peak_used, u64(70))
	testing.expect_value(t, available_own(&nodes[CHILD]), u64(30))
	// Overflow-safe check against max(u64).
	testing.expect_value(t, spend(nodes[:], CHILD, max(u64), 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Own_Limit)
	give_back(nodes[:], CHILD, 30)
	testing.expect_value(t, nodes[CHILD].peak_used, u64(70))
	release_child(nodes[:], GRAND)
	testing.expect_value(t, nodes[CHILD].peak_used, u64(70))
	testing.expect_value(t, available_own(&nodes[CHILD]), u64(100))
	testing.expect(t, check_invariants(nodes[:], ROOT, 1000))
}

@(test)
update_bounds_raises_lowers_and_enforces_constraints :: proc(t: ^testing.T) {
	nodes: [8]Node
	ROOT :: u32(1)
	APPS :: u32(2)
	APP_A :: u32(3)
	CHILD :: u32(4)

	init_root(nodes[:], ROOT, 1000)
	testing.expect_value(t, create_child(nodes[:], ROOT, APPS, 0, 800, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], APPS, APP_A, 100, 400, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, spend(nodes[:], APP_A, 150, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], APP_A, CHILD, 50, 250, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	// APP_A: own = 150, child_charge = 50, demand = 200, charge = 200, limit = 400.

	// Root budget cannot be updated.
	testing.expect_value(t, update_bounds(nodes[:], ROOT, 0, 500, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Invalid_Bounds)
	// limit < reserved refused.
	testing.expect_value(t, update_bounds(nodes[:], APP_A, 300, 200, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Invalid_Bounds)
	// limit > parent.limit refused.
	testing.expect_value(t, update_bounds(nodes[:], APP_A, 100, 801, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Parent_Limit)
	// limit below live demand (200) refused.
	testing.expect_value(t, update_bounds(nodes[:], APP_A, 100, 199, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Below_Demand)
	// limit below live child limit (250) refused.
	testing.expect_value(t, update_bounds(nodes[:], APP_A, 100, 240, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Below_Demand)

	// Raise APP_A reserved to 300 and limit to 600: propagates +100 charge to APPS and ROOT.
	testing.expect_value(t, update_bounds(nodes[:], APP_A, 300, 600, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, nodes[APP_A].reserved, u64(300))
	testing.expect_value(t, nodes[APP_A].limit, u64(600))
	testing.expect_value(t, nodes[APP_A].charge, u64(300))
	testing.expect_value(t, nodes[APPS].charge, u64(300))
	testing.expect(t, check_invariants(nodes[:], ROOT, 1000))

	// Lower APP_A reserved back to 50 and limit to 250 (matching CHILD.limit): immediately frees 100 charge from APPS.
	testing.expect_value(t, update_bounds(nodes[:], APP_A, 50, 250, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, nodes[APP_A].charge, u64(200))
	testing.expect_value(t, nodes[APPS].charge, u64(200))
	testing.expect(t, check_invariants(nodes[:], ROOT, 1000))

	// Raising APP_A reserved past APPS.limit (800) fails atomically without mutating state.
	testing.expect_value(t, update_bounds(nodes[:], APP_A, 801, 801, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Parent_Limit)
	testing.expect_value(t, nodes[APP_A].reserved, u64(50))
	testing.expect_value(t, nodes[APP_A].limit, u64(250))

	// Lowering CHILD and APP_A after decommit keeps peak_used intact even when new limit < peak_used.
	release_child(nodes[:], CHILD)
	give_back(nodes[:], APP_A, 120) // APP_A own = 30, peak_used = 200.
	testing.expect_value(t, update_bounds(nodes[:], APP_A, 30, 50, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, nodes[APP_A].peak_used, u64(200))
	testing.expect_value(t, nodes[APP_A].limit, u64(50))
	testing.expect(t, check_invariants(nodes[:], ROOT, 1000))
}

@(test)
randomized_stress_preserves_every_invariant :: proc(t: ^testing.T) {
	nodes: [32]Node
	ROOT :: u32(1)
	TOTAL :: u64(4096)
	init_root(nodes[:], ROOT, TOTAL)

	rng: u64 = 0x9E37_79B9_7F4A_7C15
	next_rand :: proc(state: ^u64) -> u64 {
		x := state^
		x ~= x << 13
		x ~= x >> 7
		x ~= x << 17
		state^ = x
		return x
	}

	now_ms: u64 = 100
	for step in 0 ..< 10_000 {
		now_ms += next_rand(&rng) % 250
		action := next_rand(&rng) % 12
		switch {
		case action < 3:
			// Create a child under a random live node.
			live_list: [32]u32
			live_count := 0
			free_slot: u32 = 0
			for i := u32(1); i < u32(len(nodes)); i += 1 {
				if nodes[i].live {
					live_list[live_count] = i
					live_count += 1
				} else if free_slot == 0 {
					free_slot = i
				}
			}
			if free_slot != 0 && live_count > 0 {
				parent := live_list[next_rand(&rng) % u64(live_count)]
				p_limit := nodes[parent].limit
				reserved := p_limit == 0 ? 0 : next_rand(&rng) % (min(p_limit, u64(512)) + 1)
				limit_arg: u64
				if next_rand(&rng) % 2 == 0 {
					limit_arg = 0
				} else if p_limit >= reserved {
					limit_arg = reserved + (next_rand(&rng) % (p_limit - reserved + 1))
				}
				_ = create_child(nodes[:], parent, free_slot, reserved, limit_arg, now_ms, ELASTIC_REFUSAL_COOLDOWN_MS)
			}
		case action < 6:
			// Spend on a random live node.
			idx := u32(1 + next_rand(&rng) % u64(len(nodes) - 1))
			if nodes[idx].live {
				amount := next_rand(&rng) % 300
				_ = spend(nodes[:], idx, amount, now_ms, ELASTIC_REFUSAL_COOLDOWN_MS)
			}
		case action < 9:
			// Give back on a random live node.
			idx := u32(1 + next_rand(&rng) % u64(len(nodes) - 1))
			if nodes[idx].live && nodes[idx].own > 0 {
				amount := 1 + next_rand(&rng) % nodes[idx].own
				give_back(nodes[:], idx, amount)
			}
		case action < 11:
			// Update bounds on a random non-root live node.
			idx := u32(2 + next_rand(&rng) % u64(len(nodes) - 2))
			if nodes[idx].live {
				p_limit := nodes[nodes[idx].parent].limit
				new_res := p_limit == 0 ? 0 : next_rand(&rng) % (min(p_limit, u64(512)) + 1)
				new_lim := p_limit == 0 ? 0 : next_rand(&rng) % (p_limit + 1)
				_ = update_bounds(nodes[:], idx, new_res, new_lim, now_ms, ELASTIC_REFUSAL_COOLDOWN_MS)
			}
		case:
			// Release a random non-root live node.
			idx := u32(2 + next_rand(&rng) % u64(len(nodes) - 2))
			if nodes[idx].live {
				release_child(nodes[:], idx)
			}
		}
		if !testing.expectf(t, check_invariants(nodes[:], ROOT, TOTAL), "invariants broken at step %d", step) {
			return
		}
	}
}

@(test)
budget_tree_probe_spend_and_reclaim_eligibility :: proc(t: ^testing.T) {
	nodes: [16]Node
	ROOT :: u32(1)
	APPS :: u32(2)
	SVC :: u32(3)
	STRICT_SVC :: u32(4)
	APP_A :: u32(5)
	APP_B :: u32(6)
	APP_STRICT :: u32(7)

	init_root(nodes[:], ROOT, 1000)
	testing.expect_value(t, create_child(nodes[:], ROOT, APPS, 0, 700, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], ROOT, SVC, 100, 400, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], ROOT, STRICT_SVC, 100, 100, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], APPS, APP_A, 50, 700, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], APPS, APP_B, 50, 700, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], APPS, APP_STRICT, 100, 100, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)

	// APP_A fills apps container up to 700 (500 elastic + 50 reserved + 50 APP_B + 100 APP_STRICT = 700).
	testing.expect_value(t, spend(nodes[:], APP_A, 550, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, spend(nodes[:], APP_STRICT, 80, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, spend(nodes[:], SVC, 150, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)

	// probe_spend detects APPS bottleneck with exact deficit and latches NO cooldown.
	outcome, bottleneck, deficit := probe_spend(nodes[:], APP_B, 150, 100, ELASTIC_REFUSAL_COOLDOWN_MS)
	testing.expect_value(t, outcome, Spend_Outcome.Shared_Pool)
	testing.expect_value(t, bottleneck, APPS)
	testing.expect_value(t, deficit, u64(100))
	testing.expect_value(t, nodes[APP_B].elastic_cooldown_until_ms, u64(0))
	testing.expect_value(t, nodes[APP_B].elastic_refusals, u64(0))

	// APP_B can reclaim from elastic sibling APP_A, never from APP_STRICT or SVC.
	testing.expect(t, can_reclaim_victim(nodes[:], ROOT, APP_B, APPS, APP_A))
	testing.expect(t, !can_reclaim_victim(nodes[:], ROOT, APP_B, APPS, APP_STRICT))
	testing.expect(t, !can_reclaim_victim(nodes[:], ROOT, APP_B, APPS, SVC))
	testing.expect(t, !can_reclaim_victim(nodes[:], ROOT, APP_B, ROOT, SVC))

	// System service SVC hitting ROOT can reclaim from APP_A (inside apps) and itself, never from STRICT_SVC.
	testing.expect(t, can_reclaim_victim(nodes[:], ROOT, SVC, ROOT, APP_A))
	testing.expect(t, can_reclaim_victim(nodes[:], ROOT, SVC, ROOT, SVC))
	testing.expect(t, !can_reclaim_victim(nodes[:], ROOT, SVC, ROOT, STRICT_SVC))

	// Once APP_A drops to its reserved floor (50), APP_A can no longer relieve APPS.
	give_back(nodes[:], APP_A, 500)
	testing.expect(t, !can_reclaim_victim(nodes[:], ROOT, APP_B, APPS, APP_A))
	testing.expect(t, check_invariants(nodes[:], ROOT, 1000))
}

@(test)
budget_tree_reclaimable_accounting_and_reparent :: proc(t: ^testing.T) {
	nodes: [8]Node
	ROOT :: u32(1)
	APPS :: u32(2)
	CHILD :: u32(3)

	init_root(nodes[:], ROOT, 1000)
	testing.expect_value(t, create_child(nodes[:], ROOT, APPS, 0, 800, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, create_child(nodes[:], APPS, CHILD, 50, 800, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	testing.expect_value(t, spend(nodes[:], CHILD, 400, 0, ELASTIC_REFUSAL_COOLDOWN_MS), Spend_Outcome.Ok)
	add_reclaimable(nodes[:], CHILD, 250)
	testing.expect_value(t, non_reclaimable(&nodes[APPS]), u64(150))
	testing.expect_value(t, nodes[APPS].sub_reclaimable, u64(250))
	testing.expect(t, check_invariants(nodes[:], ROOT, 1000))

	sub_reclaimable(nodes[:], CHILD, 100)
	testing.expect_value(t, non_reclaimable(&nodes[APPS]), u64(250))
	testing.expect_value(t, nodes[APPS].sub_reclaimable, u64(150))
	testing.expect(t, check_invariants(nodes[:], ROOT, 1000))

	// Releasing CHILD reparents its own and own_reclaimable to APPS cleanly.
	release_child(nodes[:], CHILD)
	testing.expect_value(t, nodes[APPS].own, u64(400))
	testing.expect_value(t, nodes[APPS].own_reclaimable, u64(150))
	testing.expect_value(t, non_reclaimable(&nodes[APPS]), u64(250))
	testing.expect(t, check_invariants(nodes[:], ROOT, 1000))

	// give_back clamps own_reclaimable when own shrinks below it.
	give_back(nodes[:], APPS, 350)
	testing.expect_value(t, nodes[APPS].own, u64(50))
	testing.expect_value(t, nodes[APPS].own_reclaimable, u64(50))
	testing.expect_value(t, non_reclaimable(&nodes[APPS]), u64(0))
	testing.expect(t, check_invariants(nodes[:], ROOT, 1000))
}

// AST guard: every mutation of budget_pages or amounts.pages across src/modulus/*.odin
// must go through budget_tree.
@(private = "file")
Page_Assignments :: struct {
	found: [dynamic]string,
	src:   string,
	path:  string,
}

@(private = "file")
expr_is_budget_pages_mutation :: proc(expr: ^ast.Expr) -> bool {
	if expr == nil {
		return false
	}
	#partial switch e in expr.derived {
	case ^ast.Ident:
		return e.name == "budget_page_nodes"
	case ^ast.Index_Expr:
		return expr_is_budget_pages_mutation(e.expr)
	case ^ast.Selector_Expr:
		if e.field != nil && e.field.name == "pages" {
			if amounts, is_sel := e.expr.derived.(^ast.Selector_Expr); is_sel && amounts.field != nil && amounts.field.name == "amounts" {
				return true
			}
		}
		return expr_is_budget_pages_mutation(e.expr)
	case ^ast.Deref_Expr:
		return expr_is_budget_pages_mutation(e.expr)
	case ^ast.Paren_Expr:
		return expr_is_budget_pages_mutation(e.expr)
	}
	return false
}

@(private = "file")
page_assignments_of :: proc(path, source: string, found: ^[dynamic]string) -> bool {
	context.allocator = context.temp_allocator
	file := ast.new_from_positions(ast.File, {}, {})
	file.src = source
	file.fullpath = path
	reader := parser.default_parser()
	if !parser.parse_file(&reader, file) {
		return false
	}
	state := Page_Assignments{src = source, path = path}
	visitor := ast.Visitor {
		visit = proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
			if node == nil {
				return nil
			}
			state := (^Page_Assignments)(visitor.data)
			if assign, is_assign := node.derived.(^ast.Assign_Stmt); is_assign {
				for target in assign.lhs {
					if expr_is_budget_pages_mutation(target) {
						append(&state.found, strings.concatenate({state.path, ": ", state.src[assign.pos.offset:assign.end.offset]}, context.temp_allocator))
					}
				}
			}
			return visitor
		},
	}
	visitor.data = &state
	for declaration in file.decls {
		ast.walk(&visitor, declaration)
	}
	append(found, ..state.found[:])
	return true
}

@(test)
the_kernel_changes_budget_pages_at_this_package_alone :: proc(t: ^testing.T) {
	model: [dynamic]string
	model.allocator = context.temp_allocator
	forms := "package k\nf :: proc() {\n\tbudget_page_nodes[1].own += 1\n\tbudget_page_nodes[1] = {}\n\tbudgets[1].amounts.pages -= 1\n\tb.amounts.pages = 3\n\tamounts.pages = 5\n}\n"
	testing.expect(t, page_assignments_of("model.odin", forms, &model))
	testing.expect_value(t, len(model), 4)
	folder := "src/modulus"
	entries, read_error := os.read_all_directory_by_path(folder, context.temp_allocator)
	if !testing.expect(t, read_error == nil, "the sources of the kernel are readable") {
		return
	}
	found: [dynamic]string
	found.allocator = context.temp_allocator
	for entry in entries {
		if !strings.has_suffix(entry.name, ".odin") {
			continue
		}
		bytes, file_error := os.read_entire_file(entry.fullpath, context.temp_allocator)
		if !testing.expect(t, file_error == nil) {
			continue
		}
		testing.expectf(t, page_assignments_of(entry.fullpath, string(bytes), &found), "%s parses", entry.name)
	}
	for item in found {
		testing.expectf(t, false, "budget page accounting changes outside budget_tree: %s", item)
	}
}
