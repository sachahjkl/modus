// Pure two-bound hierarchical page budget accounting for the kernel
// (src/md/features/module_budget_request.md).
//
// Each budget carries two bounds:
//   - reserved: guaranteed pages that never fail for ancestor or sibling pressure.
//   - limit:    page ceiling for this budget and its descendants (reserved <= limit <= parent.limit).
//
// Every live node maintains:
//   - sub_used == own + sum(child.sub_used)
//   - charge   == max(reserved, own + sum(child.charge))
//   - charge   <= limit
//
// Because charge <= limit holds at every node and sub_used <= charge holds
// inductively, any spend whose delta_charge == 0 (inside reserved) succeeds
// unconditionally without reading or mutating ancestor limits. Elastic spends
// (delta_charge > 0) propagate up the ancestor chain and latch a per-budget
// refusal cooldown only when an ancestor pool is exhausted.
//
// This package holds no global state and imports nothing, so every rule runs
// under host tests as well as in the freestanding x86-64 and wasm64p32 kernels.
package budget_tree

// Default refusal cooldown for elastic spends that fail due to shared-pool
// exhaustion: bounds the cross-budget observation rate without stalling
// succeeding elastic growth or reserved spends.
ELASTIC_REFUSAL_COOLDOWN_MS :: u64(1000)

// Page accounting state of one budget slot, guarded by frame_lock in the kernel.
Node :: struct {
	live:                      bool,
	parent:                    u32,
	reserved:                  u64,
	limit:                     u64,
	own:                       u64,
	child_sub_used:            u64,
	sub_used:                  u64,
	own_reclaimable:           u64,
	child_reclaimable:         u64,
	sub_reclaimable:           u64,
	child_charge:              u64,
	charge:                    u64,
	peak_used:                 u64,
	elastic_cooldown_until_ms: u64,
	elastic_refusals:          u64,
}

// Outcome of checking or committing a page spend or child reservation.
Spend_Outcome :: enum u8 {
	Ok             = 0,
	Not_Live       = 1,
	Own_Limit      = 2,
	Shared_Pool    = 3,
	Cooldown       = 4,
	Invalid_Bounds = 5,
	Parent_Limit   = 6,
	Below_Demand   = 7,
}

@(private = "file")
saturating_add :: proc "contextless" (a, b: u64) -> u64 {
	if a > max(u64) - b {
		return max(u64)
	}
	return a + b
}

// init_root initializes the root budget node covering all physical pages of the machine.
init_root :: proc "contextless" (nodes: []Node, root_index: u32, total_pages: u64) {
	if root_index == 0 || int(root_index) >= len(nodes) {
		return
	}
	nodes[root_index] = {
		live   = true,
		parent = 0,
		limit  = total_pages,
	}
}

// available_own returns the remaining page headroom of this budget against its
// own limit (limit - (own + child_charge)), independent of parent or sibling usage.
available_own :: proc "contextless" (node: ^Node) -> u64 {
	if node == nil || !node.live {
		return 0
	}
	demand := node.own + node.child_charge
	if demand >= node.limit {
		return 0
	}
	return node.limit - demand
}

// probe_spend checks whether spending `count` pages on `index` would succeed
// without mutating any node or latching refusal cooldown. On `.Own_Limit` or
// `.Shared_Pool`, `bottleneck` names the budget whose limit is short and
// `deficit` gives the exact page shortage at that bottleneck.
probe_spend :: proc "contextless" (nodes: []Node, index: u32, count: u64, now_ms: u64, cooldown_ms: u64) -> (outcome: Spend_Outcome, bottleneck: u32, deficit: u64) {
	if index == 0 || int(index) >= len(nodes) || !nodes[index].live {
		return .Not_Live, 0, 0
	}
	if count == 0 {
		return .Ok, 0, 0
	}
	b := &nodes[index]
	avail := available_own(b)
	if count > avail {
		return .Own_Limit, index, count - avail
	}
	new_demand := b.own + b.child_charge + count
	new_charge := max(b.reserved, new_demand)
	delta := new_charge - b.charge
	if delta == 0 {
		return .Ok, 0, 0
	}
	if cooldown_ms > 0 && now_ms < b.elastic_cooldown_until_ms {
		return .Cooldown, index, 0
	}
	at := b.parent
	for steps := 0; at != 0 && steps < len(nodes); steps += 1 {
		if int(at) >= len(nodes) || !nodes[at].live {
			return .Not_Live, 0, 0
		}
		a := &nodes[at]
		a_avail := available_own(a)
		if delta > a_avail {
			return .Shared_Pool, at, delta - a_avail
		}
		a_new_demand := a.own + a.child_charge + delta
		a_new_charge := max(a.reserved, a_new_demand)
		delta = a_new_charge - a.charge
		if delta == 0 {
			break
		}
		at = a.parent
	}
	return .Ok, 0, 0
}

