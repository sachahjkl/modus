// The private store of the services of the declarations, and the records
// that they keep in it (src/md/features/declarations.md, "Storage").
//
// A service reaches its private store through Private_Store_Port: a read
// and a write of a whole object by its name, the ranges of an object larger
// than one call, a remove and a list. The service binds the port to its
// storage client; a host test binds it to Memory_Private_Store. Each write
// of a whole object, and each write of an object in ranges, is one commit
// of the storage service, so a record that a reader finds is whole or
// absent.
//
// The plans service keeps, for each principal:
//
// - one generation object for each applied plan, "plan_<principal>_<n>":
//   the applied plan record and the rows of its plan;
// - one current object, "plan_<principal>_current": the current and the
//   highest generation. Its write is the commit of an apply and of a
//   rollback: a stop before it leaves a generation object that no current
//   object names, which the next apply writes again.
//
// The recipes service keeps one realisation object for each recipe that it
// realised, "realisation_<recipe hash>": the realisation record, its origin
// and the count of the bytes of its output; and each content-addressed object
// under its exact 64 lowercase hexadecimal BLAKE3 hash at storage.ROOT. A build
// of the same recipe after a start takes them from the store and builds nothing.
//
// The lexicons service keeps one lexicon object for each lexicon of a
// principal, "lexicon_<principal>_<hash of the name>": the name, the
// evaluation of its lexicon.lex and the text of its pins.lex, in one write,
// so a pin and the lexicon that it belongs to never disagree.
package plans_recipes

import "base:intrinsics"
import "modus:contract/blake3"
import "modus:contract/byte_order"
import "modus:contract/format_header"
import "modus:contract/isolated"
import "modus:contract/object_cache"

// The outcome of one access of the private store.
Private_Store_Status :: enum u8 {
	Ok        = 0,
	Absent    = 1, // No object has this name.
	Too_Large = 2, // The object has more bytes than the place that the reader gave.
	Failed    = 3, // The storage service refused the access, or the port has no store.
}

// The port of a private store: a read and a write of a whole object of any
// size, the size of an object, a read from an offset, a remove, a listing
// and the counts of the blocks. A procedure that a port does not give
// fails: a service of the plans uses the size, the read and the write
// only. The port of a
// process passes an object larger than one call in ranges
// (storage_port/large_objects.odin), so a caller never cuts an object.
Private_Store_Port :: struct {
	user:        rawptr,
	read:        proc "contextless" (user: rawptr, name: string, into: []u8) -> (count: int, status: Private_Store_Status),
	write:       proc "contextless" (user: rawptr, name: string, data: []u8) -> Private_Store_Status,
	write_range: proc "contextless" (user: rawptr, name: string, offset: u64, data: []u8, total_size: u64, final: bool) -> Private_Store_Status,
	rename:      proc "contextless" (user: rawptr, from_name: string, to_name: string) -> Private_Store_Status,
	size:        proc "contextless" (user: rawptr, name: string) -> (bytes: u64, status: Private_Store_Status),
	read_range:  proc "contextless" (user: rawptr, name: string, offset: u64, into: []u8) -> (count: int, status: Private_Store_Status),
	remove:      proc "contextless" (user: rawptr, name: string) -> Private_Store_Status,
	list:        proc "contextless" (user: rawptr, after: string, rows: []Private_Store_Entry, names: []u8) -> (count: int, status: Private_Store_Status),
	usage:       proc "contextless" (user: rawptr) -> (blocks: i64, limit: i64, status: Private_Store_Status),
}

// One entry of a page of the listing of a private store: its name is
// names[name_offset:][:name_count]. generation is the commit of its last
// change, so a smaller generation is an older entry.
Private_Store_Entry :: struct {
	name_offset: int,
	name_count:  int,
	size:        i64,
	generation:  i64,
}

// private_store_size gives the bytes of the object name.
private_store_size :: proc "contextless" (port: ^Private_Store_Port, name: string) -> (bytes: u64, status: Private_Store_Status) {
	if port == nil || port.size == nil {
		return 0, .Failed
	}
	return port.size(port.user, name)
}

// private_store_read_range reads the bytes of the object name from offset
// into into, as far as they fit: an empty answer is the end of the object.
private_store_read_range :: proc "contextless" (port: ^Private_Store_Port, name: string, offset: u64, into: []u8) -> (bytes: []u8, status: Private_Store_Status) {
	if port == nil || port.read_range == nil {
		return nil, .Failed
	}
	count: int
	count, status = port.read_range(port.user, name, offset, into)
	if status != .Ok {
		return nil, status
	}
	if count < 0 || count > len(into) {
		return nil, .Failed
	}
	return into[:count], .Ok
}

// private_store_remove removes the object name and its versions, in one
// commit. Absent: no object has the name, which a caller that removes an
// object again takes as done.
private_store_remove :: proc "contextless" (port: ^Private_Store_Port, name: string) -> Private_Store_Status {
	if port == nil || port.remove == nil {
		return .Failed
	}
	return port.remove(port.user, name)
}

// private_store_rename atomically renames from_name to to_name at storage.ROOT.
// The destination must not already exist (callers remove any damaged target first).
private_store_rename :: proc "contextless" (port: ^Private_Store_Port, from_name: string, to_name: string) -> Private_Store_Status {
	if port == nil || port.rename == nil {
		return .Failed
	}
	return port.rename(port.user, from_name, to_name)
}

// private_store_list gives a page of the entries of the store after the
// name after ("" from the start). An empty page: no more entries. Each row
// is checked against names before it is given.
private_store_list :: proc "contextless" (port: ^Private_Store_Port, after: string, rows: []Private_Store_Entry, names: []u8) -> (page: []Private_Store_Entry, status: Private_Store_Status) {
	if port == nil || port.list == nil {
		return nil, .Failed
	}
	count: int
	count, status = port.list(port.user, after, rows, names)
	if status != .Ok {
		return nil, status
	}
	if count < 0 || count > len(rows) {
		return nil, .Failed
	}
	for row in rows[:count] {
		if row.name_offset < 0 || row.name_count <= 0 || row.name_offset > len(names) - row.name_count {
			return nil, .Failed
		}
	}
	return rows[:count], .Ok
}

