package line_editor

import "modus:contract/blake3"
import "modus:contract/byte_order"
import "modus:contract/format_header"
import "modus:contract/text_encoding"

// The line history as bytes, to keep it in a store across a stop of the
// process (docs/CONSOLE.md, section 6). The bytes come back from a disk:
// they are data that this run did not write, and the read checks each
// field before it uses it. A file that fails a check gives an empty
// history and the name of the check: the process says it once, and runs
// nothing of it.
//
// The form, numbers in little-endian order:
//   0   12 bytes  the row Line_History of format_header: "MODLNHIS" and the version
//   12  u32       the count of lines
//   16  u32       the count of bytes of the lines
//   16  the lines, the oldest first: for each one a u16 with its length
//       (1 to LINE_CAPACITY), then its bytes, valid UTF-8
//       (text_encoding.text_valid). A file of lines of ASCII is a file of
//       this form.
//   the end: the BLAKE3 hash of each byte before it (32 bytes)

// The file starts with the row Line_History of format_header. A file of
// another version is refused.
HISTORY_FILE_HEADER_SIZE :: format_header.HEADER_SIZE + 8 // The bytes before the lines: the format header, the count of lines and their bytes.
HISTORY_FILE_HASH_SIZE :: blake3.HASH_SIZE // The bytes of the hash at the end.
HISTORY_LINE_LENGTH_SIZE :: 2 // The bytes of the length of a line.
// Half the call region of the storage service: the file goes in one write
// and comes back in one read. The newest lines that fit in it are kept:
// about 1000 lines of 30 bytes, or 7 lines of LINE_CAPACITY bytes.
HISTORY_FILE_SIZE_LIMIT :: 32 * 1024

// Why a history file is refused. The process then starts with an empty
// history, and says so.
History_File_Problem :: enum u8 {
	None           = 0, // The file is valid.
	Too_Short      = 1, // Fewer bytes than a header and a hash.
	Wrong_Magic    = 2, // It does not start with the magic of the row Line_History.
	Wrong_Version  = 3, // Another version.
	Wrong_Hash     = 4, // A byte changed after the write.
	Too_Many_Lines = 5, // More lines than the history holds.
	Wrong_Size     = 6, // The count of bytes of the lines is not the bytes between the header and the hash.
	Wrong_Line     = 7, // A line of 0 bytes, longer than a line, or past the end of the lines.
	Not_Text       = 8, // A line that is not valid UTF-8, or that holds a control character.
	Wrong_Count    = 9, // The lines end before or after the count of lines.
}

// The words of each problem, for the line that the process writes.
@(rodata)
history_file_problem_texts := [History_File_Problem]string {
	.None           = "no problem",
	.Too_Short      = "it has fewer bytes than a header and a hash",
	.Wrong_Magic    = "it does not start with the magic of a history file",
	.Wrong_Version  = "its version is not the version of this system",
	.Wrong_Hash     = "its hash is wrong",
	.Too_Many_Lines = "it has more lines than the history holds",
	.Wrong_Size     = "its count of bytes is wrong",
	.Wrong_Line     = "a line has a wrong length",
	.Not_Text       = "a line is not a text of UTF-8",
	.Wrong_Count    = "its count of lines is wrong",
}

// history_file_write writes the history in buffer, in the form above: the
// newest lines that fit, and the oldest of them first. bytes is the part
// of buffer that holds the file, or nil when buffer cannot hold a header
// and a hash.
history_file_write :: proc "contextless" (history: ^History, buffer: []u8) -> (bytes: []u8) {
	if len(buffer) < HISTORY_FILE_HEADER_SIZE + HISTORY_FILE_HASH_SIZE {
		return nil
	}
	room := len(buffer) - HISTORY_FILE_HEADER_SIZE - HISTORY_FILE_HASH_SIZE
	// The newest lines first, while they fit.
	line_count, line_bytes := 0, 0
	for {
		text, ok := history_line(history, line_count)
		if !ok || line_bytes + HISTORY_LINE_LENGTH_SIZE + len(text) > room {
			break
		}
		line_bytes += HISTORY_LINE_LENGTH_SIZE + len(text)
		line_count += 1
	}
	format_header.header_write(buffer, .Line_History)
	byte_order.write_u32_little_endian(buffer[12:16], 0, u32(line_count))
	byte_order.write_u32_little_endian(buffer[16:20], 0, u32(line_bytes))
	place := HISTORY_FILE_HEADER_SIZE
	for age := line_count - 1; age >= 0; age -= 1 {
		text, _ := history_line(history, age)
		byte_order.write_u16_little_endian(buffer[place:place + HISTORY_LINE_LENGTH_SIZE], 0, u16(len(text)))
		copy(buffer[place + HISTORY_LINE_LENGTH_SIZE:], text)
		place += HISTORY_LINE_LENGTH_SIZE + len(text)
	}
	hash := blake3.hash(buffer[:place])
	copy(buffer[place:], hash[:])
	return buffer[:place + HISTORY_FILE_HASH_SIZE]
}

// history_file_read makes the history from the bytes of a file. The
// history is emptied first; with a problem, it stays empty.
history_file_read :: proc "contextless" (bytes: []u8, history: ^History) -> (problem: History_File_Problem) {
	history^ = {}
	if len(bytes) < HISTORY_FILE_HEADER_SIZE + HISTORY_FILE_HASH_SIZE {
		return .Too_Short
	}
	switch format_header.header_read(bytes, .Line_History).refusal {
	case .Accepted:
	case .Truncated, .Other_Magic:
		return .Wrong_Magic
	case .Other_Version:
		return .Wrong_Version
	}
	end := len(bytes) - HISTORY_FILE_HASH_SIZE
	hash := blake3.hash(bytes[:end])
	if string(hash[:]) != string(bytes[end:]) {
		return .Wrong_Hash
	}
	line_count := u64(byte_order.read_u32_little_endian(bytes[12:16], 0))
	if line_count > HISTORY_LINE_CAPACITY {
		return .Too_Many_Lines
	}
	if u64(byte_order.read_u32_little_endian(bytes[16:20], 0)) != u64(end - HISTORY_FILE_HEADER_SIZE) {
		return .Wrong_Size
	}
	// Each line is checked before any line goes into the history.
	place := HISTORY_FILE_HEADER_SIZE
	for _ in 0 ..< line_count {
		if place >= end {
			return .Wrong_Count
		}
		if end - place < HISTORY_LINE_LENGTH_SIZE {
			return .Wrong_Line
		}
		length := int(byte_order.read_u16_little_endian(bytes[place:place + HISTORY_LINE_LENGTH_SIZE], 0))
		if length == 0 || length > LINE_CAPACITY || length > end - place - HISTORY_LINE_LENGTH_SIZE {
			return .Wrong_Line
		}
		if !text_encoding.text_valid(bytes[place + HISTORY_LINE_LENGTH_SIZE:][:length]) {
			return .Not_Text
		}
		place += HISTORY_LINE_LENGTH_SIZE + length
	}
	if place != end {
		return .Wrong_Count
	}
	place = HISTORY_FILE_HEADER_SIZE
	for _ in 0 ..< line_count {
		length := int(byte_order.read_u16_little_endian(bytes[place:place + HISTORY_LINE_LENGTH_SIZE], 0))
		history_add(history, string(bytes[place + HISTORY_LINE_LENGTH_SIZE:][:length]))
		place += HISTORY_LINE_LENGTH_SIZE + length
	}
	return .None
}
