package disk_process

// The disk grant table of one principal: each row binds a nickname to the
// hash of one module file, and holds the grants of that file
// (docs/MODULE_CONTRACT.md, "The grants of a disk process").
//
// The root service keeps one table for each principal and applies the rules
// of this file; the console checks a nickname and a grant with them before
// it sends a command. The persisted form (`table_encode`, `table_decode`)
// carries a tag of keyed BLAKE2b under a key that only the passphrase of the
// principal gives, so a reader of the disk cannot add a grant.
//
// The table also holds the client keys of `remote` that its principal
// allowed (src/md/features/remote_client_keys.md), so such a grant lasts
// across a restart under the same tag as the grants of the disk processes.
// The client table of the root service is the form of these keys while the
// machine runs.
//
// See [disk grant table](term:disk-grant-table) and [nickname](term:nickname).

import "modus:contract/byte_order"
import "modus:contract/format_header"
import "modus:contract/enum_word"
import "modus:contract/remote"
import rd "modus:contract/root_delegation"
import "modus:contract/start_grant"
import blake2 "modus:cryptography/_blake2"

// The rows of one table: the disk processes with a grant, of one principal.
ROW_CAPACITY :: 16

// The client keys of `remote` in one table: as many as the client table
// gives one principal, so each key of the table can have its row there.
CLIENT_KEY_CAPACITY :: remote.CLIENT_ROWS_OF_ONE_PRINCIPAL
// The bytes of a client key: an Ed25519 public key.
CLIENT_KEY_SIZE :: 32

// The grants of a row: what a command gives to a disk process, and the
// choice of a start policy.
Disk_Grant :: enum u8 {
	Store        = 0, // An isolated store of its own, attached to its nickname.
	// The start policy that the next start of the machine runs, with the
	// start grant Start_Policy and nothing else
	// (src/md/features/start_policy.md, "A start policy from the disk").
	// Only Start_Policy_Choice of principal 0 gives it, never a command of
	// a grant: a row that holds it holds no other grant, and one row of a
	// table holds it at most.
	Start_Policy = 1,
}
Disk_Grants :: bit_set[Disk_Grant;u8]

// The name of each grant, as the console and the log write it.
@(rodata)
disk_grant_names := [Disk_Grant]string {
	.Store        = "store",
	.Start_Policy = "start_policy",
}

// The prefix of the name of the store of a nickname. The name of a module
// has no byte '-', so no store of a module of the boot image has it.
STORE_PREFIX :: "disk-"

// What a command can do with a start grant (start_grant.Grant), for a disk
// process: the result of `grant_by_command`.
Command_Answer :: enum u8 {
	Given, // A command gives it: `given` is its Disk_Grant.
	Never, // No command ever gives it: it reaches the whole machine, a device, or the principal.
	Not_Built, // A command could give it, and none does yet.
}

// grant_by_command says if a command gives a start grant to a disk process.
// The ring of the root service, a right over the machine or a device, and
// the right to act for the principal are Never: each one is the whole
// machine, or the principal.
grant_by_command :: proc "contextless" (grant: start_grant.Grant) -> (given: Disk_Grant, answer: Command_Answer) {
	switch grant {
	case .Store:
		return .Store, .Given
	case .Root_Ring, .Connect, .Principals, .Tpm, .Debugger, .Inspect, .Stop, .Schedule, .Counters, .Data_Disk, .Scratch_Disk, .Network_Device, .Sound_Device, .Settings, .Clock, .Replace, .System_Part, .Acts_For_Principal, .Versions_Erase, .Remote_Clients, .Start_Policy, .Screen_Capture, .Plans, .Grants_Manage, .Open_Editor, .Read_Only_Trees:
		// The start grant of a start policy starts and stops each process
		// of the machine, and the capture of the screen shows each window
		// of the principal: a disk grant never gives them.
		return .Store, .Never
	case .Image, .Log_Records, .Serve, .Terminal, .Replacements, .Network, .History_Store, .Debug_Image, .Palette:
		return .Store, .Not_Built
	}
	return .Store, .Never
}

// nickname_grant_problem checks a nickname that a grant names. It is the
// name of an entry (name_problem), and it has letters, digits, '-' and '_'
// only: a '.' could build the ending ".history" or ".principal.N" of the
// name of another store. offset is the place of the byte of Bad_Byte.
nickname_grant_problem :: proc "contextless" (nickname: string) -> (problem: Name_Problem, offset: int) {
	problem, offset = name_problem(nickname)
	if problem != .None {
		return
	}
	for index in 0 ..< len(nickname) {
		switch nickname[index] {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '-', '_':
		case:
			return .Bad_Byte, index
		}
	}
	return .None, 0
}

// store_process_name writes the name that the root service gives the
// storage service for the store of a nickname, before the ending of the
// principal: STORE_PREFIX and the nickname. It fits: 5 + 23 bytes.
store_process_name :: proc "contextless" (out: ^[32]u8, nickname: string) -> string {
	out^ = {}
	count := copy(out^[:], STORE_PREFIX)
	count += copy(out^[count:len(out^) - 1], nickname)
	return string(out^[:count])
}

// How long a row lasts across a restart of the machine.
Persistence :: enum u8 {
	Global  = 0, // The global setting of the table.
	Persist = 1, // An exception: the row persists.
	Forget  = 2, // An exception: the row lasts until the machine stops.
}

// One row: a nickname, the file that it names, and its grants.
Grant_Row :: struct {
	nickname:        [NAME_LIMIT]u8,
	nickname_length: int,
	hash:            [HASH_SIZE]u8, // The BLAKE3 hash of the module file. Never 32 zero bytes.
	grants:          Disk_Grants,
	persistence:     Persistence,
}

