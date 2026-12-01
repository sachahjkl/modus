package machine

import "core:os"
import "core:path/filepath"
import "core:testing"
import "modus:contract/format_header"
import "modus:contract/store"

@(private = "file")
header_bytes :: proc(magic: string, version: u32) -> [format_header.HEADER_SIZE]u8 {
	bytes: [format_header.HEADER_SIZE]u8
	copy(bytes[:8], magic)
	bytes[8], bytes[9], bytes[10], bytes[11] = u8(version), u8(version >> 8), u8(version >> 16), u8(version >> 24)
	return bytes
}

// Empty, short, blank, unknown bytes and the old marks of the format are
// kept; a root of this version on either block is kept; the magic of the
// root with another version on block 0, block 1 or both is replaced.
@(test)
root_blocks_other_format_version_detection_edges :: proc(t: ^testing.T) {
	this_version := format_header.identity(.Store_Root).version
	magic := format_header.identity(.Store_Root).magic
	current := header_bytes(magic, this_version)
	zero: [format_header.HEADER_SIZE]u8
	short := current
	random := header_bytes("NOTSTORE", this_version)
	before_header := header_bytes("STORAGE7", 0)
	testing.expect(t, !root_blocks_have_other_format_version(nil, nil))
	testing.expect(t, !root_blocks_have_other_format_version(short[:format_header.HEADER_SIZE - 1], nil))
	testing.expect(t, !root_blocks_have_other_format_version(zero[:], zero[:]))
	testing.expect(t, !root_blocks_have_other_format_version(random[:], random[:]))
	testing.expect(t, !root_blocks_have_other_format_version(before_header[:], zero[:]))
	testing.expect(t, !root_blocks_have_other_format_version(current[:], zero[:]))
	testing.expect(t, !root_blocks_have_other_format_version(zero[:], current[:]))
	for version in ([]u32{0, this_version - 1, this_version + 1, max(u32)}) {
		other := header_bytes(magic, version)
		testing.expect(t, !root_blocks_have_other_format_version(current[:], other[:]))
		testing.expect(t, !root_blocks_have_other_format_version(other[:], current[:]))
		testing.expectf(t, root_blocks_have_other_format_version(other[:], zero[:]), "version %d on block 0 is kept", version)
		testing.expectf(t, root_blocks_have_other_format_version(zero[:], other[:]), "version %d on block 1 is kept", version)
		testing.expect(t, root_blocks_have_other_format_version(other[:], nil))
	}
}

@(test)
run_data_disk_prepare_resets_only_disks_of_another_format_version :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", "modus-data-disk-test-*", context.allocator)
	testing.expect(t, err == nil)
	if err != nil {
		return
	}
	defer os.remove_all(dir)
	defer delete(dir)

	disk_size :: 4 * store.BLOCK_SIZE

	// Absent file is created zeroed.
	absent_path, _ := filepath.join({dir, "absent.img"}, context.temp_allocator)
	testing.expect(t, run_data_disk_prepare(absent_path, disk_size))
	absent_bytes, read_err := os.read_entire_file(absent_path, context.temp_allocator)
	testing.expect(t, read_err == nil && len(absent_bytes) == disk_size)
	for b in absent_bytes {
		testing.expect_value(t, b, u8(0))
	}

	// A disk of this version is preserved untouched.
	current_path, _ := filepath.join({dir, "current.img"}, context.temp_allocator)
	current_buf := make([]u8, disk_size, context.temp_allocator)
	format_header.header_write(current_buf, .Store_Root)
	current_buf[2 * store.BLOCK_SIZE] = 0x5A
	testing.expect(t, os.write_entire_file(current_path, current_buf) == nil)
	testing.expect(t, run_data_disk_prepare(current_path, disk_size))
	after_current, err2 := os.read_entire_file(current_path, context.temp_allocator)
	testing.expect(t, err2 == nil && len(after_current) == disk_size)
	testing.expect_value(t, after_current[2 * store.BLOCK_SIZE], u8(0x5A))

	// Unrecognized non-storage disk is preserved untouched.
	unknown_path, _ := filepath.join({dir, "unknown.img"}, context.temp_allocator)
	unknown_buf := make([]u8, disk_size, context.temp_allocator)
	copy(unknown_buf[:8], "NOTSTORE")
	testing.expect(t, os.write_entire_file(unknown_path, unknown_buf) == nil)
	testing.expect(t, run_data_disk_prepare(unknown_path, disk_size))
	after_unknown, err3 := os.read_entire_file(unknown_path, context.temp_allocator)
	testing.expect(t, err3 == nil && string(after_unknown[:8]) == "NOTSTORE")

	// A disk of the version before (on block 1 only) is replaced with a fresh zeroed disk.
	older_path, _ := filepath.join({dir, "older.img"}, context.temp_allocator)
	older_buf := make([]u8, disk_size, context.temp_allocator)
	older_header := header_bytes(format_header.identity(.Store_Root).magic, format_header.identity(.Store_Root).version - 1)
	copy(older_buf[store.BLOCK_SIZE:], older_header[:])
	older_buf[2 * store.BLOCK_SIZE] = 0xA5
	testing.expect(t, os.write_entire_file(older_path, older_buf) == nil)
	testing.expect(t, run_data_disk_prepare(older_path, disk_size))
	after_older, err4 := os.read_entire_file(older_path, context.temp_allocator)
	testing.expect(t, err4 == nil && len(after_older) == disk_size)
	for b in after_older {
		testing.expect_value(t, b, u8(0))
	}
}
