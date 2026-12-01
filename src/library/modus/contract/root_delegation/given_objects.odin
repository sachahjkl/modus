// The objects that a starter of the root service gives a process at its
// start and that the process can map before its first state of work,
// past what its module file counts (src/md/features/module_budget_request.md,
// "The floor of a start"). The process pays the page tables of each
// mapping from its budget, so the floor of its start holds them. The
// module file cannot count them: the boot image holds the file, so the
// size of the image is a fact of the image that runs, and it differs
// between builds. The root service and the tool read this one table and
// this one price.
package root_delegation

import op "modus:contract/operation"
import "modus:contract/powerbox"
import "modus:contract/ring"
import ws "modus:contract/wiring_service"

// The most regions that one row of SYSTEM_PART_GIVEN_OBJECTS gives:
// computed from the table, where the powerbox gets two.
GIVEN_REGIONS_MOST :: 2

// The objects of one start: the boot image, the rings of the smallest
// capacity (ring.CAPACITY), and the pages of each region. A region of 0
// pages is no region.
Given_Objects :: struct {
	image:        bool,
	rings:        u64,
	region_pages: [GIVEN_REGIONS_MOST]u64,
}

// The objects that the starter of one part of the system gives it, by the
// name of its row of the start grant sets. The row of a part of the system
// holds the grant System_Part alone, so its handles are not in its grants:
// they are here.
System_Part_Given :: struct {
	name:  string,
	given: Given_Objects,
}

// The parts of the system whose starter gives them the boot image, with
// the rings and the regions of the same start. Another start gets the
// image when its grants hold Image (given_objects_of).
@(rodata)
SYSTEM_PART_GIVEN_OBJECTS := [?]System_Part_Given {
	// The core ring, the stops ring and the transfer region
	// (wiring_service_start of the root service).
	{name = "wiring", given = {image = true, rings = 2, region_pages = {ws.SERVICE_REGION_PAGES, 0}}},
	// The ring and the transfer region (principals_service_start).
	{name = "principals", given = {image = true, rings = 1, region_pages = {PRINCIPALS_REGION_PAGES, 0}}},
	// The ring and the transfer region (disk_processes_service_start).
	{name = "disk_processes", given = {image = true, rings = 1, region_pages = {DISK_PROCESSES_REGION_PAGES, 0}}},
	// The service ring, the picker ring, the service region and the picker
	// region (powerbox_start_grants).
	{name = "powerbox", given = {image = true, rings = 2, region_pages = {powerbox.SERVICE_REGION_PAGES, powerbox.PICKER_REGION_PAGES}}},
}

// given_objects_of gives the objects of the start of the row row_name of
// the start grant sets: its line of SYSTEM_PART_GIVEN_OBJECTS, or with
// none, the image when the row holds the grant Image.
given_objects_of :: proc "contextless" (row_name: string, image_grant: bool) -> Given_Objects {
	for &item in SYSTEM_PART_GIVEN_OBJECTS {
		if item.name == row_name {
			return item.given
		}
	}
	return {image = image_grant}
}

// given_table_pages gives the page tables that a process pays to map the
// objects of its start, each at the most that its mapping costs
// (op.mapping_table_pages_most): two mappings that share a table cost
// less, never more. image_pages are the pages of the boot image that
// runs. ok is false when the sum passes the end of 64 bits.
given_table_pages :: proc "contextless" (given: Given_Objects, image_pages: u64) -> (pages: u64, ok: bool) {
	add :: proc "contextless" (sum: ^u64, value: u64) -> bool {
		if value > max(u64) - sum^ {
			return false
		}
		sum^ += value
		return true
	}
	if given.image {
		add(&pages, op.mapping_table_pages_most(image_pages)) or_return
	}
	ring_tables := op.mapping_table_pages_most(ring.pages(ring.CAPACITY))
	if given.rings > max(u64) / ring_tables {
		return 0, false
	}
	add(&pages, given.rings * ring_tables) or_return
	for region in given.region_pages {
		add(&pages, op.mapping_table_pages_most(region)) or_return
	}
	return pages, true
}