// One persisted client key of `remote` and `remote_display`, with its uses.
Client_Key_Row :: struct {
	key:  [CLIENT_KEY_SIZE]u8,
	uses: remote.Client_Uses,
}

// The disk grant table of one principal. The zero table is empty, and its
// global setting is to persist.
Grant_Table :: struct {
	rows:              [ROW_CAPACITY]Grant_Row,
	count:             int,
	forget_by_default: bool, // The global setting: false, each row persists unless its exception says Forget.
	// The client keys of `remote` and `remote_display` that the principal
	// allowed, in the order of the allows, each with its set of uses. Never
	// 32 zero bytes, never one key two times, never an invalid set of uses.
	// They follow the global setting: no key has an exception of its own.
	client_keys:         [CLIENT_KEY_CAPACITY]Client_Key_Row,
	client_key_count:    int,
	// Machine grants in principal 0's disk grant table only: each row maps a
	// named principal's 256-bit identifier to its Machine_Scopes (Principals,
	// System). Always persisted regardless of forget_by_default.
	machine_grants:      [MACHINE_GRANT_CAPACITY]Machine_Grant_Row,
	machine_grant_count: int,
	// Principal Device_Grant bindings persisted under the same keyed tag:
	// PCI identity/location -> module BLAKE3 hash and firmware blob hashes.
	device_grants:       rd.Device_Grant_Table,
}

row_nickname :: proc "contextless" (row: ^Grant_Row) -> string {
	return string(row.nickname[:row.nickname_length])
}

// table_find gives the row of a nickname, or nil.
table_find :: proc "contextless" (table: ^Grant_Table, nickname: string) -> ^Grant_Row {
	for &row in table.rows[:table.count] {
		if row_nickname(&row) == nickname {
			return &row
		}
	}
	return nil
}

// Why a start, or a change of a table, is refused.
Table_Problem :: enum u8 {
	None,
	No_File, // The nickname has no row, and the command names no hash.
	Other_File, // The row of the nickname names another file than the command.
	Absent, // The nickname has no row.
	Full, // The table has ROW_CAPACITY rows.
	Not_Held, // The row does not hold the grant.
	Same_File, // The nickname names this file already.
	Zero_Hash, // The hash is 32 zero bytes.
	Zero_Key, // The client key is 32 zero bytes.
	Bad_Uses, // The client key uses are empty, unknown, or Input without View.
	Start_Policy_Row, // The row holds the grant Start_Policy, which takes no other grant.
	Holds_Store, // The row holds the grant store: a start policy holds the grant Start_Policy and nothing else.
	Zero_Identifier, // The principal identifier is 32 zero bytes.
	Bad_Machine_Scopes, // The machine scopes word is empty or names an unknown scope bit.
	Last_System_Grant, // Removing this row or scope would remove the last System holder on the machine.
}

// start_file decides which file a start of a nickname runs, and with which
// grants. asked is the hash of the command, or 32 zero bytes for the hash of
// the row. Two hashes never share a nickname: a row with another hash
// refuses the start. A nickname with no row runs the hash asked, with no
// grant.
start_file :: proc "contextless" (table: ^Grant_Table, nickname: string, asked: [HASH_SIZE]u8) -> (hash: [HASH_SIZE]u8, grants: Disk_Grants, problem: Table_Problem) {
	row := table_find(table, nickname)
	if row == nil {
		if asked == {} {
			return {}, {}, .No_File
		}
		return asked, {}, .None
	}
	if asked != {} && asked != row.hash {
		return row.hash, {}, .Other_File
	}
	return row.hash, row.grants, .None
}

// table_allow gives a grant to the file that a nickname names: hash is the
// hash of its row, or with no row the hash of the module that runs. A new
// row starts with the global setting.
table_allow :: proc "contextless" (table: ^Grant_Table, nickname: string, hash: [HASH_SIZE]u8, grant: Disk_Grant) -> Table_Problem {
	// The start policy holds its one start grant and nothing else, and only
	// table_start_policy_choose gives it.
	if grant == .Start_Policy {
		return .Start_Policy_Row
	}
	if hash == {} {
		return .Zero_Hash
	}
	row := table_find(table, nickname)
	if row == nil {
		if table.count == ROW_CAPACITY {
			return .Full
		}
		row = &table.rows[table.count]
		row^ = {hash = hash}
		row.nickname_length = copy(row.nickname[:], nickname)
		table.count += 1
	} else if row.hash != hash {
		return .Other_File
	} else if .Start_Policy in row.grants {
		return .Start_Policy_Row
	}
	row.grants += {grant}
	return .None
}

// table_start_policy_row gives the row that holds the grant Start_Policy,
// or nil.
table_start_policy_row :: proc "contextless" (table: ^Grant_Table) -> ^Grant_Row {
	for &row in table.rows[:clamp(table.count, 0, ROW_CAPACITY)] {
		if .Start_Policy in row.grants {
			return &row
		}
	}
	return nil
}