// top_container_of returns the depth-1 ancestor (direct child of `root_index`)
// and tree depth of `index` (0 for root, 1 for direct child of root, >= 2 for
// budgets inside a top-level container such as `apps`).
@(private = "file")
top_container_of :: proc "contextless" (nodes: []Node, root_index: u32, index: u32) -> (container: u32, depth: int, ok: bool) {
	if index == 0 || int(index) >= len(nodes) || !nodes[index].live {
		return 0, 0, false
	}
	if index == root_index {
		return 0, 0, true
	}
	at := index
	last := index
	d := 0
	for steps := 0; steps < len(nodes); steps += 1 {
		if at == root_index {
			return last, d, true
		}
		if at == 0 || int(at) >= len(nodes) || !nodes[at].live {
			return 0, 0, false
		}
		last = at
		at = nodes[at].parent
		d += 1
	}
	return 0, 0, false
}

// can_reclaim_victim reports whether `caller` hitting `bottleneck` may
// synchronously reclaim pages from `victim`:
//   1. `victim` must be live and elastic (`limit > reserved`); strict budgets
//      never expose reclaimable pages to other budgets.
//   2. Non-escalation: a caller inside a container (depth >= 2, such as under
//      `apps`) can reclaim only within its own depth-1 container and never from
//      a peer system service under root; root and depth-1 system services can
//      reclaim from depth >= 2 containers or from themselves.
//   3. Subtree and effective relief: `victim` must lie inside `bottleneck`'s
//      subtree and every node strictly below `bottleneck` on the path from
//      `victim` must have `own + child_charge > reserved` so returning one page
//      from `victim` reduces `bottleneck`'s charge (or `caller`'s own demand).
can_reclaim_victim :: proc "contextless" (nodes: []Node, root_index: u32, caller: u32, bottleneck: u32, victim: u32) -> bool {
	if root_index == 0 || caller == 0 || bottleneck == 0 || victim == 0 {
		return false
	}
	if int(caller) >= len(nodes) || int(bottleneck) >= len(nodes) || int(victim) >= len(nodes) {
		return false
	}
	v := &nodes[victim]
	if !v.live || !nodes[caller].live || !nodes[bottleneck].live {
		return false
	}
	// Strict budgets never expose reclaimable pages to other budgets.
	if v.limit <= v.reserved || v.own == 0 {
		return false
	}
	caller_top, caller_depth, caller_ok := top_container_of(nodes, root_index, caller)
	victim_top, victim_depth, victim_ok := top_container_of(nodes, root_index, victim)
	if !caller_ok || !victim_ok {
		return false
	}
	if caller_depth >= 2 {
		if victim_depth < 2 || victim_top != caller_top {
			return false
		}
	} else {
		if victim != caller && victim_depth < 2 {
			return false
		}
	}
	if victim == bottleneck {
		return true
	}
	at := victim
	for steps := 0; at != 0 && steps < len(nodes); steps += 1 {
		if at == bottleneck {
			return true
		}
		n := &nodes[at]
		if !n.live {
			return false
		}
		// Returning a page from `victim` reduces `at`'s charge only when `at`
		// is currently above its own reservation floor.
		if n.own + n.child_charge <= n.reserved {
			return false
		}
		at = n.parent
	}
	return false
}

