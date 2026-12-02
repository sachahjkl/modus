package root

// The choice of a start policy from the disk by principal 0
// (src/md/features/start_policy.md, "A start policy from the disk").
//
// The choice is one row of the disk grant table of principal 0, with the
// disk grant Start_Policy (modus:disk_process). Principal 0 makes it
// with the command Start_Policy_Choice; it takes effect at the next start.
// At that start this service reads it before any start policy runs: it
// starts `unlock` with no window, which has the TPM release the machine
// key, then reads the table (the read of the choice before the start
// policy). It then loads the
// module file of the row from the store module_files, checks its hash,
// measures it into PCR 12, and starts it with the grant Start_Policy only.
// Each refusal on that way starts the rescue start policy, with its line.

import module "modus:contract/module"
import op "modus:contract/operation"
import "modus:contract/call_outcome"
import "modus:contract/ring"
import "modus:contract/root_ring"
import "modus:contract/start_list"
import "internal:root/start_policy_rules"
import "modus:disk_process"
import "driver:principals"
import "modus:random"
import "modus:system"
import "modus:contract/value_kinds"

// What the read of the choice waits for, before any start policy runs.
Start_Policy_Choice_Stage :: enum u8 {
	Done, // No read runs: a start policy started, or will start now.
	Machine_Key, // The run of `unlock` with no window, until its stop.
	// That run passed the hang bound and its stop is asked: the read waits
	// for its reap, within a second hang bound.
	Machine_Key_Stopping,
	Table, // The read of the disk grant table of principal 0.
	Load, // The load of the chosen module file from the store (disk_processes.odin).
}

start_policy_choice_stage: Start_Policy_Choice_Stage
start_policy_choice_deadline: u64 = system.WAIT_FOREVER

// The start policy that runs came from the disk: the root service bounds
// the restarts of the names that it asks for.
start_policy_from_disk: bool

// The nickname of the chosen start policy, for the lines after its load.
start_policy_chosen_nickname: [disk_process.NAME_LIMIT]u8
start_policy_chosen_nickname_length: int

// The starts of each name that a start policy from the disk asked for
// (start_policy_rules.restart_check).
start_policy_name_counts: start_policy_rules.Name_Counts

// start_policy_choice_read_begin starts the read of the choice of principal
// 0. A machine with no TPM service or no data disk has no machine key that
// opens with no passphrase: no choice can be kept there, and the start
// policy of the boot image starts at once.
start_policy_choice_read_begin :: proc "contextless" () {
	if tpm_ring == 0 || tpm_process == nil {
		system.log_fact(.Info, Start_Policy_Choice_Unread_No_Tpm{})
		start_policy_choice_end()
		return
	}
	if .Data_Disk not_in machine_parts {
		system.log_fact(.Info, Start_Policy_Choice_Unread_No_Disk{})
		start_policy_choice_end()
		return
	}
	show("the root service reads the choice of principal 0", .Running, .Root)
	if outcome := unlock_start(.Machine_Key_Without_Window, ""); outcome != .Succeeded {
		system.log_fact(.Warning, Start_Policy_Choice_Unread_Unlock_Failed{outcome = outcome})
		start_policy_choice_end()
		return
	}
	system.log_fact(.Info, Unlock_Reads_Machine_Key{})
	start_policy_choice_stage = .Machine_Key
	start_policy_choice_deadline = system.time() + START_POLICY_HANG_BOUND_MILLISECONDS
}