// table_start_policy_choose makes the file of a nickname the start policy
// of the next start: hash is the hash of the command, or 32 zero bytes for
// the hash of the row. A nickname with no row takes the hash of the
// command in a new row. The row before loses the grant, and keeps its row:
// it still binds its nickname to its file. A refusal changes nothing.
table_start_policy_choose :: proc "contextless" (table: ^Grant_Table, nickname: string, hash: [HASH_SIZE]u8) -> Table_Problem {
	row := table_find(table, nickname)
	if row == nil {
		if hash == {} {
			return .No_File
		}
		if table.count >= ROW_CAPACITY {
			return .Full
		}
	} else {
		if hash != {} && hash != row.hash {
			return .Other_File
		}
		if .Store in row.grants {
			return .Holds_Store
		}
	}
	if before := table_start_policy_row(table); before != nil {
		before.grants -= {.Start_Policy}
	}
	if row == nil {
		row = &table.rows[table.count]
		row^ = {hash = hash}
		row.nickname_length = copy(row.nickname[:], nickname)
		table.count += 1
	}
	row.grants += {.Start_Policy}
	// The choice is read at the next start only: a row that lasts until
	// the machine stops would never be read.
	row.persistence = .Persist
	return .None
}

// table_start_policy_end ends the choice: the next start runs the default
// start policy. The row stays. Absent: no row holds the grant.
table_start_policy_end :: proc "contextless" (table: ^Grant_Table) -> Table_Problem {
	row := table_start_policy_row(table)
	if row == nil {
		return .Absent
	}
	row.grants -= {.Start_Policy}
	return .None
}

// table_holds_a_start_policy says if a table holds the grant Start_Policy
// in a row: the root service refuses such a table of a named principal, as
// only principal 0 chooses the start policy of the machine.
table_holds_a_start_policy :: proc "contextless" (table: ^Grant_Table) -> bool {
	return table_start_policy_row(table) != nil
}

// table_disallow takes a grant from the file of a nickname. The row stays:
// it still binds the nickname to its file.
table_disallow :: proc "contextless" (table: ^Grant_Table, nickname: string, grant: Disk_Grant) -> Table_Problem {
	row := table_find(table, nickname)
	if row == nil {
		return .Absent
	}
	if grant not_in row.grants {
		return .Not_Held
	}
	row.grants -= {grant}
	return .None
}

// table_move points a nickname to another file. Its grants and its
// persistence stay with the nickname, and so does its store, whose name is
// the nickname.
table_move :: proc "contextless" (table: ^Grant_Table, nickname: string, hash: [HASH_SIZE]u8) -> Table_Problem {
	if hash == {} {
		return .Zero_Hash
	}
	row := table_find(table, nickname)
	if row == nil {
		return .Absent
	}
	if row.hash == hash {
		return .Same_File
	}
	// The hash of the chosen start policy changes only by a new choice:
	// the choice names one file, and principal 0 chose that file.
	if .Start_Policy in row.grants {
		return .Start_Policy_Row
	}
	row.hash = hash
	return .None
}

// table_persistence_set changes the setting of persistence: of the row of
// a nickname, or with an empty nickname the global setting, which takes
// Persist or Forget only. The row stays: it still binds the nickname to its
// file.
table_persistence_set :: proc "contextless" (table: ^Grant_Table, nickname: string, persistence: Persistence) -> Table_Problem {
	if nickname == "" {
		switch persistence {
		case .Persist:
			table.forget_by_default = false
		case .Forget:
			table.forget_by_default = true
		case .Global:
			return .Not_Held
		}
		return .None
	}
	row := table_find(table, nickname)
	if row == nil {
		return .Absent
	}
	// The choice is read at the next start only: it always persists.
	if .Start_Policy in row.grants {
		return .Start_Policy_Row
	}
	row.persistence = persistence
	return .None
}

// table_client_key_find gives the place of a client key in the table, or -1.
table_client_key_find :: proc "contextless" (table: ^Grant_Table, key: [CLIENT_KEY_SIZE]u8) -> int {
	for place in 0 ..< clamp(table.client_key_count, 0, CLIENT_KEY_CAPACITY) {
		if table.client_keys[place].key == key {
			return place
		}
	}
	return -1
}

// table_client_key_add records a client key and its uses that the principal
// allowed. If the table already holds the key, the new uses are merged into
// its row. Invalid uses (empty, unknown bits, or Input without View) are
// refused without changing the table.
table_client_key_add :: proc "contextless" (table: ^Grant_Table, key: [CLIENT_KEY_SIZE]u8, uses: remote.Client_Uses = {.Calls}) -> Table_Problem {
	if key == {} {
		return .Zero_Key
	}
	valid_uses, uses_ok := remote.client_uses_of_word(remote.client_uses_word(uses))
	if !uses_ok {
		return .Bad_Uses
	}
	if place := table_client_key_find(table, key); place >= 0 {
		table.client_keys[place].uses += valid_uses
		return .None
	}
	if table.client_key_count >= CLIENT_KEY_CAPACITY {
		return .Full
	}
	table.client_keys[table.client_key_count] = {key = key, uses = valid_uses}
	table.client_key_count += 1
	return .None
}

// table_client_key_remove takes a client key and its uses out of the table.
// The keys after it move one place down, so the keys keep the order of the
// allows, and the vacated slot is zeroed whole.
table_client_key_remove :: proc "contextless" (table: ^Grant_Table, key: [CLIENT_KEY_SIZE]u8) -> Table_Problem {
	place := table_client_key_find(table, key)
	if place < 0 {
		return .Absent
	}
	count := clamp(table.client_key_count, 0, CLIENT_KEY_CAPACITY)
	for index in place ..< count - 1 {
		table.client_keys[index] = table.client_keys[index + 1]
	}
	table.client_keys[count - 1] = {}
	table.client_key_count = count - 1
	return .None
}

// table_persisted_client_keys counts the client keys that table_encode
// writes: each one, unless the global setting is to forget.
table_persisted_client_keys :: proc "contextless" (table: ^Grant_Table) -> int {
	if table.forget_by_default {
		return 0
	}
	return clamp(table.client_key_count, 0, CLIENT_KEY_CAPACITY)
}