// check_spend validates spending `count` pages on `index` at timestamp `now_ms`.
// Does not mutate own/sub_used/charge/peak_used; latches the per-budget refusal
// cooldown and increments elastic_refusals only on shared-pool exhaustion or an
// active cooldown refusal.
check_spend :: proc "contextless" (nodes: []Node, index: u32, count: u64, now_ms: u64, cooldown_ms: u64) -> Spend_Outcome {
	if index == 0 || int(index) >= len(nodes) || !nodes[index].live {
		return .Not_Live
	}
	if count == 0 {
		return .Ok
	}
	b := &nodes[index]
	if count > available_own(b) {
		return .Own_Limit
	}
	new_demand := b.own + b.child_charge + count
	new_charge := max(b.reserved, new_demand)
	delta := new_charge - b.charge
	if delta == 0 {
		return .Ok
	}
	// Elastic spend crossing above reserved: honor active refusal cooldown first.
	if cooldown_ms > 0 && now_ms < b.elastic_cooldown_until_ms {
		b.elastic_refusals += 1
		return .Cooldown
	}
	// Verify every ancestor up to root can absorb the propagated charge delta.
	at := b.parent
	for steps := 0; at != 0 && steps < len(nodes); steps += 1 {
		if int(at) >= len(nodes) || !nodes[at].live {
			return .Not_Live
		}
		a := &nodes[at]
		if delta > available_own(a) {
			if cooldown_ms > 0 {
				b.elastic_cooldown_until_ms = saturating_add(now_ms, cooldown_ms)
			}
			b.elastic_refusals += 1
			return .Shared_Pool
		}
		a_new_demand := a.own + a.child_charge + delta
		a_new_charge := max(a.reserved, a_new_demand)
		delta = a_new_charge - a.charge
		if delta == 0 {
			break
		}
		at = a.parent
	}
	return .Ok
}

// commit_spend applies a spend of `count` pages on `index` after check_spend
// returned .Ok under the same lock.
commit_spend :: proc "contextless" (nodes: []Node, index: u32, count: u64) {
	if count == 0 || index == 0 || int(index) >= len(nodes) || !nodes[index].live {
		return
	}
	b := &nodes[index]
	b.own += count
	b.sub_used += count
	old_charge := b.charge
	demand := b.own + b.child_charge
	b.charge = max(b.reserved, demand)
	if demand > b.peak_used {
		b.peak_used = demand
	}
	delta := b.charge - old_charge
	at := b.parent
	for steps := 0; at != 0 && steps < len(nodes); steps += 1 {
		a := &nodes[at]
		a.child_sub_used += count
		a.sub_used += count
		if delta > 0 {
			a.child_charge += delta
			a_old := a.charge
			a_demand := a.own + a.child_charge
			a.charge = max(a.reserved, a_demand)
			if a_demand > a.peak_used {
				a.peak_used = a_demand
			}
			delta = a.charge - a_old
		}
		at = a.parent
	}
}

// spend checks and commits spending `count` pages on `index`.
spend :: proc "contextless" (nodes: []Node, index: u32, count: u64, now_ms: u64, cooldown_ms: u64) -> Spend_Outcome {
	outcome := check_spend(nodes, index, count, now_ms, cooldown_ms)
	if outcome == .Ok {
		commit_spend(nodes, index, count)
	}
	return outcome
}