// start_policy_choice_step runs after each reap: the stop of `unlock`, then
// the end of the read of the table, each within the hang bound.
start_policy_choice_step :: proc "contextless" () {
	switch start_policy_choice_stage {
	case .Done, .Load:
		// The load ends in disk_load_end, which calls
		// start_policy_chosen_load_ended.
	case .Machine_Key:
		if unlock_run.stage == .Stopped {
			start_policy_choice_stage = .Table
			start_policy_choice_deadline = system.time() + START_POLICY_HANG_BOUND_MILLISECONDS
			start_policy_choice_table_check()
			return
		}
		if system.time() >= start_policy_choice_deadline {
			system.log_fact(.Warning, Unlock_Machine_Key_Late{bound = START_POLICY_HANG_BOUND_MILLISECONDS})
			if running := find("unlock"); running != nil {
				root_stop_ask(running)
			}
			// The run of the start list starts only once this one is
			// reaped: one `unlock` at a time.
			start_policy_choice_stage = .Machine_Key_Stopping
			start_policy_choice_deadline = system.time() + START_POLICY_HANG_BOUND_MILLISECONDS
		}
	case .Machine_Key_Stopping:
		if unlock_run.stage == .Stopped {
			start_policy_choice_end()
			return
		}
		if system.time() >= start_policy_choice_deadline {
			system.log_fact(.Warning, Unlock_Stop_Late{bound = START_POLICY_HANG_BOUND_MILLISECONDS})
			start_policy_choice_end()
		}
	case .Table:
		start_policy_choice_table_check()
	}
}

// start_policy_choice_table_check ends the read when the table of principal
// 0 is no longer being read.
start_policy_choice_table_check :: proc "contextless" () {
	if persisted_tables[principals.MACHINE].state != .Reading {
		start_policy_choice_end()
		return
	}
	if system.time() >= start_policy_choice_deadline {
		system.log_fact(.Warning, Machine_Table_Read_Late{bound = START_POLICY_HANG_BOUND_MILLISECONDS})
		start_policy_choice_end()
	}
}

// start_policy_choice_wake gives the time at which the loop must run the
// step of the read even with no event.
start_policy_choice_wake :: proc "contextless" () -> u64 {
	switch start_policy_choice_stage {
	case .Machine_Key, .Machine_Key_Stopping, .Table:
		return start_policy_choice_deadline
	case .Done, .Load:
	}
	return system.WAIT_FOREVER
}

// start_policy_choice_end ends the read, and starts the start policy that
// the boot record and the choice ask for. A choice counts only in a table
// that this service read under a machine key that opens with no
// passphrase.
start_policy_choice_end :: proc "contextless" () {
	start_policy_choice_stage = .Done
	start_policy_choice_deadline = system.WAIT_FOREVER
	chosen: ^disk_process.Grant_Row
	switch persisted_tables[principals.MACHINE].state {
	case .Kept:
		if machine_key_without_passphrase {
			chosen = disk_process.table_start_policy_row(&disk_grant_tables[principals.MACHINE])
		}
	case .No_Passphrase:
		// No record of a machine key: no choice was kept.
	case .Awaited, .Record_Unreadable, .Reading, .Unread, .Refused, .Unwritten:
		system.log_fact(.Info, Machine_Table_Unread_Before_Start_Policy{})
	}
	// The plan of principal 0 before the start policy (plan_at_start.odin).
	plan_at_start_begin(chosen)
}

// nickname_reserved_for_a_start_policy says if a nickname cannot name a
// start policy: it runs under its nickname in the table of the processes,
// so a name that a table of this service gives a grant, or that a module of
// the boot image has, would take them.
nickname_reserved_for_a_start_policy :: proc "contextless" (nickname: string) -> bool {
	return name_is_a_system_part(nickname) || start_grant_set_names_the_process(nickname) || len(system.image_find(image, nickname)) != 0
}

// start_policy_chosen_nickname_text gives the nickname of the chosen start
// policy.
start_policy_chosen_nickname_text :: proc "contextless" () -> string {
	return string(start_policy_chosen_nickname[:start_policy_chosen_nickname_length])
}