// table_persisted_rows counts the rows that table_encode writes.
table_persisted_rows :: proc "contextless" (table: ^Grant_Table) -> int {
	count := 0
	for &row in table.rows[:clamp(table.count, 0, ROW_CAPACITY)] {
		if row_persists(table, &row) {
			count += 1
		}
	}
	return count
}

// The text over which the machine key gives the key of the tag of the
// table of principal 0. A key for another use takes another text, so the
// key of the tag reveals nothing of the machine key or of that other key.
TABLE_KEY_TEXT :: "modus disk grant table"

// The text over which the unlock key of a named principal gives the key of
// the tag of its table. It differs from TABLE_KEY_TEXT, so no key of a
// named principal is the key of the table of the machine, even from equal
// secret bytes.
PRINCIPAL_TABLE_KEY_TEXT :: "modus disk grant table of a named principal"

// table_key_derive gives keyed BLAKE2b of a secret key over a text.
@(private)
table_key_derive :: proc "contextless" (secret: ^[KEY_SIZE]u8, text: string) -> (key: [KEY_SIZE]u8) {
	context_of_the_hash: blake2.Blake2b_Context
	configuration := blake2.Blake2_Config {
		size = KEY_SIZE,
		key  = secret^[:],
	}
	blake2.init(&context_of_the_hash, &configuration)
	blake2.update(&context_of_the_hash, transmute([]u8)text)
	blake2.final(&context_of_the_hash, key[:])
	return key
}

// table_key_of_machine_key gives the key of the tag of the disk grant table
// of principal 0: keyed BLAKE2b of the machine key over TABLE_KEY_TEXT. The
// process `unlock` computes it, and gives only this key to the root service
// (docs/PRINCIPALS.md, "Principal 0 and its machine passphrase").
table_key_of_machine_key :: proc "contextless" (machine_key: ^[KEY_SIZE]u8) -> (key: [KEY_SIZE]u8) {
	return table_key_derive(machine_key, TABLE_KEY_TEXT)
}

// table_key_of_principal_key gives the key of the tag of the disk grant
// table of a named principal: keyed BLAKE2b of its secret unlock key
// (X25519) over PRINCIPAL_TABLE_KEY_TEXT. The process `unlock` computes it
// when the passphrase opens the seal, and gives only this key to the root
// service (docs/PRINCIPALS.md, "The disk grant table of a named
// principal"). Each principal has its own unlock key, so a table of one
// principal does not verify in the store of another.
table_key_of_principal_key :: proc "contextless" (unlock_key: ^[KEY_SIZE]u8) -> (key: [KEY_SIZE]u8) {
	return table_key_derive(unlock_key, PRINCIPAL_TABLE_KEY_TEXT)
}

// What the root service does with the answer of the read of a persisted
// table: the result of `table_read_decision`.
Read_Decision :: enum u8 {
	Take, // The table verifies: it becomes the table of the principal.
	Write_Over, // Write the table in memory there: no table, or a table that no key of a record signed.
	Keep, // Refuse the table and keep it: no grant, no write over it, and no change until a table that verifies is there.
}

// table_read_decision decides what a read gives. absent: the store has no
// table. key_new: the key is the key of a passphrase set now, on a machine
// with no record, so no key of a record signed the table on the disk. A
// table that does not verify under a key that opened a record can be a
// good table of another key, or a table that a byte changed: a write over
// it would lose its grants with no sign, so it is kept.
table_read_decision :: proc "contextless" (absent: bool, problem: Table_File_Problem, key_new: bool) -> Read_Decision {
	if absent {
		return .Write_Over
	}
	if problem == .None {
		return .Take
	}
	return key_new ? Read_Decision.Write_Over : Read_Decision.Keep
}

// row_persists says if a row is kept across a restart: its exception, else
// the global setting.
row_persists :: proc "contextless" (table: ^Grant_Table, row: ^Grant_Row) -> bool {
	switch row.persistence {
	case .Persist:
		return true
	case .Forget:
		return false
	case .Global:
	}
	return !table.forget_by_default
}