// private_store_usage gives the blocks that the store holds and the most
// that it can hold.
private_store_usage :: proc "contextless" (port: ^Private_Store_Port) -> (blocks: i64, limit: i64, status: Private_Store_Status) {
	if port == nil || port.usage == nil {
		return 0, 0, .Failed
	}
	return port.usage(port.user)
}


// private_store_read reads the object name whole into into. A port with no
// procedure fails: a service with no store keeps nothing.
private_store_read :: proc "contextless" (port: ^Private_Store_Port, name: string, into: []u8) -> (bytes: []u8, status: Private_Store_Status) {
	if port == nil || port.read == nil {
		return nil, .Failed
	}
	count: int
	count, status = port.read(port.user, name, into)
	if status != .Ok {
		return nil, status
	}
	if count < 0 || count > len(into) {
		return nil, .Too_Large
	}
	return into[:count], .Ok
}

// private_store_write makes the object name the bytes of data, in one commit.
private_store_write :: proc "contextless" (port: ^Private_Store_Port, name: string, data: []u8) -> Private_Store_Status {
	if port == nil || port.write == nil {
		return .Failed
	}
	return port.write(port.user, name, data)
}

// private_store_write_range writes a frame of a streamed object at offset.
// When final is true, the object size is set to total_size and committed.
private_store_write_range :: proc "contextless" (
	port: ^Private_Store_Port,
	name: string,
	offset: u64,
	data: []u8,
	total_size: u64,
	final: bool,
) -> Private_Store_Status {
	if port == nil {
		return .Failed
	}
	if port.write_range != nil {
		return port.write_range(port.user, name, offset, data, total_size, final)
	}
	if offset == 0 && final && u64(len(data)) == total_size && port.write != nil {
		return port.write(port.user, name, data)
	}
	return .Failed
}

// The objects and the bytes of each object of a memory store: enough
// objects for a whole audit space of the collector in its slots, its index
// and its maps (a test reads its first record after thousands of others).
// A read of a range takes at most MEMORY_PRIVATE_STORE_RANGE_BYTES bytes,
// as the call region of a storage client bounds one call.
MEMORY_PRIVATE_STORE_OBJECTS :: 320
MEMORY_PRIVATE_STORE_OBJECT_BYTES :: 65536
MEMORY_PRIVATE_STORE_RANGE_BYTES :: 8192
MEMORY_PRIVATE_STORE_NAME_BYTES :: 64

// One object of a memory store. generation is the count of the writes of
// the store at its last write, so a smaller generation is an older object.
// An object past its own bytes lies in the large bytes of the store.
Memory_Private_Object :: struct {
	used:        bool,
	name:        [MEMORY_PRIVATE_STORE_NAME_BYTES]u8,
	name_length: int,
	length:      int,
	generation:  i64,
	bytes:       [MEMORY_PRIVATE_STORE_OBJECT_BYTES]u8,
	in_large:    bool, // The bytes of the object are in the large bytes of the store, from large_start.
	large_start: int,
}

// A private store in memory, for a host test: it has the semantics of the
// port, and it can refuse each write after a count, as a store that a stop
// ends between two commits.
Memory_Private_Store :: struct {
	objects:        [MEMORY_PRIVATE_STORE_OBJECTS]Memory_Private_Object,
	writes:         int, // Each write that succeeded.
	reads:          int,
	removes:        int,
	writes_allowed: int, // The writes that succeed before each fails; -1: no bound.
	range_short:    int, // A read_range gives at most this many bytes; 0: what it is asked.
	// Memory of the test for the objects past MEMORY_PRIVATE_STORE_OBJECT_BYTES:
	// each such write takes the next bytes. nil: such a write fails.
	large_bytes:    []u8,
	large_used:     int,
}

// memory_private_object_bytes gives the bytes of an object of a memory store.
memory_private_object_bytes :: proc "contextless" (store: ^Memory_Private_Store, object: ^Memory_Private_Object) -> []u8 {
	if object.in_large {
		return store.large_bytes[object.large_start:][:object.length]
	}
	return object.bytes[:object.length]
}

// memory_private_store_port gives the port of a memory store, with no bound
// of the writes. It gives no counts of blocks: a rule that needs them does
// not run on it.
memory_private_store_port :: proc "contextless" (store: ^Memory_Private_Store) -> Private_Store_Port {
	store.writes_allowed = -1
	return {
		user = store,
		read = memory_private_store_read,
		write = memory_private_store_write,
		write_range = memory_private_store_write_range,
		rename = memory_private_store_rename,
		size = memory_private_store_size,
		read_range = memory_private_store_read_range,
		remove = memory_private_store_remove,
		list = memory_private_store_list,
	}
}

// memory_private_store_find gives the object name of a memory store, or nil.
memory_private_store_find :: proc "contextless" (store: ^Memory_Private_Store, name: string) -> ^Memory_Private_Object {
	for &object in store.objects {
		if object.used && string(object.name[:object.name_length]) == name {
			return &object
		}
	}
	return nil
}

@(private = "file")
memory_private_store_read :: proc "contextless" (user: rawptr, name: string, into: []u8) -> (count: int, status: Private_Store_Status) {
	store := (^Memory_Private_Store)(user)
	store.reads += 1
	object := memory_private_store_find(store, name)
	if object == nil {
		return 0, .Absent
	}
	if object.length > len(into) {
		return 0, .Too_Large
	}
	copy(into, memory_private_object_bytes(store, object))
	return object.length, .Ok
}