// start_policy_chosen_load_begin reads the module file of the chosen row
// from the store module_files of principal 0, with the load of a disk
// process: its bounds, the check of the hash and the import scan. Its end
// starts the policy, or the rescue.
start_policy_chosen_load_begin :: proc "contextless" (row: ^disk_process.Grant_Row) {
	nickname := disk_process.row_nickname(row)
	start_policy_chosen_nickname = {}
	start_policy_chosen_nickname_length = copy(start_policy_chosen_nickname[:], nickname)
	// The rules of the choice again: a table restored from an older version,
	// or a boot image that holds a new module of this name, can name what
	// the choice refused.
	if nickname_reserved_for_a_start_policy(nickname) {
		system.log_fact(.Warning, Chosen_Start_Policy_Name_Reserved{nickname = module_name_field(nickname)})
		start_policy_launch(.Rescue)
		return
	}
	if disk_load_running() {
		system.log_fact(.Warning, Chosen_Start_Policy_Load_Busy{nickname = module_name_field(nickname)})
		start_policy_launch(.Rescue)
		return
	}
	load_refusal: [7]u64
	failure, begun := disk_load_begin(nil, 0, nickname, row.hash, principals.MACHINE, true, &load_refusal)
	switch failure {
	case .None:
	case .No_Service:
		system.log_fact(.Warning, Chosen_Start_Policy_No_Service{nickname = module_name_field(nickname)})
		start_policy_launch(.Rescue)
		return
	case .No_Connection:
		system.log_fact(.Warning, Chosen_Start_Policy_No_Connection{outcome = begun, nickname = module_name_field(nickname)})
		start_policy_launch(.Rescue)
		return
	case .Not_Given:
		system.log_fact(.Warning, Chosen_Start_Policy_Not_Mapped{nickname = module_name_field(nickname)})
		start_policy_launch(.Rescue)
		return
	}
	start_policy_choice_stage = .Load
	system.log_fact(.Info, Chosen_Start_Policy_Read{hash = value_kinds.Hash_Field(row.hash), nickname = module_name_field(nickname)})
}

// start_policy_chosen_load_ended is told of the end of the load of the
// chosen start policy: a load that failed, with the line of its cause
// before, starts the rescue.
start_policy_chosen_load_ended :: proc "contextless" (outcome: call_outcome.Call_Outcome) {
	start_policy_choice_stage = .Done
	if outcome == .Succeeded {
		return
	}
	system.log_fact(.Warning, Chosen_Start_Policy_Not_Started{outcome = outcome, nickname = module_name_field(start_policy_chosen_nickname_text())})
	start_policy_launch(.Rescue)
}

// start_policy_chosen_run starts the chosen start policy from the bytes of
// its file, which this service checked. It receives what the start policy
// of the boot image receives, with no list: its root ring, the log, the
// date page, its fresh bytes page and the machine parts page. Its start grant set is
// the grant Start_Policy and nothing else, whatever its row: no store, no
// window, no right of the machine. Its budget comes from the one budget of
// the disk processes, as each module of a disk. It is measured into PCR 12
// before Process_Start.
start_policy_chosen_run :: proc "contextless" (name: string, file: []u8, hash: [disk_process.HASH_SIZE]u8, store_files: []system.Source_File, load_error: ^module.Load_Error) -> call_outcome.Call_Outcome {
	slot: ^Started
	for &item in started {
		if place_is_free(&item) {
			slot = &item
			break
		}
	}
	if slot == nil {
		return .Budget_Or_Capacity_Exhausted
	}
	slot^ = {}
	copy(slot.name[:len(slot.name) - 1], name)
	slot.principal = principals.MACHINE
	slot.from_disk = true
	slot.start_grant_set = {grants = {.Start_Policy}}
	slot.reserved = true
	context_grants: system.Context_Grants
	values: system.Context_Values
	system.grant_put(&context_grants, op.CONTEXT_LOG, {system.context_record().handles[op.CONTEXT_LOG], {.Write}})
	status: call_outcome.Call_Outcome
	slot.requests_memory, slot.requests, status = system.ring_create(receive_handles = true)
	if status != .Succeeded {
		slot^ = {}
		return status
	}
	system.grant_put(&context_grants, system.GRANT_ROOT, {slot.requests_memory, {.Read, .Write}})
	mappings: [8]system.Mapping
	mapping_count := 0
	date_page_give(mappings[:], &mapping_count, &values)
	fresh_bytes_page_give(slot, mappings[:], &mapping_count, &values)
	// The machine parts page and no list: the size of the list is 0.
	if machine_parts_memory != 0 {
		mappings[mapping_count] = {memory = machine_parts_memory, address = start_list.MACHINE_PARTS_PAGE_ADDRESS, first = 0, page_count = 1}
		mapping_count += 1
		system.range_mapped_put(&values, .Start_Policy_Pages)
	}
	disk_processes: system.Handle
	disk_processes, status = disk_processes_budget_get(name, disk_floor_pages(file, name))
	if status == .Succeeded && context_refused(name, &context_grants, &values) {
		status = .Wrong_State
	}
	process: system.Handle
	process_budget: Start_Budget
	if status == .Succeeded {
		words: [64]u8
		// A chosen start policy never runs unmeasured: else PCR 12 would
		// show the rescue alone after a module of the disk ran and failed,
		// and an attestation would not see it. The rescue starts in its
		// place, and is measured, or says why not.
		if !start_policy_measure(hash, {}, system.format(words[:], "(nickname \"", name, "\")")) {
			system.log_fact(.Warning, Chosen_Start_Policy_Unmeasured{nickname = module_name_field(name)})
			status = .Wrong_State
		}
	}
	if status == .Succeeded {
		budget_ok: bool
		if process_budget, budget_ok = disk_budget_of(file, name, disk_processes); !budget_ok {
			status = .Budget_Or_Capacity_Exhausted
		} else {
			source := load_source()
			source.files = store_files
			process, status = system.process_start(file, name, context_grants.grants, random.values_with_seed(&process_generator, values.values), process_budget.amounts, mappings[:mapping_count], nil, source, load_error, disk_processes, ready = &slot.ready)
			if status == .Budget_Or_Capacity_Exhausted {
				budget_refusal_log(name, process_budget.amounts, disk_processes, "the disk processes")
			}
		}
	}
	if status != .Succeeded {
		release(slot)
		return status
	}
	slot.reserved = false
	slot.process = process
	slot.hash = hash
	slot.granted += {.Log}
	session_table_record_slot(slot)
	start_budget_note(slot, process_budget)
	disk_process_page_add(slot)
	start_policy_list = .Chosen
	start_policy_from_disk = true
	// A start policy from the disk holds its own order and no list of
	// this service: no row keeps pages.
	start_list_reserves_end()
	start_policy_name_counts = {}
	start_policy_process = slot
	start_policy_hash = hash
	start_policy_stage = .Running
	start_policy_deadline = system.time() + START_POLICY_HANG_BOUND_MILLISECONDS
	system.log_fact(.Info, Chosen_Start_Policy_Started{started_process = module_name_field(name), hash = value_kinds.Hash_Field(start_policy_hash)})
	return .Succeeded
}