// The persisted table: the object that the root service keeps in a store
// of the principal. Each number is little-endian.
// The table starts with the row Disk_Grant_Table of format_header
// ("DISKGRNT" and the version). A table of another version is refused.
KEY_SIZE :: 32 // The bytes of the key of the tag.
TAG_SIZE :: 32 // The bytes of the tag: keyed BLAKE2b with an output of 32 bytes.
TABLE_OFFSET_COUNT :: 12 // u8: the rows that follow, ROW_CAPACITY at most.
TABLE_OFFSET_SETTING :: 13 // u8: 1 when the global setting is to forget, else 0.
TABLE_OFFSET_CLIENT_KEY_COUNT :: 14 // u8: the client key rows after the disk grant rows, CLIENT_KEY_CAPACITY at most.
TABLE_OFFSET_MACHINE_GRANT_COUNT :: 15 // u8: the machine grant rows after the client keys, MACHINE_GRANT_CAPACITY at most (principal 0 only).
TABLE_OFFSET_DEVICE_GRANT_COUNT :: 16 // u8: the principal Device_Grant rows after the machine grants, rd.DEVICE_GRANT_CAPACITY at most.
TABLE_HEADER_SIZE :: 20 // Bytes 17..19 reserved, must be zero.
// A row: the length of the nickname (u8), the nickname with zero bytes
// after it (NAME_LIMIT bytes), the hash, the grants (u8), the persistence
// (u8), two zero bytes.
ROW_OFFSET_LENGTH :: 0
ROW_OFFSET_NICKNAME :: 1
ROW_OFFSET_HASH :: ROW_OFFSET_NICKNAME + NAME_LIMIT // 24.
ROW_OFFSET_GRANTS :: ROW_OFFSET_HASH + HASH_SIZE // 56.
ROW_OFFSET_PERSISTENCE :: ROW_OFFSET_GRANTS + 1 // 57.
ROW_SIZE :: 60
// Each persisted client key row: 32 bytes of Ed25519 public key followed by
// an 8-byte little-endian Client_Uses word (Calls, View, Input).
CLIENT_KEY_ROW_OFFSET_KEY :: 0
CLIENT_KEY_ROW_OFFSET_USES :: CLIENT_KEY_SIZE // 32.
CLIENT_KEY_ROW_SIZE :: CLIENT_KEY_SIZE + 8 // 40.
#assert(CLIENT_KEY_ROW_SIZE == 40)
// The client key rows follow the disk grant rows: CLIENT_KEY_ROW_SIZE bytes each.
TABLE_OFFSET_CLIENT_KEYS :: TABLE_HEADER_SIZE + ROW_CAPACITY * ROW_SIZE // 976.
// The machine grant rows follow the client key rows: MACHINE_GRANT_ROW_SIZE bytes each.
TABLE_OFFSET_MACHINE_GRANTS :: TABLE_OFFSET_CLIENT_KEYS + CLIENT_KEY_CAPACITY * CLIENT_KEY_ROW_SIZE // 1300.
// The principal Device_Grant rows follow the machine grants: rd.DEVICE_GRANT_ENCODED_SIZE bytes each.
TABLE_OFFSET_DEVICE_GRANTS :: TABLE_OFFSET_MACHINE_GRANTS + MACHINE_GRANT_CAPACITY * MACHINE_GRANT_ROW_SIZE // 1940.
// The tag covers each byte before it. The rows after each count are zero bytes:
// the table always has this size.
TABLE_OFFSET_TAG :: TABLE_OFFSET_DEVICE_GRANTS + rd.DEVICE_GRANT_CAPACITY * rd.DEVICE_GRANT_ENCODED_SIZE // 5012.
TABLE_SIZE :: TABLE_OFFSET_TAG + TAG_SIZE // 5044.
#assert(TABLE_SIZE == 5044)
// The bytes of tables of formats 1 to 5. This system does not read them; the
// sizes name them as an older format in the log.
OLDER_FORMAT_TABLE_SIZE :: 1008
OLDER_FORMAT_2_TABLE_SIZE :: 1136
OLDER_FORMAT_3_TABLE_SIZE :: 1168
OLDER_FORMAT_4_TABLE_SIZE :: 2288
OLDER_FORMAT_5_TABLE_SIZE :: 1968
#assert(OLDER_FORMAT_TABLE_SIZE != TABLE_SIZE && OLDER_FORMAT_2_TABLE_SIZE != TABLE_SIZE && OLDER_FORMAT_3_TABLE_SIZE != TABLE_SIZE && OLDER_FORMAT_4_TABLE_SIZE != TABLE_SIZE && OLDER_FORMAT_5_TABLE_SIZE != TABLE_SIZE)
// The counts fit in one byte of the header.
#assert(CLIENT_KEY_CAPACITY <= 255)
#assert(MACHINE_GRANT_CAPACITY <= 255)
#assert(rd.DEVICE_GRANT_CAPACITY <= 255)
#assert(ROW_OFFSET_PERSISTENCE + 1 <= ROW_SIZE)

// Why `table_decode` refused a table. The sentence of each one is in
// `table_problem_sentences`.
Table_File_Problem :: enum u8 {
	None,
	Wrong_Size, // Not TABLE_SIZE bytes, nor the size of an older format.
	Older_Format, // The size of a table of an older format, which this system does not read.
	Not_Authentic, // The tag does not verify under the key: another key, or a changed byte.
	Wrong_Magic,
	Wrong_Format,
	Too_Many_Rows, // A count over ROW_CAPACITY.
	Bad_Setting, // A global setting other than 0 or 1.
	Bad_Row, // A nickname that a grant cannot name, a hash of zero bytes, an unknown grant or persistence, the grant Start_Policy with another grant, or a byte that must be zero.
	Two_Rows, // Two rows with one nickname.
	Two_Start_Policies, // Two rows hold the grant Start_Policy.
	// The table of a named principal holds the grant Start_Policy, which
	// only principal 0 gives: table_principal_problem, after the decode.
	Start_Policy_Of_A_Named_Principal,
	Bytes_After_Rows, // A byte after the last row is not zero.
	Bad_Client_Keys, // More than CLIENT_KEY_CAPACITY client keys, a key of zero bytes, one key two times, or a byte after the last key that is not zero.
	Bad_Machine_Grants, // More than MACHINE_GRANT_CAPACITY machine grants, a zero identifier, duplicate identifier, bad scope bits, or non-zero trailing bytes.
	Machine_Grant_Of_A_Named_Principal, // The table of a named principal holds a machine grant row, which only principal 0 holds.
	Bad_Device_Grants, // More than DEVICE_GRANT_CAPACITY device grants, invalid PCI/hash/firmware/flags fields, duplicate binding, or non-zero trailing bytes.
}