@(private = "file")
memory_private_store_write :: proc "contextless" (user: rawptr, name: string, data: []u8) -> Private_Store_Status {
	store := (^Memory_Private_Store)(user)
	if store.writes_allowed >= 0 && store.writes >= store.writes_allowed {
		return .Failed
	}
	if len(name) == 0 || len(name) > MEMORY_PRIVATE_STORE_NAME_BYTES {
		return .Failed
	}
	in_large := len(data) > MEMORY_PRIVATE_STORE_OBJECT_BYTES
	if in_large && len(data) > len(store.large_bytes) - store.large_used {
		return .Failed
	}
	object := memory_private_store_find(store, name)
	if object == nil {
		for &candidate in store.objects {
			if !candidate.used {
				object = &candidate
				break
			}
		}
	}
	if object == nil {
		return .Failed
	}
	store.writes += 1
	object.used = true
	copy(object.name[:], name)
	object.name_length = len(name)
	object.in_large = in_large
	if in_large {
		object.large_start = store.large_used
		copy(store.large_bytes[store.large_used:][:len(data)], data)
		store.large_used += len(data)
	} else {
		object.large_start = 0
		copy(object.bytes[:], data)
	}
	object.length = len(data)
	object.generation = i64(store.writes)
	return .Ok
}

@(private = "file")
memory_private_store_write_range :: proc "contextless" (
	user: rawptr,
	name: string,
	offset: u64,
	data: []u8,
	total_size: u64,
	final: bool,
) -> Private_Store_Status {
	store := (^Memory_Private_Store)(user)
	if store.writes_allowed >= 0 && store.writes >= store.writes_allowed {
		return .Failed
	}
	if len(name) == 0 || len(name) > MEMORY_PRIVATE_STORE_NAME_BYTES {
		return .Failed
	}
	if offset > total_size || u64(len(data)) > total_size - offset {
		return .Failed
	}
	object := memory_private_store_find(store, name)
	if offset == 0 {
		in_large := total_size > MEMORY_PRIVATE_STORE_OBJECT_BYTES
		if in_large && total_size > u64(len(store.large_bytes) - store.large_used) {
			return .Failed
		}
		if object == nil {
			for &candidate in store.objects {
				if !candidate.used {
					object = &candidate
					break
				}
			}
		}
		if object == nil {
			return .Failed
		}
		object.used = true
		copy(object.name[:], name)
		object.name_length = len(name)
		object.in_large = in_large
		if in_large {
			object.large_start = store.large_used
			store.large_used += int(total_size)
		} else {
			object.large_start = 0
		}
		object.length = int(total_size)
	}
	if object == nil || u64(object.length) != total_size {
		return .Failed
	}
	if len(data) > 0 {
		dst := memory_private_object_bytes(store, object)
		copy(dst[offset:][:len(data)], data)
	}
	if final {
		store.writes += 1
		object.generation = i64(store.writes)
	}
	return .Ok
}

@(private = "file")
memory_private_store_rename :: proc "contextless" (user: rawptr, from_name: string, to_name: string) -> Private_Store_Status {
	store := (^Memory_Private_Store)(user)
	if len(from_name) == 0 || len(to_name) == 0 || len(to_name) > MEMORY_PRIVATE_STORE_NAME_BYTES {
		return .Failed
	}
	src := memory_private_store_find(store, from_name)
	if src == nil {
		return .Absent
	}
	if from_name == to_name {
		return .Ok
	}
	if memory_private_store_find(store, to_name) != nil {
		return .Failed
	}
	copy(src.name[:], to_name)
	src.name_length = len(to_name)
	store.writes += 1
	src.generation = i64(store.writes)
	return .Ok
}

@(private = "file")
memory_private_store_size :: proc "contextless" (user: rawptr, name: string) -> (bytes: u64, status: Private_Store_Status) {
	object := memory_private_store_find((^Memory_Private_Store)(user), name)
	if object == nil {
		return 0, .Absent
	}
	return u64(object.length), .Ok
}

@(private = "file")
memory_private_store_read_range :: proc "contextless" (user: rawptr, name: string, offset: u64, into: []u8) -> (count: int, status: Private_Store_Status) {
	store := (^Memory_Private_Store)(user)
	store.reads += 1
	object := memory_private_store_find(store, name)
	if object == nil {
		return 0, .Absent
	}
	if offset >= u64(object.length) {
		return 0, .Ok
	}
	most := min(len(into), MEMORY_PRIVATE_STORE_RANGE_BYTES)
	if store.range_short > 0 {
		most = min(most, store.range_short)
	}
	return copy(into[:most], memory_private_object_bytes(store, object)[offset:]), .Ok
}

// A remove counts as a write, under the same bound of the writes.
@(private = "file")
memory_private_store_remove :: proc "contextless" (user: rawptr, name: string) -> Private_Store_Status {
	store := (^Memory_Private_Store)(user)
	if store.writes_allowed >= 0 && store.writes >= store.writes_allowed {
		return .Failed
	}
	object := memory_private_store_find(store, name)
	if object == nil {
		return .Absent
	}
	object^ = {}
	store.removes += 1
	store.writes += 1
	return .Ok
}

// The entries of a memory store in byte order: a selection of the next
// name after the last one given, for each row, while the names fit.
@(private = "file")
memory_private_store_list :: proc "contextless" (user: rawptr, after: string, rows: []Private_Store_Entry, names: []u8) -> (count: int, status: Private_Store_Status) {
	store := (^Memory_Private_Store)(user)
	last := after
	used := 0
	for count < len(rows) {
		next: ^Memory_Private_Object
		for &object in store.objects {
			if !object.used {
				continue
			}
			name := string(object.name[:object.name_length])
			if name <= last {
				continue
			}
			if next == nil || name < string(next.name[:next.name_length]) {
				next = &object
			}
		}
		if next == nil || used + next.name_length > len(names) {
			break
		}
		copy(names[used:], next.name[:next.name_length])
		rows[count] = {name_offset = used, name_count = next.name_length, size = i64(next.length), generation = next.generation}
		last = string(names[used:][:next.name_length])
		used += next.name_length
		count += 1
	}
	return count, .Ok
}

