// Pure O(1) intrusive doubly-linked FIFO/LRU queue for regions holding
// reclaimable pages (src/md/features/module_budget_request.md).
//
// Slot 0 is reserved as the sentinel/null index. This package holds no global
// state and imports nothing, so every operation runs in host tests and in the
// freestanding x86-64 and wasm64p32 kernels.
package reclaim_queue

// Intrusive link entry for one region index.
Link :: struct {
	prev:   u32,
	next:   u32,
	queued: bool,
}

// Queue head, tail, and live element count. Head is oldest (LRU/FIFO victim);
// tail is newest (MRU).
Queue :: struct {
	head:  u32,
	tail:  u32,
	count: u32,
}

// remove unlinks `index` from `q` if present. Idempotent and O(1).
remove :: proc "contextless" (q: ^Queue, links: []Link, index: u32) {
	if q == nil || index == 0 || int(index) >= len(links) {
		return
	}
	link := &links[index]
	if !link.queued {
		return
	}
	if link.prev != 0 {
		links[link.prev].next = link.next
	} else {
		q.head = link.next
	}
	if link.next != 0 {
		links[link.next].prev = link.prev
	} else {
		q.tail = link.prev
	}
	link^ = {}
	q.count -= 1
}

// push_tail inserts `index` at the tail (newest) of `q`, moving it to the tail
// if it is already queued.
push_tail :: proc "contextless" (q: ^Queue, links: []Link, index: u32) {
	if q == nil || index == 0 || int(index) >= len(links) {
		return
	}
	if links[index].queued {
		if q.tail == index {
			return
		}
		remove(q, links, index)
	}
	link := &links[index]
	link.prev = q.tail
	link.next = 0
	link.queued = true
	if q.tail != 0 {
		links[q.tail].next = index
	} else {
		q.head = index
	}
	q.tail = index
	q.count += 1
}

// next_of returns the next region index after `index` in FIFO order, or 0.
next_of :: proc "contextless" (links: []Link, index: u32) -> u32 {
	if index == 0 || int(index) >= len(links) || !links[index].queued {
		return 0
	}
	return links[index].next
}

// check_invariants verifies linkage, acyclicity, queued flags, and exact count.
check_invariants :: proc "contextless" (q: ^Queue, links: []Link) -> bool {
	if q == nil || len(links) == 0 {
		return false
	}
	if links[0].queued || links[0].prev != 0 || links[0].next != 0 {
		return false
	}
	if q.count == 0 {
		if q.head != 0 || q.tail != 0 {
			return false
		}
		for link in links {
			if link.queued || link.prev != 0 || link.next != 0 {
				return false
			}
		}
		return true
	}
	if q.head == 0 || q.tail == 0 || int(q.head) >= len(links) || int(q.tail) >= len(links) {
		return false
	}
	if links[q.head].prev != 0 || links[q.tail].next != 0 {
		return false
	}
	seen: u32
	prev: u32
	at := q.head
	for at != 0 {
		if int(at) >= len(links) || seen >= u32(len(links)) {
			return false
		}
		link := links[at]
		if !link.queued || link.prev != prev {
			return false
		}
		seen += 1
		prev = at
		at = link.next
	}
	if seen != q.count || prev != q.tail {
		return false
	}
	queued_total: u32
	for link in links {
		if link.queued {
			queued_total += 1
		} else if link.prev != 0 || link.next != 0 {
			return false
		}
	}
	return queued_total == q.count
}