// The sentence of each problem of a persisted table, for the log.
@(rodata)
table_problem_sentences := [Table_File_Problem]string {
	.None                               = "",
	.Wrong_Size                         = "the table does not have 5044 bytes",
	.Older_Format                       = "the table has the size of a format of an older system (1008, 1136, 1168, 1968 or 2288 bytes), which this system does not read; no version of it can be restored to verify",
	.Not_Authentic                      = "its tag does not verify under the key of the principal: another key wrote it, or a byte changed",
	.Wrong_Magic                        = "the table does not start with DISKGRNT",
	.Wrong_Format                       = "the table has another format number",
	.Too_Many_Rows                      = "the table counts more than 16 rows",
	.Bad_Setting                        = "the global setting of the table is not 0 or 1",
	.Bad_Row                            = "a row has a nickname that no grant names, a hash of zero bytes, an unknown grant or persistence, the grant start_policy with another grant, or a byte that must be zero",
	.Two_Rows                           = "two rows have one nickname",
	.Two_Start_Policies                 = "two rows hold the grant start_policy",
	.Start_Policy_Of_A_Named_Principal  = "the table of a named principal holds the grant start_policy, which only principal 0 gives",
	.Bytes_After_Rows                   = "the table has bytes that are not zero after its last row",
	.Bad_Client_Keys                    = "the client keys of remote in the table are more than 8, or one is zero bytes, or one comes two times, or its uses are refused, or a byte after the last key is not zero",
	.Bad_Machine_Grants                 = "the machine grants exceed 16 rows, have a zero or repeated identifier, or unknown scopes",
	.Machine_Grant_Of_A_Named_Principal = "the table of a named principal holds a machine grant row, which only principal 0 holds",
	.Bad_Device_Grants                  = "the device grants exceed 16 rows, have an invalid binding or hash, or trailing bytes",
}

// table_principal_problem checks a table that its tag verified against its
// principal: the table of a named principal holds no start policy and no
// machine grant row, as only principal 0 holds them.
table_principal_problem :: proc "contextless" (table: ^Grant_Table, of_principal_0: bool) -> Table_File_Problem {
	if !of_principal_0 && table_holds_a_start_policy(table) {
		return .Start_Policy_Of_A_Named_Principal
	}
	if !of_principal_0 && table_holds_machine_grants(table) {
		return .Machine_Grant_Of_A_Named_Principal
	}
	return .None
}

// table_problem_is_format says if a refusal is a format that this system
// does not read: a restored version of the table has that format too.
table_problem_is_format :: proc "contextless" (problem: Table_File_Problem) -> bool {
	return problem == .Older_Format || problem == .Wrong_Format
}

// table_tag gives the keyed BLAKE2b of the bytes before the tag.
table_tag :: proc "contextless" (key: ^[KEY_SIZE]u8, bytes: ^[TABLE_SIZE]u8) -> (tag: [TAG_SIZE]u8) {
	context_of_the_hash: blake2.Blake2b_Context
	configuration := blake2.Blake2_Config {
		size = TAG_SIZE,
		key  = key^[:],
	}
	blake2.init(&context_of_the_hash, &configuration)
	blake2.update(&context_of_the_hash, bytes^[:TABLE_OFFSET_TAG])
	blake2.final(&context_of_the_hash, tag[:])
	return tag
}

// tags_equal compares two tags in a time that does not depend on the first
// byte that differs.
@(private)
tags_equal :: proc "contextless" (first, second: [TAG_SIZE]u8) -> bool {
	difference: u8
	for index in 0 ..< TAG_SIZE {
		difference |= first[index] ~ second[index]
	}
	return difference == 0
}


// table_encode writes the persisted table, then its tag under the key.
table_encode :: proc "contextless" (table: ^Grant_Table, key: ^[KEY_SIZE]u8, out: ^[TABLE_SIZE]u8) {
	table_body_encode(table, out)
	table_tag_put(key, out)
}

// table_tag_put writes the tag of the bytes before it under the key.
table_tag_put :: proc "contextless" (key: ^[KEY_SIZE]u8, out: ^[TABLE_SIZE]u8) {
	tag := table_tag(key, out)
	copy(out^[TABLE_OFFSET_TAG:][:TAG_SIZE], tag[:])
}

// table_body_encode writes the persisted table with a tag of zero bytes:
// the global setting, then each row that persists (row_persists), then the
// client keys of remote unless the global setting is to forget. A row or a
// key that lasts until the machine stops is not written. The root service
// writes it; the principals service, which holds the key, adds the tag.
table_body_encode :: proc "contextless" (table: ^Grant_Table, out: ^[TABLE_SIZE]u8) {
	out^ = {}
	format_header.header_write(out^[:], .Disk_Grant_Table)
	out^[TABLE_OFFSET_SETTING] = table.forget_by_default ? 1 : 0
	count := 0
	for &row in table.rows[:clamp(table.count, 0, ROW_CAPACITY)] {
		if !row_persists(table, &row) {
			continue
		}
		place := out^[TABLE_HEADER_SIZE + count * ROW_SIZE:][:ROW_SIZE]
		length := clamp(row.nickname_length, 0, NAME_LIMIT)
		place[ROW_OFFSET_LENGTH] = u8(length)
		copy(place[ROW_OFFSET_NICKNAME:][:length], row.nickname[:length])
		copy(place[ROW_OFFSET_HASH:][:HASH_SIZE], row.hash[:])
		place[ROW_OFFSET_GRANTS] = transmute(u8)row.grants
		place[ROW_OFFSET_PERSISTENCE] = u8(row.persistence)
		count += 1
	}
	out^[TABLE_OFFSET_COUNT] = u8(count)
	client_key_count := table_persisted_client_keys(table)
	for place in 0 ..< client_key_count {
		row_place := out^[TABLE_OFFSET_CLIENT_KEYS + place * CLIENT_KEY_ROW_SIZE:][:CLIENT_KEY_ROW_SIZE]
		copy(row_place[CLIENT_KEY_ROW_OFFSET_KEY:][:CLIENT_KEY_SIZE], table.client_keys[place].key[:])
		byte_order.write_u64_little_endian(row_place[CLIENT_KEY_ROW_OFFSET_USES:], 0, remote.client_uses_word(table.client_keys[place].uses))
	}
	out^[TABLE_OFFSET_CLIENT_KEY_COUNT] = u8(client_key_count)
	machine_grant_count := clamp(table.machine_grant_count, 0, MACHINE_GRANT_CAPACITY)
	for place in 0 ..< machine_grant_count {
		row_place := out^[TABLE_OFFSET_MACHINE_GRANTS + place * MACHINE_GRANT_ROW_SIZE:][:MACHINE_GRANT_ROW_SIZE]
		copy(row_place[MACHINE_GRANT_ROW_OFFSET_IDENTIFIER:][:MACHINE_GRANT_IDENTIFIER_SIZE], table.machine_grants[place].principal_identifier[:])
		row_place[MACHINE_GRANT_ROW_OFFSET_SCOPES] = transmute(u8)table.machine_grants[place].scopes
	}
	out^[TABLE_OFFSET_MACHINE_GRANT_COUNT] = u8(machine_grant_count)
	device_grant_count := 0
	if !table.forget_by_default {
		device_grant_count = clamp(int(table.device_grants.count), 0, rd.DEVICE_GRANT_CAPACITY)
		for place in 0 ..< device_grant_count {
			row_place := out^[TABLE_OFFSET_DEVICE_GRANTS + place * rd.DEVICE_GRANT_ENCODED_SIZE:][:rd.DEVICE_GRANT_ENCODED_SIZE]
			_ = rd.device_grant_encode(&table.device_grants.grants[place], row_place)
		}
	}
	out^[TABLE_OFFSET_DEVICE_GRANT_COUNT] = u8(device_grant_count)
}