// The bounds of the dialog of a difference on the trusted display: a plan
// name, and an item of a side. A side has any count of items: the plans
// service gives each side as bytes in a memory object (plan_diff_ask),
// the dialog scrolls, and its accept counts only after the principal saw
// its last row. An item is in the font of the cells, cut into lines of
// PLAN_DISPLAY_LINE_CHARACTERS characters: the room of a line of the
// dialog, 424 pixels, in cells of 8 pixels. No item is cut short. The
// compositor checks its own bounds against these (src/md/features/powerbox.md,
// "The relation to the other paths").
PLAN_DISPLAY_NAME_BYTES :: 48 // Format property: the room of the name in the head of the dialog.
PLAN_DISPLAY_ITEM_BYTES :: 64 + MAX_ENTRY_NAME_BYTES + PLAN_VALUE_TEXT_BYTES // Format property: the kind, the name, " = " and a text in quotes.
PLAN_DISPLAY_LINE_CHARACTERS :: 53 // Format property: 424 pixels of a line in cells of 8.
// Between two items of a list: a line feed, which no item holds (the border
// of a plan refuses a control byte in a text, and a name has none).
PLAN_DISPLAY_ITEM_SEPARATOR :: "\n"

// plan_display_item_lines gives the lines that an item takes in the dialog:
// its characters, PLAN_DISPLAY_LINE_CHARACTERS on each line, and 1 for the
// empty item.
plan_display_item_lines :: proc "contextless" (item: string) -> int {
	characters := 0
	for byte in transmute([]u8)item {
		// A byte that starts a character: not a continuation byte of UTF-8.
		if byte & 0xC0 != 0x80 {
			characters += 1
		}
	}
	return max(1, (characters + PLAN_DISPLAY_LINE_CHARACTERS - 1) / PLAN_DISPLAY_LINE_CHARACTERS)
}

// The amount (isolated.CALLER_AMOUNT_MASK) of the grant of a connection to
// the holder of Display whose caller holds the role Plans now. Each service
// gives the amount its own meaning; the root service writes this one, and
// writes the grant of each such connection again when the roles change, so
// a module that lost the role Plans loses it. The holder of Plans acts for
// nobody: this amount, not the grant to act for the principal, lets the
// display show it a difference.
DISPLAY_AMOUNT_PLANS_HOLDER :: u64(1)

// plan_display_caller_allowed says if the trusted display serves
// plan_diff_ask and plan_diff_poll to a connection with this grant: the
// holder of Plans, or a caller that acts for its principal.
//
// Example: `plan_display_caller_allowed(DISPLAY_AMOUNT_PLANS_HOLDER)` is
// true; `plan_display_caller_allowed(0)` is false.
plan_display_caller_allowed :: proc "contextless" (grant: u64) -> bool {
	return grant & isolated.CALLER_ACTS_FOR_PRINCIPAL != 0 || grant & isolated.CALLER_AMOUNT_MASK == DISPLAY_AMOUNT_PLANS_HOLDER
}

// The amount of the grant of a connection to the holder of Display whose
// caller may ask the principal to decide one act of an agent: a process
// whose start grant set has the term asks_acts, as the assistant
// (src/md/features/assistant.md, "The right to ask an act"). It is not the
// grant to act for the principal, which would open each export of the
// display that serves the principal.
DISPLAY_AMOUNT_ACT_ASKER :: u64(2)

// act_display_caller_allowed says if the trusted display serves act_ask,
// act_poll and act_cancel to a connection with this grant: an asker of
// acts, or a caller that acts for its principal.
//
// Example: `act_display_caller_allowed(DISPLAY_AMOUNT_ACT_ASKER)` is true;
// `act_display_caller_allowed(DISPLAY_AMOUNT_PLANS_HOLDER)` is false.
act_display_caller_allowed :: proc "contextless" (grant: u64) -> bool {
	return grant & isolated.CALLER_ACTS_FOR_PRINCIPAL != 0 || grant & isolated.CALLER_AMOUNT_MASK == DISPLAY_AMOUNT_ACT_ASKER
}

// The decision of the trusted display on the difference of a plan, as the
// export plan_diff_poll of the Display role gives it. The values cross the
// border of the export: the compositor writes i64(member).
Plan_Display_Decision :: enum u64 {
	Pending  = 0, // The dialog of the difference still shows.
	Accepted = 1,
	Refused  = 2,
	Unknown  = 3, // The display holds no decision of this serial: a later dialog replaced it, or it never showed.
}

// plan_display_decision_of_word is the border of a decision word: a word
// that names no member is refused.
plan_display_decision_of_word :: proc "contextless" (word: i64) -> (decision: Plan_Display_Decision, ok: bool) {
	switch word {
	case i64(Plan_Display_Decision.Pending):
		return .Pending, true
	case i64(Plan_Display_Decision.Accepted):
		return .Accepted, true
	case i64(Plan_Display_Decision.Refused):
		return .Refused, true
	case i64(Plan_Display_Decision.Unknown):
		return .Unknown, true
	}
	return .Unknown, false
}

// A generation object and a current object start with their rows of
// format_header, Plan_Generation and Plan_Current. The version of a
// generation object names its entry row with the kind of a value and its
// text (PLAN_ENTRY_ROW_WIRE_SIZE): a reader refuses an object of the row
// before with Bad_Header, never reads it at the wrong size.

// The bytes of one entry row in a generation object: the words, three
// hashes, the name and the text of a value.
PLAN_ENTRY_ROW_WIRE_SIZE :: 7 * 8 + 3 * blake3.HASH_SIZE + MAX_ENTRY_NAME_BYTES + PLAN_VALUE_TEXT_BYTES
// The store keeps the whole text of a value in its row, as the entry holds
// it: a row of the store is no record that a call carries.