// give_back returns `count` directly owned pages from `index` and immediately
// lowers sub_used and charge up the ancestor chain.
give_back :: proc "contextless" (nodes: []Node, index: u32, count: u64) {
	if count == 0 || index == 0 || int(index) >= len(nodes) || !nodes[index].live {
		return
	}
	b := &nodes[index]
	actual := min(count, b.own)
	if actual == 0 {
		return
	}
	b.own -= actual
	b.sub_used -= actual
	if b.own_reclaimable > b.own {
		trim := b.own_reclaimable - b.own
		b.own_reclaimable -= trim
		b.sub_reclaimable -= trim
		at_r := b.parent
		for steps := 0; at_r != 0 && steps < len(nodes); steps += 1 {
			a := &nodes[at_r]
			a.child_reclaimable -= min(a.child_reclaimable, trim)
			a.sub_reclaimable -= min(a.sub_reclaimable, trim)
			at_r = a.parent
		}
	}
	old_charge := b.charge
	b.charge = max(b.reserved, b.own + b.child_charge)
	drop := old_charge - b.charge
	at := b.parent
	for steps := 0; at != 0 && steps < len(nodes); steps += 1 {
		a := &nodes[at]
		a.child_sub_used -= actual
		a.sub_used -= actual
		if drop > 0 {
			a.child_charge -= drop
			a_old := a.charge
			a.charge = max(a.reserved, a.own + a.child_charge)
			drop = a_old - a.charge
		}
		at = a.parent
	}
}

// add_reclaimable marks `count` directly owned pages of `index` as reclaimable
// and propagates the count up the ancestor chain.
add_reclaimable :: proc "contextless" (nodes: []Node, index: u32, count: u64) {
	if count == 0 || index == 0 || int(index) >= len(nodes) || !nodes[index].live {
		return
	}
	b := &nodes[index]
	room := b.own - min(b.own, b.own_reclaimable)
	actual := min(count, room)
	if actual == 0 {
		return
	}
	b.own_reclaimable += actual
	b.sub_reclaimable += actual
	at := b.parent
	for steps := 0; at != 0 && steps < len(nodes); steps += 1 {
		a := &nodes[at]
		a.child_reclaimable += actual
		a.sub_reclaimable += actual
		at = a.parent
	}
}

// sub_reclaimable removes `count` directly owned reclaimable pages from `index`
// and propagates the decrease up the ancestor chain.
sub_reclaimable :: proc "contextless" (nodes: []Node, index: u32, count: u64) {
	if count == 0 || index == 0 || int(index) >= len(nodes) || !nodes[index].live {
		return
	}
	b := &nodes[index]
	actual := min(count, b.own_reclaimable)
	if actual == 0 {
		return
	}
	b.own_reclaimable -= actual
	b.sub_reclaimable -= actual
	at := b.parent
	for steps := 0; at != 0 && steps < len(nodes); steps += 1 {
		a := &nodes[at]
		a.child_reclaimable -= min(a.child_reclaimable, actual)
		a.sub_reclaimable -= min(a.sub_reclaimable, actual)
		at = a.parent
	}
}

// non_reclaimable returns the non-reclaimable pages currently committed in
// `node`'s subtree (sub_used - sub_reclaimable).
non_reclaimable :: proc "contextless" (node: ^Node) -> u64 {
	if node == nil || !node.live {
		return 0
	}
	return node.sub_used - min(node.sub_used, node.sub_reclaimable)
}

// check_create_child validates creating a child of `parent_index` with bounds
// (reserved, limit_arg). limit_arg == 0 defaults to reserved; 0 < limit_arg < reserved
// returns .Invalid_Bounds; effective limit > parent.limit returns .Parent_Limit.
check_create_child :: proc "contextless" (nodes: []Node, parent_index: u32, reserved: u64, limit_arg: u64, now_ms: u64, cooldown_ms: u64) -> Spend_Outcome {
	if parent_index == 0 || int(parent_index) >= len(nodes) || !nodes[parent_index].live {
		return .Not_Live
	}
	effective_limit := limit_arg == 0 ? reserved : limit_arg
	if effective_limit < reserved {
		return .Invalid_Bounds
	}
	p := &nodes[parent_index]
	if effective_limit > p.limit {
		return .Parent_Limit
	}
	if reserved == 0 {
		return .Ok
	}
	return check_spend(nodes, parent_index, reserved, now_ms, cooldown_ms)
}