// table_decode reads a persisted table that a store gave. It copies the
// bytes once and checks the copy: the store is data from the disk. The tag
// is checked first, so no field of a table that the key did not write is
// read.
table_decode :: proc "contextless" (bytes: []u8, key: ^[KEY_SIZE]u8) -> (table: Grant_Table, problem: Table_File_Problem) {
	kept: [TABLE_SIZE]u8
	return table_decode_kept(bytes, key, &kept)
}

// table_decode_kept is table_decode that gives its one copy of the bytes
// in kept, the bytes that it verified and decoded. A caller that passes the
// table on passes kept, never the bytes of the store again: the store can
// change them after the check. kept is zero bytes unless the tag verified.
table_decode_kept :: proc "contextless" (bytes: []u8, key: ^[KEY_SIZE]u8, kept: ^[TABLE_SIZE]u8) -> (table: Grant_Table, problem: Table_File_Problem) {
	kept^ = {}
	if len(bytes) == OLDER_FORMAT_TABLE_SIZE || len(bytes) == OLDER_FORMAT_2_TABLE_SIZE || len(bytes) == OLDER_FORMAT_3_TABLE_SIZE || len(bytes) == OLDER_FORMAT_4_TABLE_SIZE || len(bytes) == OLDER_FORMAT_5_TABLE_SIZE {
		return {}, .Older_Format
	}
	if len(bytes) != TABLE_SIZE {
		return {}, .Wrong_Size
	}
	copy(kept[:], bytes)
	stored: [TAG_SIZE]u8
	copy(stored[:], kept[TABLE_OFFSET_TAG:][:TAG_SIZE])
	if !tags_equal(table_tag(key, kept), stored) {
		kept^ = {}
		return {}, .Not_Authentic
	}
	return table_body_decode(kept)
}