// The head of a generation object: its magic, the applied plan record and
// the count of its rows (4 bytes, then 4 zero bytes).
PLAN_GENERATION_HEAD_SIZE :: format_header.HEADER_SIZE + APPLIED_PLAN_WIRE_SIZE + 8


// The bytes of a current object: its magic, the principal, the current and
// the highest generation, and the hash of the current plan.
PLAN_CURRENT_WIRE_SIZE :: format_header.HEADER_SIZE + 4 + 3 * 8 + blake3.HASH_SIZE


// The pointer of the generations of a principal that its current object holds.
Plan_Current_Record :: struct {
	principal:          u64,
	current_generation: u64,
	highest_generation: u64,
	current_plan_hash:  blake3.Hash,
}

// The name of an object of a service of the declarations.
Private_Object_Name :: struct {
	bytes:  [64]u8,
	length: int,
}

// plan_object_name gives "plan_<principal>_<generation>", or
// "plan_<principal>_current" when current is true.
plan_object_name :: proc "contextless" (principal: u64, generation: u64, current: bool) -> (name: Private_Object_Name) {
	private_object_name_append(&name, "plan_")
	private_object_name_append_decimal(&name, principal)
	private_object_name_append(&name, "_")
	if current {
		private_object_name_append(&name, "current")
	} else {
		private_object_name_append_decimal(&name, generation)
	}
	return name
}

// private_object_name_text gives the text of a name.
private_object_name_text :: proc "contextless" (name: ^Private_Object_Name) -> string {
	return string(name.bytes[:name.length])
}

// private_object_name_append adds text at the end of a name, as far as it fits.
private_object_name_append :: proc "contextless" (name: ^Private_Object_Name, text: string) {
	for index in 0 ..< len(text) {
		if name.length < len(name.bytes) {
			name.bytes[name.length] = text[index]
			name.length += 1
		}
	}
}

// private_object_name_append_decimal adds the decimal digits of value.
private_object_name_append_decimal :: proc "contextless" (name: ^Private_Object_Name, value: u64) {
	digits: [20]u8
	count := 0
	rest := value
	for {
		digits[count] = u8('0' + rest % 10)
		count += 1
		rest /= 10
		if rest == 0 {
			break
		}
	}
	for index := count - 1; index >= 0; index -= 1 {
		if name.length < len(name.bytes) {
			name.bytes[name.length] = digits[index]
			name.length += 1
		}
	}
}

// hash_of_hexadecimal reads a hash from 64 lowercase hexadecimal digits,
// the form of a hash in a name and on the console. Any other text is
// refused: an uppercase digit, a wrong length, a byte that is no digit.
hash_of_hexadecimal :: proc "contextless" (digits: []u8) -> (hash: blake3.Hash, ok: bool) {
	if len(digits) != 2 * blake3.HASH_SIZE {
		return {}, false
	}
	value :: proc "contextless" (digit: u8) -> (number: u8, ok: bool) {
		switch digit {
		case '0' ..= '9':
			return digit - '0', true
		case 'a' ..= 'f':
			return digit - 'a' + 10, true
		}
		return 0, false
	}
	for index in 0 ..< blake3.HASH_SIZE {
		high := value(digits[2 * index]) or_return
		low := value(digits[2 * index + 1]) or_return
		hash[index] = high << 4 | low
	}
	return hash, true
}

// private_object_name_append_hash adds the first digits of a hash, in
// lowercase hexadecimal, as far as they fit.
private_object_name_append_hash :: proc "contextless" (name: ^Private_Object_Name, digest: blake3.Hash, digits: int) {
	hex_digits := "0123456789abcdef"
	for index in 0 ..< min(digits, 2 * len(digest)) {
		if name.length >= len(name.bytes) {
			return
		}
		value := digest[index / 2]
		name.bytes[name.length] = hex_digits[index % 2 == 0 ? value >> 4 : value & 0x0f]
		name.length += 1
	}
}

// encode_plan_generation writes the generation object of record and its
// plan into output. The plan must be the plan of the record: its hash and
// its principal are checked, so a generation object never names another plan.
encode_plan_generation :: proc "contextless" (record: ^Applied_Plan_Record, plan: ^Plan_Spec, output: []u8) -> (written: int, refusal: Plan_Refusal) {
	if record == nil || plan == nil {
		return 0, .Buffer_Too_Small
	}
	if plan.entry_count == 0 {
		return 0, .Empty_Plan
	}
	digest, hash_refusal := plan_hash(plan)
	if hash_refusal != .None {
		return 0, hash_refusal
	}
	if digest != record.plan_hash {
		return 0, .Store_Damaged
	}
	if plan.principal != record.principal {
		return 0, .Principal_Mismatch
	}
	size := PLAN_GENERATION_HEAD_SIZE + int(plan.entry_count) * PLAN_ENTRY_ROW_WIRE_SIZE
	if len(output) < size {
		return 0, .Buffer_Too_Small
	}
	format_header.header_write(output, .Plan_Generation)
	if _, record_refusal := encode_applied_plan_record(record, output[format_header.HEADER_SIZE:format_header.HEADER_SIZE + APPLIED_PLAN_WIRE_SIZE]); record_refusal != .None {
		return 0, record_refusal
	}
	head_rest := format_header.HEADER_SIZE + APPLIED_PLAN_WIRE_SIZE
	byte_order.write_u32_little_endian(output, head_rest, plan.entry_count)
	byte_order.write_u32_little_endian(output, head_rest + 4, 0)
	for index in 0 ..< int(plan.entry_count) {
		entry := &plan.entries[plan.order[index]]
		place := PLAN_GENERATION_HEAD_SIZE + index * PLAN_ENTRY_ROW_WIRE_SIZE
		intrinsics.mem_zero(&output[place], PLAN_ENTRY_ROW_WIRE_SIZE)
		byte_order.write_u64_little_endian(output, place, entry.kind_word)
		byte_order.write_u64_little_endian(output, place + 8, entry.role_word)
		byte_order.write_u64_little_endian(output, place + 16, entry.start_grants_mask)
		byte_order.write_u64_little_endian(output, place + 24, entry.store_rights_word)
		copy(output[place + 32:place + 64], entry.module_hash[:])
		copy(output[place + 64:place + 96], entry.interposed_over_hash[:])
		copy(output[place + 96:place + 128], entry.recipe_hash[:])
		copy(output[place + 128:place + 192], entry.name_bytes[:min(int(entry.name_length), MAX_ENTRY_NAME_BYTES)])
		byte_order.write_u64_little_endian(output, place + 192, entry.value_word)
		byte_order.write_u64_little_endian(output, place + 200, entry.value_layer_word)
		byte_order.write_u64_little_endian(output, place + 208, entry.value_kind_word)
		copy(output[place + 216:place + 216 + PLAN_VALUE_TEXT_BYTES], entry.value_text[:min(int(entry.value_text_length), PLAN_VALUE_TEXT_BYTES)])
	}
	return size, .None
}