// commit_create_child installs `child_index` under `parent_index` and propagates
// its reservation charge up the ancestor chain after check_create_child returned .Ok.
commit_create_child :: proc "contextless" (nodes: []Node, parent_index: u32, child_index: u32, reserved: u64, limit_arg: u64) {
	if child_index == 0 || int(child_index) >= len(nodes) || parent_index == 0 || int(parent_index) >= len(nodes) {
		return
	}
	effective_limit := limit_arg == 0 ? reserved : limit_arg
	nodes[child_index] = {
		live     = true,
		parent   = parent_index,
		reserved = reserved,
		limit    = effective_limit,
		charge   = reserved,
	}
	if reserved == 0 {
		return
	}
	delta := reserved
	at := parent_index
	for steps := 0; at != 0 && delta > 0 && steps < len(nodes); steps += 1 {
		a := &nodes[at]
		a.child_charge += delta
		a_old := a.charge
		a_demand := a.own + a.child_charge
		a.charge = max(a.reserved, a_demand)
		if a_demand > a.peak_used {
			a.peak_used = a_demand
		}
		delta = a.charge - a_old
		at = a.parent
	}
}

// create_child checks and commits creating a child budget at `child_index`.
create_child :: proc "contextless" (nodes: []Node, parent_index: u32, child_index: u32, reserved: u64, limit_arg: u64, now_ms: u64, cooldown_ms: u64) -> Spend_Outcome {
	if child_index == 0 || int(child_index) >= len(nodes) || nodes[child_index].live || child_index == parent_index {
		return .Not_Live
	}
	outcome := check_create_child(nodes, parent_index, reserved, limit_arg, now_ms, cooldown_ms)
	if outcome == .Ok {
		commit_create_child(nodes, parent_index, child_index, reserved, limit_arg)
	}
	return outcome
}

// release_child closes `index`, reparents its live objects (own) and live
// direct children to its parent, and recomputes charge up the ancestor chain.
// Because child.own + child.child_charge <= child.charge, releasing a child
// never increases any ancestor's charge and never fails.
release_child :: proc "contextless" (nodes: []Node, index: u32) {
	if index == 0 || int(index) >= len(nodes) || !nodes[index].live {
		return
	}
	c := nodes[index]
	nodes[index] = {}
	for &other in nodes[1:] {
		if other.live && other.parent == index {
			other.parent = c.parent
		}
	}
	if c.parent == 0 || int(c.parent) >= len(nodes) || !nodes[c.parent].live {
		return
	}
	p := &nodes[c.parent]
	p.own += c.own
	p.child_sub_used -= c.own
	p.own_reclaimable += c.own_reclaimable
	p.child_reclaimable -= min(p.child_reclaimable, c.own_reclaimable)
	p.child_charge = p.child_charge - c.charge + c.child_charge
	p_old := p.charge
	p.charge = max(p.reserved, p.own + p.child_charge)
	drop := p_old - p.charge
	at := p.parent
	for steps := 0; at != 0 && drop > 0 && steps < len(nodes); steps += 1 {
		a := &nodes[at]
		a.child_charge -= drop
		a_old := a.charge
		a.charge = max(a.reserved, a.own + a.child_charge)
		drop = a_old - a.charge
		at = a.parent
	}
}