// table_body_decode reads the fields of a persisted table, before its tag,
// which it does not read: the caller verified the tag, or it holds no key
// and reads a table that another process verified. The root service reads
// each table that the principals service gives with it, so a table that the
// disk could not give gives no row. The caller copied the bytes once.
table_body_decode :: proc "contextless" (kept: ^[TABLE_SIZE]u8) -> (table: Grant_Table, problem: Table_File_Problem) {
	switch format_header.header_read(kept[:], .Disk_Grant_Table).refusal {
	case .Accepted:
	case .Truncated, .Other_Magic:
		return {}, .Wrong_Magic
	case .Other_Version:
		return {}, .Wrong_Format
	}
	count := int(kept[TABLE_OFFSET_COUNT])
	if count > ROW_CAPACITY {
		return {}, .Too_Many_Rows
	}
	setting := kept[TABLE_OFFSET_SETTING]
	if setting > 1 {
		return {}, .Bad_Setting
	}
	for reserved_byte in kept[TABLE_OFFSET_DEVICE_GRANT_COUNT + 1:TABLE_HEADER_SIZE] {
		if reserved_byte != 0 {
			return {}, .Bad_Device_Grants
		}
	}
	table.forget_by_default = setting == 1
	for index in 0 ..< count {
		place := kept[TABLE_HEADER_SIZE + index * ROW_SIZE:][:ROW_SIZE]
		length := int(place[ROW_OFFSET_LENGTH])
		if length > NAME_LIMIT {
			return {}, .Bad_Row
		}
		nickname := string(place[ROW_OFFSET_NICKNAME:][:length])
		if problem_of_the_name, _ := nickname_grant_problem(nickname); problem_of_the_name != .None {
			return {}, .Bad_Row
		}
		for after in place[ROW_OFFSET_NICKNAME + length:ROW_OFFSET_HASH] {
			if after != 0 {
				return {}, .Bad_Row
			}
		}
		for after in place[ROW_OFFSET_PERSISTENCE + 1:] {
			if after != 0 {
				return {}, .Bad_Row
			}
		}
		grants := place[ROW_OFFSET_GRANTS]
		known_grants := transmute(u8)Disk_Grants{.Store, .Start_Policy}
		persistence, persistence_known := enum_word.member_of_word(Persistence, u64(place[ROW_OFFSET_PERSISTENCE]))
		if grants & ~known_grants != 0 || !persistence_known {
			return {}, .Bad_Row
		}
		// A start policy holds its one start grant and nothing else.
		start_policy_grant := transmute(u8)Disk_Grants{.Start_Policy}
		if grants & start_policy_grant != 0 && grants != start_policy_grant {
			return {}, .Bad_Row
		}
		if grants == start_policy_grant && table_start_policy_row(&table) != nil {
			return {}, .Two_Start_Policies
		}
		row := &table.rows[index]
		copy(row.hash[:], place[ROW_OFFSET_HASH:][:HASH_SIZE])
		if row.hash == {} {
			return {}, .Bad_Row
		}
		if table_find(&table, nickname) != nil {
			return {}, .Two_Rows
		}
		row.nickname_length = copy(row.nickname[:], nickname)
		row.grants = transmute(Disk_Grants)grants
		row.persistence = persistence
		table.count = index + 1
	}
	for after in kept[TABLE_HEADER_SIZE + count * ROW_SIZE:TABLE_OFFSET_CLIENT_KEYS] {
		if after != 0 {
			return {}, .Bytes_After_Rows
		}
	}
	client_key_count := int(kept[TABLE_OFFSET_CLIENT_KEY_COUNT])
	if client_key_count > CLIENT_KEY_CAPACITY {
		return {}, .Bad_Client_Keys
	}
	for place in 0 ..< client_key_count {
		row_place := kept[TABLE_OFFSET_CLIENT_KEYS + place * CLIENT_KEY_ROW_SIZE:][:CLIENT_KEY_ROW_SIZE]
		client_key: [CLIENT_KEY_SIZE]u8
		copy(client_key[:], row_place[CLIENT_KEY_ROW_OFFSET_KEY:][:CLIENT_KEY_SIZE])
		uses_word := byte_order.read_u64_little_endian(row_place[CLIENT_KEY_ROW_OFFSET_USES:], 0)
		uses, uses_ok := remote.client_uses_of_word(uses_word)
		if client_key == ([CLIENT_KEY_SIZE]u8{}) || !uses_ok || table_client_key_find(&table, client_key) >= 0 {
			return {}, .Bad_Client_Keys
		}
		table.client_keys[place] = {key = client_key, uses = uses}
		table.client_key_count = place + 1
	}
	for after in kept[TABLE_OFFSET_CLIENT_KEYS + client_key_count * CLIENT_KEY_ROW_SIZE:TABLE_OFFSET_MACHINE_GRANTS] {
		if after != 0 {
			return {}, .Bad_Client_Keys
		}
	}
	machine_grant_count := int(kept[TABLE_OFFSET_MACHINE_GRANT_COUNT])
	if machine_grant_count > MACHINE_GRANT_CAPACITY {
		return {}, .Bad_Machine_Grants
	}
	for place in 0 ..< machine_grant_count {
		row_place := kept[TABLE_OFFSET_MACHINE_GRANTS + place * MACHINE_GRANT_ROW_SIZE:][:MACHINE_GRANT_ROW_SIZE]
		identifier: [MACHINE_GRANT_IDENTIFIER_SIZE]u8
		copy(identifier[:], row_place[MACHINE_GRANT_ROW_OFFSET_IDENTIFIER:][:MACHINE_GRANT_IDENTIFIER_SIZE])
		scopes, scopes_ok := machine_scopes_from_word(u64(row_place[MACHINE_GRANT_ROW_OFFSET_SCOPES]))
		if identifier == ([MACHINE_GRANT_IDENTIFIER_SIZE]u8{}) || !scopes_ok || table_machine_grant_find(&table, identifier) >= 0 {
			return {}, .Bad_Machine_Grants
		}
		for pad in row_place[MACHINE_GRANT_ROW_OFFSET_SCOPES + 1:] {
			if pad != 0 {
				return {}, .Bad_Machine_Grants
			}
		}
		table.machine_grants[place] = {principal_identifier = identifier, scopes = scopes}
		table.machine_grant_count = place + 1
	}
	for after in kept[TABLE_OFFSET_MACHINE_GRANTS + machine_grant_count * MACHINE_GRANT_ROW_SIZE:TABLE_OFFSET_DEVICE_GRANTS] {
		if after != 0 {
			return {}, .Bad_Machine_Grants
		}
	}
	device_grant_count := int(kept[TABLE_OFFSET_DEVICE_GRANT_COUNT])
	if device_grant_count > rd.DEVICE_GRANT_CAPACITY {
		return {}, .Bad_Device_Grants
	}
	for place in 0 ..< device_grant_count {
		row_place := kept[TABLE_OFFSET_DEVICE_GRANTS + place * rd.DEVICE_GRANT_ENCODED_SIZE:][:rd.DEVICE_GRANT_ENCODED_SIZE]
		grant, dec_ref := rd.device_grant_decode(row_place)
		if dec_ref != .None {
			return {}, .Bad_Device_Grants
		}
		if _, add_ref := rd.device_grant_table_add(&table.device_grants, grant); add_ref != .None {
			return {}, .Bad_Device_Grants
		}
	}
	for after in kept[TABLE_OFFSET_DEVICE_GRANTS + device_grant_count * rd.DEVICE_GRANT_ENCODED_SIZE:TABLE_OFFSET_TAG] {
		if after != 0 {
			return {}, .Bad_Device_Grants
		}
	}
	return table, .None
}