// plan_generation_size gives the bytes of a generation object of a plan of
// count entries: the size that a caller gives encode_plan_generation.
plan_generation_size :: proc "contextless" (count: u32) -> int {
	return PLAN_GENERATION_HEAD_SIZE + int(count) * PLAN_ENTRY_ROW_WIRE_SIZE
}

// plan_generation_entry_count gives the count of entries of a generation
// object of input bytes, read from its size, so that a caller gives
// decode_plan_generation a plan with that memory. ok is false for a size
// that no generation object has.
plan_generation_entry_count :: proc "contextless" (input: []u8) -> (count: u32, ok: bool) {
	if len(input) <= PLAN_GENERATION_HEAD_SIZE || (len(input) - PLAN_GENERATION_HEAD_SIZE) % PLAN_ENTRY_ROW_WIRE_SIZE != 0 {
		return 0, false
	}
	rows := (len(input) - PLAN_GENERATION_HEAD_SIZE) / PLAN_ENTRY_ROW_WIRE_SIZE
	if rows > int(PLAN_ENTRY_COUNT_LIMIT) {
		return 0, false
	}
	return u32(rows), true
}

// decode_plan_generation reads a generation object of principal and
// generation, and checks it whole: its head, each row at the border of a
// plan, the hash of the plan against its record, and the principal and the
// generation that its name gives. out holds the plan in its own memory, as
// many entries as plan_generation_entry_count gives. On a refusal, record
// is zero and out is empty, and keeps its memory.
decode_plan_generation :: proc "contextless" (input: []u8, principal: u64, generation: u64, out: ^Plan_Spec) -> (record: Applied_Plan_Record, refusal: Plan_Refusal) {
	if out == nil {
		return {}, .Buffer_Too_Small
	}
	plan_clear(out)
	if len(input) < PLAN_GENERATION_HEAD_SIZE {
		return {}, .Truncated
	}
	if !format_header.accepted(format_header.header_read(input, .Plan_Generation)) {
		return {}, .Bad_Header
	}
	record, refusal = decode_applied_plan_record(input[format_header.HEADER_SIZE:format_header.HEADER_SIZE + APPLIED_PLAN_WIRE_SIZE])
	if refusal != .None {
		return {}, refusal
	}
	head_rest := format_header.HEADER_SIZE + APPLIED_PLAN_WIRE_SIZE
	count := byte_order.read_u32_little_endian(input, head_rest)
	if byte_order.read_u32_little_endian(input, head_rest + 4) != 0 {
		return {}, .Bad_Header
	}
	if count == 0 || count > PLAN_ENTRY_COUNT_LIMIT {
		return {}, .Store_Damaged
	}
	size := plan_generation_size(count)
	if len(input) < size {
		return {}, .Truncated
	}
	if len(input) > size {
		return {}, .Trailing_Bytes
	}
	if record.principal != principal || record.generation != generation {
		return {}, .Store_Damaged
	}
	if int(count) > len(out.entries) || int(count) > len(out.order) {
		return {}, .Buffer_Too_Small
	}
	// Each row of the store is one entry, its whole text included: its name
	// and its text end at their first zero byte, with zeros after them, so
	// one plan has one form; then the border of a plan checks it whole.
	out.principal = principal
	for index in 0 ..< int(count) {
		place := PLAN_GENERATION_HEAD_SIZE + index * PLAN_ENTRY_ROW_WIRE_SIZE
		entry := &out.entries[index]
		entry^ = {}
		entry.kind_word = byte_order.read_u64_little_endian(input, place)
		entry.role_word = byte_order.read_u64_little_endian(input, place + 8)
		entry.start_grants_mask = byte_order.read_u64_little_endian(input, place + 16)
		entry.store_rights_word = byte_order.read_u64_little_endian(input, place + 24)
		copy(entry.module_hash[:], input[place + 32:place + 64])
		copy(entry.interposed_over_hash[:], input[place + 64:place + 96])
		copy(entry.recipe_hash[:], input[place + 96:place + 128])
		name_length, name_ok := text_field_length(input[place + 128:place + 192])
		text_length, text_ok := text_field_length(input[place + 216:place + 216 + PLAN_VALUE_TEXT_BYTES])
		if !name_ok || name_length == 0 || !text_ok {
			plan_clear(out)
			return {}, .Store_Damaged
		}
		copy(entry.name_bytes[:], input[place + 128:][:name_length])
		entry.name_length = u8(name_length)
		entry.value_word = byte_order.read_u64_little_endian(input, place + 192)
		entry.value_layer_word = byte_order.read_u64_little_endian(input, place + 200)
		entry.value_kind_word = byte_order.read_u64_little_endian(input, place + 208)
		copy(entry.value_text[:], input[place + 216:][:text_length])
		entry.value_text_length = u16(text_length)
	}
	out.entry_count = count
	digest, hash_refusal := plan_hash(out)
	if hash_refusal != .None || digest != record.plan_hash {
		plan_clear(out)
		return {}, .Store_Damaged
	}
	return record, .None
}