// update_bounds changes (reserved, limit) of a live non-root budget atomically.
// `new_limit_arg == 0` defaults to `new_reserved`. Refuses root budgets or
// `new_limit < new_reserved` (.Invalid_Bounds), `new_limit` below live demand
// or below any live direct child's limit (.Below_Demand), `new_limit > parent.limit`
// (.Parent_Limit), or a charge increase that ancestors cannot absorb.
update_bounds :: proc "contextless" (nodes: []Node, index: u32, new_reserved: u64, new_limit_arg: u64, now_ms: u64, cooldown_ms: u64) -> Spend_Outcome {
	if index == 0 || int(index) >= len(nodes) || !nodes[index].live {
		return .Not_Live
	}
	b := &nodes[index]
	if b.parent == 0 || int(b.parent) >= len(nodes) || !nodes[b.parent].live {
		return .Invalid_Bounds
	}
	new_limit := new_limit_arg == 0 ? new_reserved : new_limit_arg
	if new_limit < new_reserved {
		return .Invalid_Bounds
	}
	demand := b.own + b.child_charge
	if new_limit < demand {
		return .Below_Demand
	}
	for &child in nodes[1:] {
		if child.live && child.parent == index && new_limit < child.limit {
			return .Below_Demand
		}
	}
	p := &nodes[b.parent]
	if new_limit > p.limit {
		return .Parent_Limit
	}
	old_charge := b.charge
	new_charge := max(new_reserved, demand)
	if new_charge > old_charge {
		delta := new_charge - old_charge
		check := check_spend(nodes, b.parent, delta, now_ms, cooldown_ms)
		if check != .Ok {
			return check
		}
		b.reserved = new_reserved
		b.limit = new_limit
		b.charge = new_charge
		at := b.parent
		for steps := 0; at != 0 && delta > 0 && steps < len(nodes); steps += 1 {
			a := &nodes[at]
			a.child_charge += delta
			a_old := a.charge
			a_demand := a.own + a.child_charge
			a.charge = max(a.reserved, a_demand)
			if a_demand > a.peak_used {
				a.peak_used = a_demand
			}
			delta = a.charge - a_old
			at = a.parent
		}
		return .Ok
	}
	b.reserved = new_reserved
	b.limit = new_limit
	b.charge = new_charge
	if new_charge < old_charge {
		drop := old_charge - new_charge
		at := b.parent
		for steps := 0; at != 0 && drop > 0 && steps < len(nodes); steps += 1 {
			a := &nodes[at]
			a.child_charge -= drop
			a_old := a.charge
			a.charge = max(a.reserved, a.own + a.child_charge)
			drop = a_old - a.charge
			at = a.parent
		}
	}
	return .Ok
}

// check_invariants verifies every hierarchical bound, sum, and parent-chain
// invariant across all nodes. Intended for host tests and kernel frames_check.
check_invariants :: proc "contextless" (nodes: []Node, root_index: u32, total_pages: u64) -> bool {
	if len(nodes) == 0 || nodes[0].live {
		return false
	}
	if root_index == 0 || int(root_index) >= len(nodes) {
		return false
	}
	root := &nodes[root_index]
	if !root.live || root.parent != 0 || root.reserved != 0 || root.limit != total_pages {
		return false
	}
	for i := 1; i < len(nodes); i += 1 {
		n := &nodes[i]
		if !n.live {
			continue
		}
		if n.reserved > n.limit {
			return false
		}
		if u32(i) != root_index {
			if n.parent == 0 || int(n.parent) >= len(nodes) || !nodes[n.parent].live {
				return false
			}
			if n.limit > nodes[n.parent].limit {
				return false
			}
			// Verify acyclic path to root_index.
			at := n.parent
			reached := false
			for steps := 0; steps < len(nodes); steps += 1 {
				if at == root_index {
					reached = true
					break
				}
				if at == 0 || int(at) >= len(nodes) || !nodes[at].live {
					return false
				}
				at = nodes[at].parent
			}
			if !reached {
				return false
			}
		}
		sum_sub: u64
		sum_rec: u64
		sum_charge: u64
		for j := 1; j < len(nodes); j += 1 {
			if nodes[j].live && nodes[j].parent == u32(i) {
				sum_sub += nodes[j].sub_used
				sum_rec += nodes[j].sub_reclaimable
				sum_charge += nodes[j].charge
			}
		}
		if sum_sub != n.child_sub_used || sum_rec != n.child_reclaimable || sum_charge != n.child_charge {
			return false
		}
		if n.sub_used != n.own + n.child_sub_used || n.sub_reclaimable != n.own_reclaimable + n.child_reclaimable {
			return false
		}
		if n.own_reclaimable > n.own || n.sub_reclaimable > n.sub_used {
			return false
		}
		demand := n.own + n.child_charge
		if n.charge != max(n.reserved, demand) {
			return false
		}
		if n.charge > n.limit || n.sub_used > n.charge {
			return false
		}
		if demand > n.peak_used || n.peak_used > total_pages {
			return false
		}
	}
	return true
}