// start_policy_choice_command runs the command Start_Policy_Choice of the
// console of principal 0: the start policy of the next start, or with no
// nickname the end of the choice. values is the completion: an error
// record for a refusal. A refusal changes nothing.
start_policy_choice_command :: proc "contextless" (caller: ^Started, record: ring.Record, values: ^[7]u64) -> call_outcome.Call_Outcome {
	kind := u32(root_ring.Root_Command.Start_Policy_Choice)
	hash := transmute([disk_process.HASH_SIZE]u8)[4]u64{record.values[0], record.values[1], record.values[2], record.values[3]}
	nickname_bytes, nickname_length := disk_process.name_unpack({record.values[4], record.values[5], record.values[6]})
	nickname := string(nickname_bytes[:nickname_length])
	if .Acts_For_Principal not_in grants_held(caller) {
		return root_ring.refuse(values, .Grant_Or_Right_Missing, kind, .No_Grant, .Acts_For_Principal, 1)
	}
	if form_outcome, form_refusal := start_policy_rules.choice_form_refusal(nickname == "", hash == {}); form_outcome != .Succeeded {
		values^ = form_refusal
		system.log_fact(.Warning, Start_Policy_Choice_Refused_Empty_Nickname{})
		return form_outcome
	}
	facts := start_policy_rules.Choice_Facts {
		caller_is_principal_0          = caller.principal == principals.MACHINE,
		machine_key_record             = persisted_tables[principals.MACHINE].state != .No_Passphrase,
		machine_key_without_passphrase = machine_key_without_passphrase,
	}
	refusal := start_policy_rules.choice_refusal(facts)
	switch refusal {
	case .None:
	case .Named_Principal:
		system.log_fact(.Warning, Start_Policy_Choice_Refused_Principal{principal = caller.principal})
	case .No_Machine_Key:
		system.log_fact(.Warning, Start_Policy_Choice_Refused_No_Machine_Key{})
	case .Passphrase:
		system.log_fact(.Warning, Start_Policy_Choice_Refused_Passphrase{})
	}
	if refusal != .None {
		outcome: call_outcome.Call_Outcome
		outcome, values^ = start_policy_rules.choice_record(refusal)
		return outcome
	}
	if persisted_table_refusal(principals.MACHINE) {
		return root_ring.refuse(values, .Wrong_State, kind, .State)
	}
	table := &disk_grant_tables[principals.MACHINE]
	if nickname == "" {
		if disk_process.table_start_policy_end(table) != .None {
			system.log_fact(.Info, Start_Policy_Choice_Absent{})
			return .Succeeded
		}
		system.log_fact(.Info, Start_Policy_Choice_Ended{})
		persisted_table_changed(principals.MACHINE)
		principals_start_policy_tell("", {})
		return .Succeeded
	}
	problem_of_the_name, offset := disk_process.nickname_grant_problem(nickname)
	switch problem_of_the_name {
	case .None:
	case .Empty:
		return root_ring.refuse(values, .Argument_Refused, kind, .Empty, .Bytes, 1, 0, disk_process.NAME_LIMIT)
	case .Too_Long:
		return root_ring.refuse(values, .Argument_Refused, kind, .Too_Long, .Bytes, 1, i64(nickname_length), disk_process.NAME_LIMIT)
	case .Bad_Byte:
		return root_ring.refuse(values, .Argument_Refused, kind, .Bad_Byte, .None, 1, i64(offset), 0, i64(offset < len(nickname) ? nickname[offset] : 0))
	case .Store_Name, .Table_Name:
		return root_ring.refuse(values, .Grant_Or_Right_Missing, kind, .Reserved, .None, 1)
	}
	// The start policy runs under its nickname, in the table of the
	// processes: a name that a table of this service gives a grant, or
	// that a module of the boot image has, would take them.
	if nickname_reserved_for_a_start_policy(nickname) {
		system.log_fact(.Warning, Start_Policy_Refused_Reserved_Name{nickname = module_name_field(nickname)})
		return root_ring.refuse(values, .Grant_Or_Right_Missing, kind, .Reserved, .None, 1)
	}
	switch disk_process.table_start_policy_choose(table, nickname, hash) {
	case .None:
	case .No_File:
		system.log_fact(.Warning, Start_Policy_Refused_No_Row{nickname = module_name_field(nickname)})
		return root_ring.refuse(values, .Nothing_Has_That_Name, kind, .Absent, .Grants, 1)
	case .Other_File:
		named := disk_process.table_find(table, nickname)
		head := transmute([4]u64)named.hash
		system.log_fact(.Warning, Start_Policy_Refused_Other_File{named_hash = value_kinds.Hash_Field(named.hash), hash = value_kinds.Hash_Field(hash), nickname = module_name_field(nickname)})
		return root_ring.refuse(values, .Name_Already_Taken, kind, .Exists, .Grants, 2, i64(head[0]))
	case .Holds_Store:
		system.log_fact(.Warning, Start_Policy_Refused_Holds_Store{nickname = module_name_field(nickname)})
		return root_ring.refuse(values, .Grant_Or_Right_Missing, kind, .Reserved, .Grants, 1)
	case .Full:
		return root_ring.refuse(values, .Budget_Or_Capacity_Exhausted, kind, .Full, .Grants, 0, 0, disk_process.ROW_CAPACITY)
	case .Absent, .Not_Held, .Same_File, .Zero_Hash, .Zero_Key, .Bad_Uses, .Start_Policy_Row, .Zero_Identifier, .Bad_Machine_Scopes, .Last_System_Grant:
		return root_ring.refuse(values, .Wrong_State, kind, .State)
	}
	row := disk_process.table_start_policy_row(table)
	if row == nil {
		return root_ring.refuse(values, .Wrong_State, kind, .State)
	}
	system.log_fact(.Info, Start_Policy_Chosen{hash = value_kinds.Hash_Field(row.hash), nickname = module_name_field(nickname)})
	persisted_table_changed(principals.MACHINE)
	principals_start_policy_tell(nickname, row.hash)
	return .Succeeded
}