// encode_plan_current writes the current object of a principal.
encode_plan_current :: proc "contextless" (current: ^Plan_Current_Record, output: []u8) -> (written: int, refusal: Plan_Refusal) {
	if current == nil || len(output) < PLAN_CURRENT_WIRE_SIZE {
		return 0, .Buffer_Too_Small
	}
	if current.current_generation == 0 || current.current_generation > current.highest_generation || hash_is_zero(current.current_plan_hash) {
		return 0, .Unknown_Generation
	}
	format_header.header_write(output, .Plan_Current)
	byte_order.write_u32_little_endian(output, 12, 0)
	byte_order.write_u64_little_endian(output, 16, current.principal)
	byte_order.write_u64_little_endian(output, 24, current.current_generation)
	byte_order.write_u64_little_endian(output, 32, current.highest_generation)
	copy(output[40:72], current.current_plan_hash[:])
	return PLAN_CURRENT_WIRE_SIZE, .None
}

// decode_plan_current reads the current object of principal and checks it:
// its principal, a current generation from 1 to the highest one, and a plan
// hash.
decode_plan_current :: proc "contextless" (input: []u8, principal: u64) -> (current: Plan_Current_Record, refusal: Plan_Refusal) {
	if len(input) < PLAN_CURRENT_WIRE_SIZE {
		return {}, .Truncated
	}
	if len(input) > PLAN_CURRENT_WIRE_SIZE {
		return {}, .Trailing_Bytes
	}
	if !format_header.accepted(format_header.header_read(input, .Plan_Current)) || byte_order.read_u32_little_endian(input, 12) != 0 {
		return {}, .Bad_Header
	}
	current.principal = byte_order.read_u64_little_endian(input, 16)
	current.current_generation = byte_order.read_u64_little_endian(input, 24)
	current.highest_generation = byte_order.read_u64_little_endian(input, 32)
	copy(current.current_plan_hash[:], input[40:72])
	if current.principal != principal || current.current_generation == 0 || current.current_generation > current.highest_generation || hash_is_zero(current.current_plan_hash) {
		return {}, .Store_Damaged
	}
	return current, .None
}


// A realisation object and a lexicon object start with their rows of
// format_header, Realisation_Object and Lexicon_Object. A stored recipe
// object is the recipe object of the cache (recipe_object_encode).

// The head of a realisation object: its magic, the recipe hash, the output
// hash, the output kind, the origin, the signer key, the signature and the
// count of the bytes of the output.
REALISATION_OBJECT_HEAD_SIZE :: format_header.HEADER_SIZE + 2 * blake3.HASH_SIZE + 8 + 8 + object_cache.PUBLIC_KEY_SIZE + object_cache.SIGNATURE_SIZE + 8

// The hexadecimal digits of the recipe hash in the name of a realisation
// object: the name of an entry of a store has at most 64 bytes, and the
// object holds the whole hash, which the reader checks.
REALISATION_NAME_HASH_DIGITS :: 52

// The hexadecimal digits of the hash of a lexicon name in the name of a
// lexicon object.
LEXICON_NAME_HASH_DIGITS :: 24

// realisation_object_name gives "realisation_" and the first digits of the
// recipe hash.
realisation_object_name :: proc "contextless" (recipe_hash: blake3.Hash) -> (name: Private_Object_Name) {
	private_object_name_append(&name, REALISATION_OBJECT_PREFIX)
	private_object_name_append_hash(&name, recipe_hash, REALISATION_NAME_HASH_DIGITS)
	return name
}

// recipe_object_name gives "recipe_" and the first digits of the recipe
// hash: a recipe that a writer of the store (the machine test, a later
// import) keeps for the service to register at its first build.
recipe_object_name :: proc "contextless" (recipe_hash: blake3.Hash) -> (name: Private_Object_Name) {
	private_object_name_append(&name, "recipe_")
	private_object_name_append_hash(&name, recipe_hash, REALISATION_NAME_HASH_DIGITS)
	return name
}

// The prefix of the name of a realisation object: the retention rule of the
// recipes service lists the store for it.
REALISATION_OBJECT_PREFIX :: "realisation_"

// lexicon_object_name gives "lexicon_<principal>_" and the first digits of
// the hash of the lexicon name.
lexicon_object_name :: proc "contextless" (principal: u64, lexicon_name: []u8) -> (name: Private_Object_Name) {
	private_object_name_append(&name, "lexicon_")
	private_object_name_append_decimal(&name, principal)
	private_object_name_append(&name, "_")
	private_object_name_append_hash(&name, blake3.hash(lexicon_name), LEXICON_NAME_HASH_DIGITS)
	return name
}

// encode_realisation_object writes the realisation object of record: its
// head, with its origin word and the count of the bytes of its output. The
// output is the object of its output hash (blob_object_name).
encode_realisation_object :: proc "contextless" (record: ^object_cache.Realisation_Record, origin_word: u64, output_length: u64, output: []u8) -> (written: int, refusal: Recipe_Refusal) {
	if record == nil {
		return 0, .Buffer_Too_Small
	}
	if len(output) < REALISATION_OBJECT_HEAD_SIZE {
		return 0, .Buffer_Too_Small
	}
	format_header.header_write(output, .Realisation_Object)
	place := format_header.HEADER_SIZE
	copy(output[place:place + blake3.HASH_SIZE], record.recipe_hash[:])
	place += blake3.HASH_SIZE
	copy(output[place:place + blake3.HASH_SIZE], record.output_hash[:])
	place += blake3.HASH_SIZE
	byte_order.write_u64_little_endian(output, place, u64(record.output_kind))
	byte_order.write_u64_little_endian(output, place + 8, origin_word)
	place += 16
	copy(output[place:place + object_cache.PUBLIC_KEY_SIZE], record.signer_public_key[:])
	place += object_cache.PUBLIC_KEY_SIZE
	copy(output[place:place + object_cache.SIGNATURE_SIZE], record.signature[:])
	place += object_cache.SIGNATURE_SIZE
	byte_order.write_u64_little_endian(output, place, output_length)
	return REALISATION_OBJECT_HEAD_SIZE, .None
}

