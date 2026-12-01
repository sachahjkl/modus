#+build !freestanding
#+build !modus
package root_delegation

import "core:testing"
import op "modus:contract/operation"
import "modus:contract/powerbox"
import "modus:contract/ring"
import ws "modus:contract/wiring_service"

// The image part alone: the edges of one table of the lowest level (512
// pages), and the image of the fast build of 17 090 pages. A range of two
// pages or more can cross a table at each of the three levels, so it
// costs two tables at each.
@(test)
test_given_table_pages_image_edges :: proc(t: ^testing.T) {
	cases := [?][2]u64{{0, 0}, {1, 3}, {2, 6}, {512, 6}, {513, 6}, {514, 7}, {17_090, 39}}
	for item in cases {
		pages, ok := given_table_pages({image = true}, item[0])
		testing.expect(t, ok)
		testing.expectf(t, pages == item[1], "an image of %d pages: %d tables, expected %d", item[0], pages, item[1])
	}
	// The pages of an image that the start does not get cost nothing.
	pages, ok := given_table_pages({}, 17_090)
	testing.expect(t, ok)
	testing.expect_value(t, pages, u64(0))
}

// The rings and the regions: each ring at the tables of the smallest
// ring, each region at its own, a region of 0 pages at none.
@(test)
test_given_table_pages_rings_and_regions :: proc(t: ^testing.T) {
	ring_tables := op.mapping_table_pages_most(ring.pages(ring.CAPACITY))
	testing.expect_value(t, ring_tables, u64(6))
	pages, ok := given_table_pages({rings = 1}, 0)
	testing.expect(t, ok)
	testing.expect_value(t, pages, ring_tables)
	pages, ok = given_table_pages({rings = 2, region_pages = {6, 0}}, 0)
	testing.expect(t, ok)
	testing.expect_value(t, pages, 2 * ring_tables + 6)
	// The wiring service on the image of 17 090 pages: 39 for the image,
	// 12 for its two rings, 6 for its region of 6 pages.
	pages, ok = given_table_pages(given_objects_of("wiring", false), 17_090)
	testing.expect(t, ok)
	testing.expect_value(t, pages, u64(39 + 12 + 6))
}

// The sums that pass 64 bits are refused, with no wrapped count.
@(test)
test_given_table_pages_refuses_overflow :: proc(t: ^testing.T) {
	_, ok := given_table_pages({rings = max(u64)}, 0)
	testing.expect(t, !ok)
	_, ok = given_table_pages({rings = max(u64) / 6}, 0)
	testing.expect(t, ok)
	_, ok = given_table_pages({rings = max(u64) / 6 + 1}, 0)
	testing.expect(t, !ok)
	_, ok = given_table_pages({image = true, rings = max(u64) / 6}, max(u64))
	testing.expect(t, !ok)
}

// The table gives each part of the system that gets the image its
// objects; another row gets the image by its grant Image alone.
@(test)
test_given_objects_of_rows :: proc(t: ^testing.T) {
	wiring := given_objects_of("wiring", false)
	testing.expect(t, wiring.image)
	testing.expect_value(t, wiring.rings, u64(2))
	testing.expect_value(t, wiring.region_pages[0], u64(ws.SERVICE_REGION_PAGES))
	box := given_objects_of("powerbox", false)
	testing.expect_value(t, box.region_pages, [GIVEN_REGIONS_MOST]u64{powerbox.SERVICE_REGION_PAGES, powerbox.PICKER_REGION_PAGES})
	testing.expect_value(t, given_objects_of("principals", false).region_pages[0], u64(PRINCIPALS_REGION_PAGES))
	testing.expect_value(t, given_objects_of("disk_processes", false).region_pages[0], u64(DISK_PROCESSES_REGION_PAGES))
	testing.expect_value(t, given_objects_of("console", true), Given_Objects{image = true})
	testing.expect_value(t, given_objects_of("clock", false), Given_Objects{})
	testing.expect_value(t, given_objects_of("", false), Given_Objects{})
	// Each row names a part of the system once.
	for item, index in SYSTEM_PART_GIVEN_OBJECTS {
		for other in SYSTEM_PART_GIVEN_OBJECTS[index + 1:] {
			testing.expect(t, item.name != other.name)
		}
	}
}