// decode_realisation_object reads a realisation object of recipe_hash and
// checks it whole: its size, its head, its recipe hash and its output kind
// against expected_kind. Any fault is Store_Damaged. The reader then checks
// the bytes of the output against the output hash before it takes them.
decode_realisation_object :: proc "contextless" (input: []u8, recipe_hash: blake3.Hash, expected_kind: object_cache.Cache_Object_Kind) -> (record: object_cache.Realisation_Record, origin_word: u64, output_length: u64, refusal: Recipe_Refusal) {
	record, origin_word, output_length, refusal = realisation_object_head_read(input)
	if refusal != .None || record.output_kind != expected_kind || record.recipe_hash != recipe_hash {
		return {}, 0, 0, .Store_Damaged
	}
	return record, origin_word, output_length, .None
}

// realisation_object_head_read is the one border of the head of a
// realisation object: its size, its format header, its output kind and the
// bound of its output. A reader that does not know the recipe or the kind
// yet (the retention) takes them from here; any fault is Store_Damaged.
realisation_object_head_read :: proc "contextless" (input: []u8) -> (record: object_cache.Realisation_Record, origin_word: u64, output_length: u64, refusal: Recipe_Refusal) {
	if len(input) != REALISATION_OBJECT_HEAD_SIZE {
		return {}, 0, 0, .Store_Damaged
	}
	if !format_header.accepted(format_header.header_read(input, .Realisation_Object)) {
		return {}, 0, 0, .Store_Damaged
	}
	place := format_header.HEADER_SIZE
	copy(record.recipe_hash[:], input[place:place + blake3.HASH_SIZE])
	place += blake3.HASH_SIZE
	copy(record.output_hash[:], input[place:place + blake3.HASH_SIZE])
	place += blake3.HASH_SIZE
	kind_word := byte_order.read_u64_little_endian(input, place)
	origin_word = byte_order.read_u64_little_endian(input, place + 8)
	place += 16
	copy(record.signer_public_key[:], input[place:place + object_cache.PUBLIC_KEY_SIZE])
	place += object_cache.PUBLIC_KEY_SIZE
	copy(record.signature[:], input[place:place + object_cache.SIGNATURE_SIZE])
	place += object_cache.SIGNATURE_SIZE
	output_length = byte_order.read_u64_little_endian(input, place)
	kind, kind_ok := object_cache.cache_object_kind_of_word(kind_word)
	if !kind_ok || output_length > RECIPE_OUTPUT_BYTES_MOST {
		return {}, 0, 0, .Store_Damaged
	}
	record.output_kind = kind
	return record, origin_word, output_length, .None
}

// encode_lexicon_object writes the lexicon object of a lexicon: its name,
// the evaluation of its lexicon.lex and the canonical evaluation output of its pins.lex.
encode_lexicon_object :: proc "contextless" (lexicon_name: []u8, evaluation: []u8, pins_evaluation: []u8, output: []u8) -> (written: int, ok: bool) {
	if len(lexicon_name) == 0 || len(lexicon_name) > MAX_ENTRY_NAME_BYTES {
		return 0, false
	}
	size := format_header.HEADER_SIZE + 12 + MAX_ENTRY_NAME_BYTES + len(evaluation) + len(pins_evaluation)
	if len(output) < size {
		return 0, false
	}
	format_header.header_write(output, .Lexicon_Object)
	byte_order.write_u32_little_endian(output, 12, u32(len(lexicon_name)))
	byte_order.write_u32_little_endian(output, 16, u32(len(evaluation)))
	byte_order.write_u32_little_endian(output, 20, u32(len(pins_evaluation)))
	for index in 0 ..< MAX_ENTRY_NAME_BYTES {
		output[24 + index] = index < len(lexicon_name) ? lexicon_name[index] : 0
	}
	place := 24 + MAX_ENTRY_NAME_BYTES
	copy(output[place:], evaluation)
	copy(output[place + len(evaluation):], pins_evaluation)
	return size, true
}

// decode_lexicon_object reads a lexicon object and checks that it is whole
// and that it names lexicon_name. It gives the evaluation and the canonical
// evaluation output of pins.lex as parts of input.
decode_lexicon_object :: proc "contextless" (input: []u8, lexicon_name: []u8) -> (evaluation: []u8, pins_evaluation: []u8, ok: bool) {
	head := 24 + MAX_ENTRY_NAME_BYTES
	if len(input) < head {
		return nil, nil, false
	}
	if !format_header.accepted(format_header.header_read(input, .Lexicon_Object)) {
		return nil, nil, false
	}
	name_length := int(byte_order.read_u32_little_endian(input, 12))
	evaluation_length := int(byte_order.read_u32_little_endian(input, 16))
	pins_length := int(byte_order.read_u32_little_endian(input, 20))
	if name_length != len(lexicon_name) || name_length == 0 || name_length > MAX_ENTRY_NAME_BYTES {
		return nil, nil, false
	}
	if evaluation_length > len(input) - head || pins_length != len(input) - head - evaluation_length {
		return nil, nil, false
	}
	for index in 0 ..< MAX_ENTRY_NAME_BYTES {
		expected := index < name_length ? lexicon_name[index] : 0
		if input[24 + index] != expected {
			return nil, nil, false
		}
	}
	return input[head:head + evaluation_length], input[head + evaluation_length:], true
}
