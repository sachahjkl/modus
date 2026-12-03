// The root service: the first process, and the centre of the grants.
//
// The kernel gives it every handle that exists at boot: the machine, the
// boot image, the framebuffer, the devices. It starts the other processes,
// and it gives each one only the handles of its start grant set. It is the **only
// process that creates access from nothing**: each other handle of the
// system came from it, directly or through a chain of processes.
//
// **What it is for.** A process never takes access for itself. It receives
// it at its start, or it asks this service on its *root ring*, and this
// service answers by the tables of this file:
//
// - `start_grant_sets` (start_grant_sets.odin): the start grant set of each module of the boot
//   image, by its name, in one row: its start grants and the other terms
//   of its start grant set (the services that a process with the grant `Connect` can
//   reach, the blocks of a private store, the log with Give, the size of a
//   terminal), with the reason of each. The site shows them in the table
//   "The grants of each process", and the build stops when a process of
//   the boot image has no row.
// - `budget_of` (budgets.odin): the budget that the module of a process
//   asks for, accepted up to the largest budget of a process, and the table
//   of the exceptions, each with its reason.
//
// A start reads the start grant set of a process one time (`start_grant_set_of`), and the
// process keeps it in `Started.start_grant_set`: each rule after the start reads it
// there, never by the name. A process whose row has no grant receives the
// log and a window. A disk process is never a row of these tables: this
// service refuses a file of a disk whose name one of them names, or whose
// name a module of the boot image has (disk_processes.odin).
//
// **The commands of the root ring** (`Root_Command` in the package
// root_ring, root_ring.odin). The table `root_ring.ROOT_COMMAND_SENDERS`
// says who sends each one: a process with the grant **Root_Ring** (the
// console) sends most of them; a process with **Connect** sends `Connect`
// to the services of its start grant set, and `Disconnect`; the process with
// **Principals** sends `Principal_Record`, `Principal_Unlock`,
// `Machine_Key` and `Principal_Change_End`, and no other process can; the
// process with **Debugger** sends `Debug`, `Debug_Store` and `Debug_Start`.
//
// - `Start`, `Stop`: a process by name, in the session of the caller. The
//   start policy (the grant **Start_Policy**) sends them too, with
//   `Machine_Usable` (start_policy.odin).
// - `Start_From_Disk`: a disk process, by its name and the hash of its
//   module file, which this service reads from the store `module_files` of the
//   storage service. Its completion comes when the load ends
//   (disk_processes.odin; docs/MODULE_CONTRACT.md, "A module from a disk").
// - `Disk_Grant`, `Nickname_Move`, `Disk_Grant_Persistence`: the disk
//   grant table of the principal of the caller: a grant to the file that a
//   nickname names, the move of a nickname to another file, and how long a
//   row lasts (disk_processes.odin; docs/MODULE_CONTRACT.md, "The grants of
//   a disk process").
// - `Connect`, `Disconnect`, `Connect_History`: a connection to a service.
// - `Palette_Provide`: the entry table and the ring of the palette
//   provider, for the process with the grant **Palette**.
// - `Grants`, `Revoke`: read the grants of a process, end one of them.
//   The kernel ends each handle that came from the grant, also in the
//   processes that received it from that process.
// - `Replace`: change the replacement table of the machine.
// - `Principal_Create`, `Principal_Lock`, `Principals`, `Principal_Change`:
//   the named principals (docs/PRINCIPALS.md, "7. The commands").
// - `Machine_Passphrase`: the machine passphrase, which guards the key of
//   the disk grant table of principal 0 (persisted_grant_table.odin).
// - `Machine_Seal`: a machine key that the TPM service seals to the
//   measure of the system, with a recovery key (tpm.odin).
// - `Start_Policy_Choice`: the start policy from the disk that the next
//   start runs, a row of the disk grant table of principal 0
//   (start_policy_choice.odin).
// - `Debug`: the handle of a process with the right Debug, for the
//   debugger service, on behalf of a caller of that service that acts for
//   the principal whose session runs that process (`debug`).
// - `Debug_Store`: for that debugger service, a connection that reads only
//   to the store `module_files` of a disk process that it debugs, where the
//   debug object of the process is (debug_store.odin); or that connection
//   and the stop report that this service kept of a disk process that
//   stopped on a fault.
// - `Debug_Start`: for that debugger service, a module started for one of
//   its callers held before its first instruction, with the handle of
//   `Debug`; then its release or its stop (debug_start.odin).
//
// A refused command has an error record in its completion: the console
// prints it, for example after `revoke("notes", "store")` on a process
// that does not run. The border and the check of the sender write the
// record of their refusal; after them, the procedure of the command writes
// it (root_ring.odin).
//
// **What a reader sees.** At boot the screen shows the boot display, with
// each step, until the compositor takes the screen. The log has
// "root: ok, N modules in the boot image", the strength of the random seed,
// the machine parts page, then one line "root: started NAME" for each
// process, and, when the start policy says that the machine is usable, one
// measure: "root: the machine is usable, by the start policy H… of the list
// start_list: the budget of this service holds N free pages, M at the
// lowest" (start_policy.odin).
//
// **What it does not do.** It does not run the code of a process, and it
// does not check what a process does with a grant. It checks only the
// identity of the boot image against the system description
// (docs/TRUSTED_BOOT.md), and the budget of each process.
//
// The design: (docs/ARCHITECTURE.md, "U2. Root service").
package root

import "driver:bochs_display"
import "driver:bootscreen"
import "driver:bootscreen/collect"
import "modus:display"
import "modus:graphics"
import info "modus:contract/boot_info"
import "modus:contract/call_outcome"
import "modus:contract/isolated"
import "modus:contract/remote"
import module "modus:contract/module"
import op "modus:contract/operation"
import "modus:contract/ring"
import "modus:random"
import "driver:screen_presence"
import "modus:storage"
import "modus:system"
import terminal "modus:terminal"
import "modus:contract/enum_word"
import "modus:contract/errors"
import "modus:contract/font_outlines"
import "modus:contract/input_context"
import "modus:contract/log_scope"
import "modus:contract/root_ring"
import "driver:pci"
import "driver:principals"
import "modus:disk_process"
import "modus:contract/settings"
import "modus:contract/palette_table"
import "modus:contract/start_grant"
import "modus:contract/start_list"
import "modus:contract/value_kinds"
import "internal:root/principal_closes"
import "internal:root/role_policy"

// What a process receives, by name: a start grant. The list and the name of
// each one are a contract, because the reader of an error record names the
// start grant that refused a debug access (src/library/modus/contract/start_grant).
Grant :: start_grant.Grant

// The virtio tablet of the input service, when the machine has one, at the
// slots of modus:contract/input_context.
INPUT_TABLET_LAYOUT :: Device_Context_Layout {
	interrupt     = input_context.GRANT_TABLET_INTERRUPT,
	queues        = input_context.GRANT_TABLET_QUEUES,
	machine       = input_context.GRANT_TABLET_MACHINE,
	configuration = input_context.GRANT_TABLET_CONFIGURATION,
	first_bar     = input_context.GRANT_TABLET_FIRST_BAR,
}
#assert(input_context.GRANT_TABLET_CONFIGURATION == pci.GRANT_CONFIGURATION && input_context.GRANT_TABLET_FIRST_BAR == pci.GRANT_BAR)
#assert(input_context.GRANT_TABLET_BAR_COUNT == pci.BAR_COUNT)
#assert(input_context.GRANT_TABLET_MACHINE < op.CONTEXT_LOG)
// The context of the compositor, as src/modules/system/compositor names it. The
// handle 0: the framebuffer of the firmware, or the memory of two screen
// pages.
COMPOSITOR_GRANT_FRAMEBUFFER :: 0
COMPOSITOR_GRANT_INPUT :: 1 // The input ring of the input service.
COMPOSITOR_GRANT_CONTROL :: 2 // The control ring from this service.
// The handle 3 of the context of the compositor: the memory of the
// registers of the standard VGA, when its handle 0 is the memory of two
// screen pages (devices.odin, display_open). 0: no page flip.
COMPOSITOR_GRANT_DISPLAY_REGISTERS :: 3
COMPOSITOR_GRANT_GPU_RING :: 4 // Optional VirtIO-GPU client ring when gpu_device started.
// Slot 12 avoids powerbox.DISPLAY_PICKER_RING_SLOT (10) and
// powerbox.DISPLAY_PICKER_REGION_SLOT (11), which share the compositor context.
COMPOSITOR_GRANT_GPU_PROCESS :: 12 // Optional gpu_device process handle (Read) so scanout waits end on stop.
// The values 0 to 3 of the context of the compositor: the screen.
COMPOSITOR_VALUE_WIDTH :: 0
COMPOSITOR_VALUE_HEIGHT :: 1
COMPOSITOR_VALUE_PIXELS_PER_LINE :: 2
COMPOSITOR_VALUE_FORMAT :: 3
// The values of the context of the compositor that name its own file.
COMPOSITOR_VALUE_FILE_ADDRESS :: 4
COMPOSITOR_VALUE_FILE_SIZE :: 5
// The size of the file of the storage service, which the compositor maps
// for its role store and read-only pointer themes: the usual place of it is
// a value of its screen.
COMPOSITOR_VALUE_STORAGE_FILE_SIZE :: 8

// grant_for gives what a caller receives in a service (isolated.Service_Command).
// The storage service: the private store of the caller, with the limit of
// blocks of its start grant set. Each service: the principal of the session of the
// caller, and the flag that the caller acts for that principal (the manual
// gives what runs only to such a caller).
grant_for :: proc "contextless" (caller: ^Started, service: ^Started) -> u64 {
	// The connection of the service disk_processes, for the read of the
	// module file of a disk process and of its imports: the store of the
	// module files, with its limit, the flag that it reads only, and no
	// grant to act for a principal (disk_processes_delegation.odin).
	if caller == &disk_reader {
		// The reader of the script font set reads the store of the machine
		// that holds it, with the limit of that store.
		limit := u64(disk_process.STORE_BLOCKS_LIMIT)
		if system.name_of(disk_reader.name[:]) == font_outlines.SCRIPT_FONTS_STORE_NAME {
			limit = font_outlines.SCRIPT_FONTS_STORE_BLOCKS
		}
		return isolated.caller_grant_make(limit, caller.principal, false) | isolated.CALLER_READS_ONLY
	}
	// Writable connection for disk_processes to persist an already-verified
	// script font set fetched from the object cache into the machine store.
	if caller == &disk_script_fonts_writer {
		return isolated.caller_grant_make(font_outlines.SCRIPT_FONTS_STORE_BLOCKS, caller.principal, false)
	}
	// The connection of this service for the disk grant table of a
	// principal, an object of the store of the module files of that
	// principal (persisted_grant_table.odin).
	if persisted_table_keeper_is(caller) {
		return isolated.caller_grant_make(disk_process.STORE_BLOCKS_LIMIT, caller.principal, false)
	}
	// The connection of the debugger service to the same store, for the
	// debug object of a disk process: it reads only (debug_store.odin).
	if caller == &debug_store_reader {
		return isolated.caller_grant_make(disk_process.STORE_BLOCKS_LIMIT, caller.principal, false) | isolated.CALLER_READS_ONLY
	}
	// The connection that lists the stores of a principal for the picker
	// of the trusted display: it acts for that principal, so `stores`
	// gives its stores, and it reads only (powerbox_picker.odin).
	if caller == &picker_store_lister {
		return isolated.caller_grant_make(disk_process.STORE_BLOCKS_LIMIT, caller.principal, true) | isolated.CALLER_READS_ONLY
	}
	// The log service: the own records of the caller, named by its process
	// slot and its process serial; with the grant to act for the principal,
	// the whole log (src/md/features/log_reader_scope.md). A disk process
	// never acts for a principal.
	if system.name_of(service.name[:]) == "log" {
		whole_log := !caller.from_disk && .Acts_For_Principal in caller.start_grant_set.grants && .Acts_For_Principal not_in caller.revoked
		return isolated.caller_grant_make(own_records_amount_of(caller), caller.principal, whole_log)
	}
	// A disk process: the grants of its start, never the grants of a name,
	// and never the grant to act for a principal.
	if caller.from_disk {
		return isolated.caller_grant_make(disk_store_limit(caller, service), caller.principal, false)
	}
	start_grant_set := &caller.start_grant_set
	service_name := system.name_of(service.name[:])
	acts := .Acts_For_Principal in start_grant_set.grants && .Acts_For_Principal not_in caller.revoked
	// The amount has the meaning that its service gives it: the limit of
	// the private store for the holder of Storage, and for the holder of
	// Display whether the caller holds the role Plans, which acts for
	// nobody and is shown the difference of a plan, or may ask an act of
	// an agent (the term asks_acts). A change of the roles writes the
	// grant again (plan_roles.odin).
	if is_role_holder(service_name, .Storage) {
		amount: u64
		// The holder of Display is a System_Part and receives its role store
		// directly through display_role_store_give without carrying .Store in
		// its start grant set, only when a data disk exists.
		if (.Store in start_grant_set.grants && .Store not_in caller.revoked) || (is_role_holder(system.name_of(caller.name[:]), .Display) && .Data_Disk in machine_parts) {
			amount = store_blocks_planned(role_policy.store_name_of_module(&role_holder_names, system.name_of(caller.name[:])), start_grant_set)
		}
		grant := isolated.caller_grant_make(amount, caller.principal, acts)
		// The grant to erase versions is a right over the private store: it
		// goes with the store.
		if amount != 0 && .Versions_Erase in start_grant_set.grants {
			grant |= isolated.CALLER_ERASES_VERSIONS
		}
		if amount != 0 && start_grant_set.store_unversioned {
			grant |= isolated.CALLER_UNVERSIONED
		}
		return grant
	}
	amount := role_policy.display_caller_amount(&role_holder_names, service_name, system.name_of(caller.name[:]), start_grant_set.asks_acts)
	return isolated.caller_grant_make(amount, caller.principal, acts)
}

// own_records_amount_of gives the amount of the grant of a connection to
// the log service: the process slot and the process serial of the caller,
// which the kernel gives for its process handle. A slot that the kernel does
// not give, or that does not fit, gives 0: the caller then reads no record,
// never the records of another process.
own_records_amount_of :: proc "contextless" (caller: ^Started) -> u64 {
	slot, serial, status := system.process_place(caller.process)
	if status != .Succeeded {
		return 0
	}
	amount, ok := log_scope.own_records_amount(slot, serial)
	if !ok {
		system.log_fact(.Warning, Log_Scope_Refused{slot = u64(slot), serial = u64(serial), caller = module_name_field(system.name_of(caller.name[:]))})
		return 0
	}
	return amount
}

// log_grant gives the grant of the log: each process that this service
// starts can write on the log. A process whose start grant set says so can also give
// the log to the processes that it starts.
log_grant :: proc "contextless" (start_grant_set: Start_Grant_Set) -> system.Grant {
	rights := system.Rights{.Write}
	if start_grant_set.log_gives {
		rights += {.Give}
	}
	return {system.context_record().handles[op.CONTEXT_LOG], rights}
}

// A process that this service started.
Started :: struct {
	process:         system.Handle, // 0: the slot is free.
	client:          system.Handle, // The ring of the process, as the compositor names it.
	// The generation of the Client_Add of the client, in its tag: a Stop of
	// the compositor names the client by both, as the compositor gives the
	// handle number of a removed client to the next one.
	client_generation: u32,
	requests:        ring.Ring, // The ring from the process to this service, if it has one.
	requests_memory: system.Handle,
	service:            ring.Ring, // The service ring of the process, if it is a service.
	service_memory:     system.Handle,
	service_ring_ready: bool, // True once Handle_Give succeeded on service_memory (no startup retry after).
	hash:            [32]u8, // The hash of the file of the process.
	name:            system.Name,
	// The start grant set that this service gave the process when it started it: each
	// rule after the start reads it here, in the state of the process that
	// runs, and never in a table by the name of the process (the sender of
	// a command, the debug access, the grant of a connection).
	start_grant_set:            Start_Grant_Set,
	granted:         system.Root_Grants, // What the process has from this service, of the grants that this service can revoke.
	revoked:         system.Root_Grants,
	writer:          ^Started, // A terminal: the process that writes in it. nil after that process stopped.
	is_terminal:     bool,
	driver:            ^Started, // The device service that serves this process. nil: none, or it stopped.
	is_driver:          bool, // A device service: it has the device at `device`.
	bus_master_active:  bool, // True while PCI Bus Master is on for this device service.
	flr_capable:         bool, // True when the device supports PCIe Function-Level Reset.
	iommu_covered:        bool, // True when an active hardware IOMMU unit covers this device.
	iommu_group_id:       u32, // Hardware IOMMU group identifier from Device_Create(.Memory), 0 when none.
	shared_iommu_group:   bool, // True when the device shares its hardware IOMMU group with another endpoint.
	shared_group_granted: bool, // True when an explicit Iommu_Group Device_Grant authorized shared trust for this group.
	combined_group_owner: bool, // True when one boot-image service owns all endpoints behind a conventional bridge.
	device_grant_serial:  u64, // Non-zero principal Device_Grant serial bound to this running device service.
	device:              pci.Place,
	bridge_group:    Bridge_Group, // A device behind a conventional bridge: the buses behind it, whose devices this service holds too (devices.odin). Zero: none.
	queues:          system.Handle, // A block service: the memory of the queue of its device.
	network:            ring.Ring, // The network service: the control ring from this service.
	network_memory:     system.Handle,
	network_ring_ready: bool, // True once Handle_Give succeeded on network_memory.
	endpoint:        system.Handle, // A process with an endpoint: its datagram ring, as the network service names it.
	network_service: ^Started,
	// The principal whose session the process belongs to (docs/PRINCIPALS.md):
	// 0, the machine, for the processes of the system and each process that a
	// process of the machine starts; the named principal whose session runs
	// for a process that the desktop starts.
	principal:       u64,
	// The process that received the handle of this process with the right
	// Debug (Root_Command.Debug): the debugger service. nil: none, or it
	// stopped, or the grant was revoked.
	debugger:        ^Started,
	// A disk process: its name is a nickname, which no table by name of
	// this service reads. Its grants are `start_grant_set`, from the disk grant table
	// of its principal at its start, and its store is the store of the
	// nickname (disk_processes.odin).
	from_disk:       bool,
	// The caller of the debugger service for which this service gave that
	// handle: the grant `debug` is a grant of this caller. nil with no
	// debugger.
	debug_for:       ^Started,
	// The row of the client table of the connection of debug_for that
	// asked (Client_Grant.place): the clients of two principals are the
	// one caller `remote`, and the debugging of one must not be ended or
	// taken through the connection of the other. 0: a caller with no row.
	debug_for_row:   int,
	// A start holds this place while it builds the process, before the
	// process runs: a start that the start runs (a service on demand) takes
	// another place. release clears it with the place.
	reserved:        bool,
	// The start policy asked for this process: a failed start policy has
	// it stopped before the rescue starts, and a start policy stops only
	// such a process (start_policy.odin).
	asked_by_start_policy: bool,
	// This service asked the stop of the process, for the rescue: its stop
	// is no fault of the process, and the stop of the compositor so is no
	// absence of the screen, whatever the order of the reap.
	stop_asked_by_root_service: bool,
	// Its module runs once on the machine: the rescue stops it before it
	// starts, as it holds a resource of the machine and serves the desktop
	// that the rescue replaces (src/md/features/start_policy.md, "A module
	// that runs once on the machine").
	runs_once: bool,
	// Who asked the first stop of the process, set once: the principal by
	// the close of its window or of the window of its terminal, or another
	// asker. A close after another ask, or after a fault, is not the cause
	// of the stop (src/md/features/supervision.md, "A needed row that a
	// principal closed does not escalate").
	first_stop_ask: principal_closes.First_Stop_Ask,
	// The process that asked for the start of this one with Start: the
	// rule of an end Started of a wiring (wirings.odin). nil: this service
	// started it by itself, or the asker stopped.
	asker:           ^Started,
	// Canonical kernel identity cached at start for Process_Stop_Notice
	// and delegated services (src/md/api/root_service_split.md).
	process_slot:    u64,
	process_serial:  u64,
	// Slice of the module file of the process in the boot image, for the
	// delegated wiring service's read-only boot image view.
	module_offset:   u64,
	module_size:     u64,
	// A handle of the budget of the process with Read and Spend, for a
	// process that can send Wire, so the core can carve its Spend-only
	// child wiring budget (`wiring_budget`). Closed at stop.
	budget:          system.Handle,
	wiring_budget:   system.Handle,
	// The pages of the budget of the process at its start: a growth of the
	// budgets of a screen of memory adds an extra budget within its share
	// (screen_budgets.odin), and the check of its first state of work reads
	// its peak against them (ready_command).
	budget_pages:    u64,
	// The floor of its start (start_floor_of); 0: a start that noted none.
	floor_pages:     u64,
	// True for Tier 1 system modules whose ready peak is enforced against floor_pages.
	check_floor:     bool,
	// The ready ring of the process: open from its start to its first
	// state of work or its stop (budgets.odin, ready_ring_serve).
	ready:           system.Ready_Ring,
	// The wiring ring of a process that declares record streams or asked
	// for a list page: handed to the delegated `wiring` service, never
	// mapped in the root core.
	wiring_memory:   system.Handle,
	// Read-only handle to an asker's list page so the core can prove and
	// close lent handles on the asker's root ring.
	list_memory:     system.Handle,
	// Whether the delegated wiring service currently holds this process.
	wiring_registered: bool,
	// The entry address of a process that Debug_Start holds before its
	// first instruction (debug_start.odin). 0: the process runs.
	held_entry:      u64,
	// The process is the start of a replay (Start_Replay). Held, it stops
	// at the end of its debugging in place of a run: with no Replay_Start
	// its context is not the one of a history. Released, it keeps the mark
	// while it runs.
	held_for_replay: bool,
}

// place_is_free says if a place of the table of the processes holds no
// process and no start that builds one.
place_is_free :: proc "contextless" (item: ^Started) -> bool {
	return item.process == 0 && !item.reserved
}

// A connection: one caller can call the exports of one service.
Connection :: struct {
	caller:  ^Started, // nil: the place is free.
	service: ^Started,
	ring:    system.Handle, // The call ring, as the service names it.
	region:  system.Handle, // The call region, as the service names it.
	// The process handle of the service as the caller names it: the number
	// that the completion of Connect gave. A Connected end of a wiring
	// names the connection by it, since that handle has no Give.
	caller_service_handle: system.Handle,
	// The connection to the store of the line history of the caller
	// (Root_Command.Connect_History): its grant is the limit of that store,
	// never the private store and never the grant to act for the principal.
	history: bool,
	// A connection of `remote` for one row of the client table: it acts
	// for the principal of the row, and ends when the grant of the row
	// ends (remote_clients.odin). place 0: none.
	client:                 Client_Grant,
	role_generation:        u64, // Supervision generation of service role at Connect time.
	storage_blocks_charged: u64, // Blocks reserved in session_block_ledgers for this storage connection.
	serial:                 u32, // Monotonic non-zero serial echoed on Disconnect and Client_Closed.
}

connection_serial: u32

connection_serial_next :: proc "contextless" () -> u32 {
	connection_serial += 1
	if connection_serial == 0 {
		connection_serial = 1
	}
	return connection_serial
}

// The blocks of the store of a line history. The file of a history has 8
// blocks at most (line_editor.HISTORY_FILE_SIZE_LIMIT, 32 KiB): with the
// table of the store, the list of the object and its object node it takes
// 11 blocks, and a change of it needs 8 blocks more for the new data and a
// node, in the commit that thins the version before: 20 is the least limit
// with which the history can change, and 24 leaves room for a second node.
HISTORY_STORE_LIMIT :: 24

// connection_grant gives what the caller of a connection receives in its
// service now: for the history store, its limit only.
connection_grant :: proc "contextless" (connection: ^Connection) -> u64 {
	if connection.history {
		return isolated.caller_grant_make(.History in connection.caller.revoked ? 0 : HISTORY_STORE_LIMIT, connection.caller.principal, false)
	}
	if connection.client.place != 0 {
		return client_connection_grant(connection.caller, connection.client)
	}
	return grant_for(connection.caller, connection.service)
}

// The connections that this service holds: each client of each service,
// at one time.
CONNECTION_CAPACITY :: isolated.ROOT_CONNECTION_CAPACITY
// The connections for the rows of the client table take at most half of
// the table (remote.ROOT_PLACES_FOR_CLIENT_ROWS): the other half stays for
// local callers.

connections: [CONNECTION_CAPACITY]Connection

// The most places of the processes that this service starts: each process
// slot of the largest machine but its own. The places of this machine are
// `started`, one for each process slot of the kernel but its own
// (root_tables.odin).
STARTED_CAPACITY :: op.PROCESS_SLOTS_MOST - 1

machine: system.Handle
image: []u8
image_memory: system.Handle
// The pages of the memory of the boot image, which a process that gets it
// maps whole: the floor of its start holds the tables of that mapping
// (start_floor_of).
image_pages: u64
started: []Started // root_tables_start.

// The generation of the last Client_Add. Format property: it travels in the
// 32-bit tag of a ring record. A stale Stop matches a new client only when
// the generation of that client is the same number, after 2^32 more
// Client_Add records before this service reads the Stop; the generation 0
// is never given, so an entry with no client matches no Stop.
client_generation_last: u32

// client_generation_next gives the generation of a new Client_Add, and
// keeps it in the entry of the process of the window.
client_generation_next :: proc "contextless" (item: ^Started) -> u32 {
	client_generation_last += 1
	if client_generation_last == 0 {
		client_generation_last = 1
	}
	item.client_generation = client_generation_last
	return client_generation_last
}
// The shared code of the modules of the processes that this service starts.
prepared: system.Prepared_Modules
display_holder: system.Handle
control: ring.Ring
control_memory: system.Handle
// The machine has no screen: no framebuffer at the start, or a compositor
// that stopped. With no screen and no screen of memory, this service gives
// no process a window and refuses a start that needs a terminal: the other
// services start (src/md/features/missing_hardware.md).
screen_absent: bool
// The compositor draws into a screen of memory on a machine with no screen
// (src/md/features/screen_of_memory.md): from its start until it stops, the
// machine has a desktop. screen_of_memory_size is its size at its start,
// the screen in force of the budgets.
desktop_of_memory: bool
screen_of_memory_size: [2]u32

// desktop_absent says if the machine has no desktop: no screen, and no
// compositor on a screen of memory. A process then gets no window.
desktop_absent :: proc "contextless" () -> bool {
	return screen_absent && !desktop_of_memory
}
// The machine had no screen before the first start of a process, and not a
// compositor that stopped later: it chooses the line of the absence.
no_screen_at_the_start: bool

// The replacement table of the machine: this service writes it. Each
// process that this service starts receives its records (a process cannot
// ask for a replacement and cannot refuse one: a replacement is not an
// access that a process takes for itself).
replacement_memory: system.Handle
replacement_table: ^system.Replacement_Table
replacement_records: [system.REPLACEMENT_CAPACITY]module.Replacement

// load_source gives what the loader of a process that this service starts can
// read: the boot image, and the replacements of this time.
load_source :: proc "contextless" () -> system.Load_Source {
	return {image = image, replacements = system.replacements_read(replacement_table, &replacement_records), image_checks = &image_checks}
}

// The boot display (package bootscreen), on the screen of the machine.
// This service draws it until the compositor has the screen.
screen: graphics.Canvas
// grid_terminal runs, and writes the screen: this service draws no more on it.
screen_given_to_renderer: bool
// The place of the renderer of the terminal that runs, serial_terminal,
// grid_terminal or dom_terminal, or nil: one at a time holds its device.
console_renderer_view: ^Started
screen_data: bootscreen.Data
message: bootscreen.Text

show :: proc "contextless" (text: string, state: bootscreen.State, step: bootscreen.Step) {
	// grid_terminal holds the screen once it runs: one process writes it.
	if screen.pixels == nil || screen_given_to_renderer {
		return
	}
	screen_data.message = text
	screen_data.state = state
	screen_data.step = step
	collect.data(&screen_data, machine)
	bootscreen.draw_screen(screen, &screen_data)
}

// shortage_start gives the process shortage nearly all the pages of this
// service, and the machine; the process stops the machine at its end. This
// service keeps SHORTAGE_KEEP pages: the module of the process is copied in
// memory that it pays.
SHORTAGE_KEEP :: 24

// The start list of the machine of the shortage asks for it: this service
// then starts nothing else, as its budget is gone.
shortage_start :: proc "contextless" () -> call_outcome.Call_Outcome {
	slot := part_place_take()
	if slot == nil {
		return .Budget_Or_Capacity_Exhausted
	}
	own, _ := system.budget_read()
	context_grants: system.Context_Grants
	values: system.Context_Values
	system.grant_put(&context_grants, system.GRANT_MACHINE, {machine, {.Inspect, .Stop}})
	system.grant_put(&context_grants, op.CONTEXT_LOG, log_grant(start_grant_set_of("shortage")))
	if context_refused("shortage", &context_grants, &values) {
		shortage_failed()
	}
	amounts := system.Budget_Amounts {
		pages       = own.pages - SHORTAGE_KEEP,
		processes    = 1,
		threads     = 8,
		processor   = own.processor,
		log_records = LOG_RECORDS_OF_A_PROCESS,
	}
	process, status := system.process_start(image_file_checked("shortage"), "shortage", context_grants.grants, random.values_with_seed(&process_generator, values.values), amounts, nil, &prepared, load_source())
	if status != .Succeeded {
		system.log_fact(.Info, Shortage_Start_Failed{status = status})
		shortage_failed()
	}
	part_place_fill(slot, "shortage", process)
	system.log_fact(.Info, Process_Started_With_Budget{started_process = module_name_field("shortage"), pages = value_kinds.Size_In_Pages(amounts.pages)})
	return .Succeeded
}

// part_place_take takes a free place of the table of the processes for a
// process that this service starts by its own procedure, so that a start
// policy that asked for it gets its handle and can name it. nil: the table
// is full.
part_place_take :: proc "contextless" () -> ^Started {
	for &item in started {
		if place_is_free(&item) {
			item = {}
			return &item
		}
	}
	return nil
}

// part_place_fill records such a process in its place: its start grant set, its name
// and the hash of its file.
part_place_fill :: proc "contextless" (slot: ^Started, name: string, process: system.Handle) {
	slot.process = process
	slot.process_slot, slot.process_serial, _ = system.process_place(process)
	session_table_record_slot(slot)
	slot.start_grant_set = start_grant_set_of(name)
	slot.granted = {.Log}
	copy(slot.name[:len(slot.name) - 1], name)
	for &item in system.image_entries(image) {
		if system.name_of(item.name[:]) == name {
			slot.hash = item.hash
			slot.module_offset = item.offset
			slot.module_size = item.size
		}
	}
}

// The process that runs the operation sequences (src/md/infrastructure/kernel_fuzzing.md).
OPERATION_FUZZING_NAME :: start_list.OPERATION_FUZZING_NAME
// Its budget: its mailbox, the shared code of its runners, and the budget
// of each sequence, which it creates and ends for each one.
OPERATION_FUZZING_PAGES :: 8192

// operation_fuzzing_start starts operation_fuzzing with the machine with
// the right Physical only: it reads the physical address of its mailbox,
// which the tool reaches through the memory file of the machine. It gives
// no other right of the machine. The start list of the machine of the
// operation sequences asks for it, and for nothing else.
operation_fuzzing_start :: proc "contextless" () -> call_outcome.Call_Outcome {
	slot := part_place_take()
	if slot == nil {
		return .Budget_Or_Capacity_Exhausted
	}
	own, _ := system.budget_read()
	context_grants: system.Context_Grants
	values: system.Context_Values
	start_grant_set := start_grant_set_of(OPERATION_FUZZING_NAME)
	system.grant_put(&context_grants, system.GRANT_MACHINE, {machine, {.Physical}})
	system.grant_put(&context_grants, system.GRANT_IMAGE, {image_memory, {.Read}})
	system.grant_put(&context_grants, op.CONTEXT_LOG, log_grant(start_grant_set))
	system.value_put(&values, system.GRANT_VALUE_IMAGE_SIZE, u64(len(image)))
	if context_refused(OPERATION_FUZZING_NAME, &context_grants, &values) {
		return .Wrong_State
	}
	amounts := system.Budget_Amounts {
		pages       = OPERATION_FUZZING_PAGES,
		processes    = 16,
		threads     = 32,
		processor   = own.processor,
		log_records = LOG_RECORDS_OF_A_PROCESS,
	}
	process, status := system.process_start(image_file_checked(OPERATION_FUZZING_NAME), OPERATION_FUZZING_NAME, context_grants.grants, random.values_with_seed(&process_generator, values.values), amounts, nil, &prepared, load_source())
	if status != .Succeeded {
		system.log_fact(.Error, Operation_Fuzzing_Start_Failed{status = status})
		return status
	}
	part_place_fill(slot, OPERATION_FUZZING_NAME, process)
	system.log_fact(.Info, Process_Started_With_Budget{started_process = module_name_field(OPERATION_FUZZING_NAME), pages = value_kinds.Size_In_Pages(amounts.pages)})
	return .Succeeded
}

// shortage_failed ends the machine of the test of a shortage whose process
// did not start. The machine has nothing else to run: this service waits
// whatever Machine_Stop gives, so the test ends on the stop code or on its
// hang bound, and never on a start that went on after a refusal.
shortage_failed :: proc "contextless" () -> ! {
	system.call(.Machine_Stop, u64(machine), 1)
	for {
		system.sleep(max(u64))
	}
}

// fail ends the start of the machine, before the start policy: the trust,
// the seed and the pages that every process reads. The machine does not
// stop: the boot display stays, with the failure, until the machine is
// stopped from outside.
fail :: proc "contextless" (text: string, status: call_outcome.Call_Outcome) -> ! {
	system.log_fact(.Error, Root_Failed{status = status, failure = text_field(text, 136)})
	failure_show(text, status)
	for {
		system.sleep(max(u64))
	}
}

// failure_show takes the screen back from the compositor and shows a
// failure on the boot display.
failure_show :: proc "contextless" (text: string, status: call_outcome.Call_Outcome) {
	if display_holder != 0 {
		// This service asks the stop: the screen returns to it, and the
		// stop is no absence of the screen.
		for &item in started {
			if item.process == display_holder {
				item.stop_asked_by_root_service = true
				first_stop_ask_record(&item)
			}
		}
		system.process_stop(display_holder) // The screen returns to this service.
		// The compositor could leave the page 1 on the screen; the boot
		// display is on the page 0, the framebuffer of the firmware.
		if display_registers_address != nil {
			bochs_display.page_show(display_registers_address, 0, display_screen_height)
		}
	}
	// grid_terminal holds the screen: it stops, and the screen returns to
	// this service for the failure.
	if screen_given_to_renderer {
		for &item in started {
			if item.process != 0 && item.is_terminal {
				item.stop_asked_by_root_service = true
				first_stop_ask_record(&item)
				system.process_stop(item.process)
			}
		}
		screen_given_to_renderer = false
	}
	message.count = 0
	bootscreen.put(&message, "the start failed: ")
	bootscreen.put(&message, text)
	bootscreen.put(&message, ": status ")
	bootscreen.put_number(&message, u64(status))
	show(string(message.bytes[:message.count]), .Failed, screen_data.step)
	system.log_fact(.Info, Failure_Shown{})
}

// The random generator of the root service: its seed comes from the
// sources of the processor (src/library/modus/random/entropy.odin), not from a
// starter. It gives the seed of each process that root starts.
process_generator: random.Generator
entropy_report: random.Entropy_Report

// The entry of the root service: it brings up the system, then answers the
// root rings of the processes for the life of the machine.
//
// The kernel starts it with the context of the root service: the machine,
// the boot image, the framebuffer and their values. The entry, in order:
//
// 1. maps the boot image and the debug image; writes "root: ok, N modules
//    in the boot image";
// 2. takes the screen for the boot display;
// 3. checks the boot image against the system description (trust.odin);
//    a failure stays on the screen and no process starts;
// 4. reads the principals, and seeds the random generator of the system
//    from the sources of the processor; a seed of 32 zero bytes ends the
//    boot;
// 5. creates the pages that it writes for every process: the settings
//    page, the date page, the disk process page, the fresh bytes pages, the
//    replacement table and the client table;
// 6. starts the entropy service when the machine has an entropy device,
//    with no wait for its bytes, and the TPM service when the system is
//    measured into a TPM;
// 7. writes the machine parts page, and, with a TPM service and a data
//    disk, reads the choice of principal 0: `unlock` with no window
//    unseals the machine key, and the disk grant table of principal 0 is
//    read (start_policy_choice.odin);
// 8. with a data disk and no rescue, starts the holder of Plans, which
//    reads the current plan of principal 0 from its own store and gives
//    its roles, and waits for its Loaded within the hang bound
//    (plan_at_start.odin);
// 9. starts one start policy, measured into PCR 12 first: the start policy
//    from the disk that principal 0 chose, the default start policy with
//    the list start_list, or, when the boot record asks for it, the rescue
//    start policy with the list rescue_list (start_policy.odin). The start
//    policy asks for each other start: the parts of the system (`input`,
//    the compositor) start by their procedures here,
//    each other process with the grants of its start grant set.
//
// With no screen before the first start (modus:screen_presence),
// this service writes the line "root: no screen: a console and windows
// only on a screen of memory that the start list gives; the other services
// start" once, and the machine parts page has no screen: the processes that start with no screen are a decision of the
// start list (src/md/features/start_policy.md), and this service starts
// none in place of the console, and refuses a compositor. `unlock` starts,
// as a machine key that the TPM releases needs no typing, and when it must
// have a key typed it writes its line and stops, and it is not started
// again. A compositor that stops by itself later gives one line and
// refuses the later windows and terminals; it starts nothing.
//
// A failure in steps 1 to 5, or a refusal of the rights of a part of the
// system, calls `fail`: the boot display shows the cause, and the machine
// waits until it is stopped from outside. A start policy that fails starts
// the rescue start policy; with no start policy at all, the boot display
// shows the cause, and the loop runs.
//
// Then one loop runs for ever. It waits on the control ring of the
// compositor (a start or a stop from the desktop), on the root ring of each
// process, and on the answers of the network service and of the entropy
// service, whose bytes it mixes into its generator; every 30 seconds it
// asks the entropy service for the fresh bytes of the running processes
// (entropy.odin). It checks each command
// against the grants of the caller, runs it, and sends a completion. After
// each pass, `reap` frees what this service held for the processes that
// stopped. The root service never returns.
@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	machine = ctx.handles[op.ROOT_MACHINE]
	// The default holders of each role, before anything resolves a role.
	role_holders_start()
	// The places of the processes, before anything reads them.
	root_tables_start()
	boot_image_take(ctx)
	// The kernel refuses a stop code that the host cannot receive whole,
	// with its error record, and changes nothing: the line after the two
	// calls says that the machine runs on.
	refused_codes := [2]u64{op.MACHINE_STOP_CODE_MOST + 1, max(u64)}
	for code in refused_codes {
		refusal: errors.Error_Record
		_, refused := system.call_with_error(&refusal, .Machine_Stop, u64(machine), code)
		if refused != .Argument_Refused || refusal.kind != i64(errors.Kind.Bad_Value) || refusal.argument != 2 || refusal.value != i64(code) || refusal.limit != op.MACHINE_STOP_CODE_MOST {
			fail("Machine_Stop did not refuse a code past one byte with its error record", refused)
		}
	}
	system.log_fact(.Info, Machine_Stop_Codes_Refused{first_code = refused_codes[0], second_code = refused_codes[1], code_limit = u64(op.MACHINE_STOP_CODE_MOST)})
	// The screen first: a failure of the check below stays on it.
	screen_at_the_start := boot_display_take(ctx)
	// The boot image against the system description, before any process
	// starts (trust.odin).
	trust_check()
	// Signed boot-image plan values (plan_values.odin): default shipped rows
	// and optional test-only rows absent in release boot images.
	plan_values_image_load()
	// The largest budgets of this machine, from the pages of this service
	// before any process holds a part of them.
	budgets_start()
	principals_start()
	// The random seed of the system: before the first process starts.
	random_seed_make()
	// The fresh authority key for wide grants: generated from strong entropy
	// before any process starts and given only to the collector in its context.
	wide_grant_authority_start()
	// The settings page and the font outlines, before the first window.
	text_settings_create()
	date_page_create()
	disk_process_page_create()
	fresh_bytes_create() // fresh_bytes.odin
	presentation_pages_create() // presentation_pages.odin
	plan_values_owner_pages_create() // plan_values.odin
	replacement_table_create()
	session_table_create() // session_table.odin
	remote_clients_create()
	// The control ring exists with no compositor too: the loop waits on it,
	// and a record for a compositor that is absent stays there.
	screen_rings_create(ctx)
	// With no screen before the first start, the one line, and a machine
	// parts page with no screen: the start list then starts the desktop on
	// a screen of memory, or no input service, no compositor and no console.
	if !screen_at_the_start {
		no_screen_at_the_start = true
		screen_absence_note()
	}
	// The renderer of the terminal of the console, before any start that
	// names the roles Display or Terminal (role_holders.odin).
	console_renderer_choose_at_start(screen_at_the_start)
	// The hash of each role contract as this process computes it: the tool
	// compares each with the hash on the host (plan_roles.odin).
	role_contract_hashes_log()
	// The devices service classifies the bus before any device service
	// starts (devices_delegation.odin).
	bus_classify()
	// The seed and the keys of the machine need these two before any start
	// policy: they are no row of a start list. The loop mixes the bytes of
	// the entropy device when they come (entropy.odin).
	entropy_service_start()
	tpm_service_start()
	if usb_xhci_driver_start() {
		_ = usb_hid_service_start()
	}
	// The principals service holds the mirror of the principals and of
	// their tables before the start policy gives them a change
	// (principals_delegation.odin).
	principals_service_boot()
	machine_parts_page_create()
	// Start storage before the start policy whenever the boot image holds it,
	// so every consumer can map read-only image-tree objects immediately even
	// on machines without a data disk (src/md/features/objects_by_hash.md).
	_ = storage_start()
	start_policy_begin()
	for {
		root_loop_pass()
	}
}

// What the start of the input service and of the compositor needs from
// the context of this service, kept for a start that a start policy asks
// for at any time.
root_screen_values: [4]u64 // The width, the height, the pixels of a line and the format of the framebuffer.
root_framebuffer: system.Handle
// The input ring: the input service writes it and the compositor reads
// it. One ring for the whole run: a compositor that a rescue starts again
// reads the ring of the input service that the rescue starts again.
input_memory: system.Handle

// screen_rings_create keeps the screen of the context, and makes the input
// ring and the control ring of the compositor. A send on the control ring
// before a compositor runs fills a ring that no compositor reads.
screen_rings_create :: proc "contextless" (ctx: ^system.Context) {
	root_screen_values = {ctx.values[op.ROOT_VALUE_WIDTH], ctx.values[op.ROOT_VALUE_HEIGHT], ctx.values[op.ROOT_VALUE_PIXELS_PER_LINE], ctx.values[op.ROOT_VALUE_FORMAT]}
	root_framebuffer = ctx.handles[op.ROOT_FRAMEBUFFER]
	status: call_outcome.Call_Outcome
	input_memory, _, status = system.ring_create()
	if status == .Succeeded {
		control_memory, control, status = system.ring_create()
	}
	if status != .Succeeded {
		fail("cannot create a ring", status)
	}
}

// boot_image_take maps the boot image and the debug image, and writes the
// first line of this service.
boot_image_take :: proc "contextless" (ctx: ^system.Context) {
	image_memory = ctx.handles[op.ROOT_BOOT_IMAGE]
	address, status := system.memory_map(image_memory, {})
	if status != .Succeeded {
		fail("cannot map the boot image", status)
	}
	image = ([^]u8)(address)[:ctx.values[op.ROOT_VALUE_BOOT_IMAGE_SIZE]]
	size_status: call_outcome.Call_Outcome
	image_pages, size_status = system.memory_size(image_memory)
	if size_status != .Succeeded {
		fail("cannot read the size of the boot image", size_status)
	}
	system.log_fact(.Info, Root_Ready{image_modules = u64(len(system.image_entries(image)))})
	debug_image_take(ctx)
}

// boot_display_take maps the framebuffer for the boot display, and says if
// the machine has a screen, by the test that the compositor makes too
// (modus:screen_presence). With no screen, the boot display shows
// nothing and the start goes on.
boot_display_take :: proc "contextless" (ctx: ^system.Context) -> (present: bool) {
	pixels, map_status := system.memory_map(ctx.handles[op.ROOT_FRAMEBUFFER], {.Write})
	if !screen_presence.screen_present(map_status, ctx.values[op.ROOT_VALUE_WIDTH], ctx.values[op.ROOT_VALUE_HEIGHT]) {
		return false
	}
	screen = {
		pixels = ([^]graphics.Color)(pixels),
		width  = int(ctx.values[op.ROOT_VALUE_WIDTH]),
		height = int(ctx.values[op.ROOT_VALUE_HEIGHT]),
		stride = int(ctx.values[op.ROOT_VALUE_PIXELS_PER_LINE]),
	}
	screen_data.image = image
	screen_data.red_first = ctx.values[op.ROOT_VALUE_FORMAT] == u64(info.Pixel_Format.Red_Green_Blue_X)
	return true
}

// random_seed_make seeds the random generator of the system from the
// sources of the processor, and writes the facts of the seed.
random_seed_make :: proc "contextless" () {
	seed := random.entropy_gather(random.sources_of_the_processor(), &entropy_report)
	if !random.generator_seed(&process_generator, &seed, entropy_report.strength) {
		// BLAKE3 does not give 32 zero bytes in practice; if it does, root
		// says why it cannot start a process, instead of a stop at its
		// first draw.
		fail("the random seed of the system is 32 zero bytes: no process can get a seed", .Argument_Refused)
	}
	report := &entropy_report
	system.log_fact(.Info, Random_Seed_Made{rdseed_good = u64(report.rdseed_good), rdseed_refused = u64(report.rdseed_refused), rdrand_good = u64(report.rdrand_good), rdrand_refused = u64(report.rdrand_refused), jitter_samples = u64(report.jitter_samples), jitter_distinct = u64(report.jitter_distinct), strength = text_field(op.seed_strength_names[report.strength], 32), rdseed_presence = text_field(report.rdseed_present ? "present" : "absent", 8), rdrand_presence = text_field(report.rdrand_present ? "present" : "absent", 8)})
}

// replacement_table_create makes the replacement table of the machine,
// which this service writes and each process reads.
replacement_table_create :: proc "contextless" () {
	table: rawptr
	status: call_outcome.Call_Outcome
	replacement_memory, status = system.memory_create(1)
	if status == .Succeeded {
		table, status = system.memory_map(replacement_memory)
	}
	if status != .Succeeded {
		fail("cannot create the replacement table", status)
	}
	replacement_table = (^system.Replacement_Table)(table)
}

// input_start starts the input service with the ports and the interrupts
// of the PS/2 controller, the virtio tablet when the machine has one, and
// the input ring, which the compositor reads.
// A start policy asks for it: a failure of the start is its status, with
// one line. The kernel makes a device handle from its arguments and the
// rights of this service only, so a refusal of a device handle is a fault
// of this service, never an absent controller, and it stays `fail`: the
// input service finds that absence itself, at its first read of the status
// port, and stops with its line.
input_start :: proc "contextless" () -> call_outcome.Call_Outcome {
	show("the root service starts input", .Running, .Input)
	slot := part_place_take()
	if slot == nil {
		return .Budget_Or_Capacity_Exhausted
	}
	// The devices: this service closes its handles after the start.
	devices: [3]system.Handle
	defer {
		for handle in devices {
			if handle != 0 {
				system.close(handle)
			}
		}
	}
	device_requests := [3][3]u64{{u64(op.Device_Kind.Ports), 0x60, 5}, {u64(op.Device_Kind.Interrupt), 1, 0}, {u64(op.Device_Kind.Interrupt), 12, 0}}
	for request, index in device_requests {
		results, device_status := system.call(.Device_Create, u64(machine), request[0], request[1], request[2])
		if device_status != .Succeeded {
			fail("cannot create a device handle", device_status)
		}
		devices[index] = system.Handle(results[0])
	}
	context_grants: system.Context_Grants
	system.grant_put(&context_grants, input_context.GRANT_RING, {input_memory, {.Read, .Write}})
	system.grant_put(&context_grants, input_context.GRANT_PORTS, {devices[0], {}})
	system.grant_put(&context_grants, input_context.GRANT_KEYBOARD_INTERRUPT, {devices[1], {.Read}})
	system.grant_put(&context_grants, input_context.GRANT_MOUSE_INTERRUPT, {devices[2], {.Read}})
	input_name := role_holder_name(.Input)
	system.grant_put(&context_grants, op.CONTEXT_LOG, log_grant(start_grant_set_of(input_name)))
	// The virtio tablet, when the devices service classified one at its
	// place: an absolute pointer, which a window of a virtual machine moves
	// with no grab. With none, or when it cannot be armed, the input service
	// starts with the PS/2 controller only.
	tablet: Armed_Device
	tablet_armed := false
	tablet_place := pci.Place{device = pci.TABLET_DEVICE}
	if identity, found := classified_identity_at(tablet_place, .Input_Device); found {
		arm_status: call_outcome.Call_Outcome
		tablet, arm_status = device_arm(tablet_place, identity, INPUT_TABLET_LAYOUT, &context_grants)
		if arm_status == .Succeeded {
			tablet_armed = true
		} else {
			system.log_fact(.Warning, Input_Tablet_Arm_Failed{status = arm_status})
		}
	}
	defer device_arm_handles_close(&tablet)
	// The settings page, read-only: the input service reads the layout of
	// the keyboard there at each key.
	// With no settings page, no mapping and no bit of its range: the input
	// service reads nothing at the range.
	input_values: system.Context_Values
	input_mappings: [2]system.Mapping
	input_mapping_count := 0
	if settings_memory != 0 {
		input_mappings[input_mapping_count] = {memory = settings_memory, address = settings.PAGE_ADDRESS, first = 0, page_count = 1}
		input_mapping_count += 1
		system.range_mapped_put(&input_values, .Settings_Page)
	}
	fresh_bytes_page_give(slot, input_mappings[:], &input_mapping_count, &input_values)
	if context_refused(input_name, &context_grants, &input_values) {
		fresh_bytes_forget(slot)
		device_arm_undo(&tablet)
		return .Wrong_State
	}
	input_budget, input_budget_ok := budget_of(image_file_checked(input_name), input_name)
	if !input_budget_ok {
		fresh_bytes_forget(slot)
		device_arm_undo(&tablet)
		return .Budget_Or_Capacity_Exhausted
	}
	process, status := system.process_start(image_file_checked(input_name), input_name, context_grants.grants, random.values_with_seed(&process_generator, input_values.values), input_budget.amounts, input_mappings[:input_mapping_count], &prepared, load_source(), ready = &slot.ready)
	if status != .Succeeded {
		fresh_bytes_forget(slot)
		device_arm_undo(&tablet)
		system.log_fact(.Warning, Input_Start_Failed{status = status})
		return status
	}
	part_place_fill(slot, input_name, process)
	start_budget_note(slot, input_budget)
	if tablet_armed {
		device_arm_keep(slot, &tablet)
	}
	started_log(input_name, principals.MACHINE, false)
	return .Succeeded
}

// screen_absence_note records that the machine has no screen, and writes
// one line, once: at the start with no framebuffer, or when the compositor
// stopped by itself. This service starts no process in place of the
// console: which processes start with no screen is a decision of the start
// list (src/md/features/start_policy.md).
screen_absence_note :: proc "contextless" () {
	if screen_absent {
		return
	}
	screen_absent = true
	if no_screen_at_the_start {
		system.log_fact(.Warning, No_Screen{})
	} else {
		system.log_fact(.Warning, Compositor_Stopped{})
	}
}

// display_holder_start starts the holder of the role Display, the module
// that role_holder_name(.Display) names, with the framebuffer, the input
// ring and a new control ring from this service: the ring of an earlier
// holder can hold records that name handles of that holder only. Nothing
// here depends on the module of today: any module that fills the display
// contract gets the same context. A start policy asks for it by the role
// name "display": a failure is its status, with one line. With no screen it
// is refused, unless the start gives the size of a screen of memory: the
// holder then starts with no framebuffer, and draws into its own memory
// (src/md/features/screen_of_memory.md). A start list that asks for it on
// such a machine with no size gets Bad_State.
display_holder_start :: proc "contextless" (screen_of_memory: [2]u32 = {}) -> call_outcome.Call_Outcome {
	memory := screen_of_memory[0] != 0 && screen_of_memory[1] != 0
	if screen_absent && !memory || !screen_absent && memory {
		return .Wrong_State
	}
	// A console image has no window server: grid_terminal takes the screen
	// as the terminal of the console (renderer_terminal_start), never by
	// this procedure, which gives the context of a compositor.
	if console_renderer != .Desktop_Terminal {
		return .Wrong_State
	}
	// The address of the framebuffer of the firmware is in the boot record.
	// With no boot record, the address is 0: no page flip, and the GPU
	// whose BAR holds the screen is sized as any device.
	if _, inspect_status := system.call(.Inspect, u64(machine), u64(op.Inspect_Kind.Boot), 0, u64(uintptr(&screen_data.boot)), size_of(screen_data.boot)); inspect_status == .Succeeded {
		firmware_framebuffer_address = screen_data.boot.framebuffer_address
	}
	_ = gpu_driver_start()
	show("the root service starts the compositor", .Running, .Compositor)
	served := part_place_take()
	if served == nil {
		return .Budget_Or_Capacity_Exhausted
	}
	new_control_memory, new_control, status := system.ring_create()
	if status != .Succeeded {
		system.log_fact(.Warning, Compositor_Control_Ring_Failed{status = status})
		return status
	}
	if control_memory != 0 {
		system.ring_close(&control)
		system.close(control_memory)
	}
	control_memory, control = new_control_memory, new_control
	context_grants: system.Context_Grants
	// The two screen pages of the standard VGA and its registers, in place
	// of the framebuffer of the firmware: the compositor then puts each
	// frame on the screen by a page flip. A screen of memory has no
	// framebuffer and no display registers: the compositor finds no
	// framebuffer, and the size in its values.
	pages_memory, display_registers: system.Handle
	if !memory {
		pages_memory, display_registers = display_open(firmware_framebuffer_address, root_screen_values[0], root_screen_values[1], root_screen_values[2])
	}
	defer if pages_memory != 0 {
		system.close(pages_memory) // The compositor holds its own handle.
	}
	switch {
	case memory:
	case pages_memory != 0:
		system.grant_put(&context_grants, COMPOSITOR_GRANT_FRAMEBUFFER, {pages_memory, {.Read, .Write}})
		system.grant_put(&context_grants, COMPOSITOR_GRANT_DISPLAY_REGISTERS, {display_registers, {.Read, .Write}})
	case:
		system.grant_put(&context_grants, COMPOSITOR_GRANT_FRAMEBUFFER, {root_framebuffer, {.Read, .Write}})
	}
	system.grant_put(&context_grants, COMPOSITOR_GRANT_INPUT, {input_memory, {.Read, .Write}})
	system.grant_put(&context_grants, COMPOSITOR_GRANT_CONTROL, {control_memory, {.Read, .Write}})
	if gpu_client_ring_memory != 0 {
		system.grant_put(&context_grants, COMPOSITOR_GRANT_GPU_RING, {gpu_client_ring_memory, {.Read, .Write}})
		if gpu_device_started != nil && gpu_device_started.process != 0 {
			system.grant_put(&context_grants, COMPOSITOR_GRANT_GPU_PROCESS, {gpu_device_started.process, {.Read}})
		}
	}
	display_picker_grants_put(&context_grants) // powerbox_picker.odin
	display_name := role_holder_name(.Display)
	start_grant_set := start_grant_set_of(role_policy.grant_row_name_of_module(&role_holder_names, display_name))
	system.grant_put(&context_grants, op.CONTEXT_LOG, log_grant(start_grant_set))
	root_plan_read() // plan_values.odin
	values: system.Context_Values
	screen_values := root_screen_values
	if memory {
		start_size := screen_of_memory
		if root_plan_in_force.memory_screen_layer != .Contract_Default {
			start_size = {root_plan_in_force.memory_screen_start_width, root_plan_in_force.memory_screen_start_height}
		}
		// The width is the pixels of a line, and the format is 0: the
		// compositor reads no pixel of a device.
		screen_values = {u64(start_size[0]), u64(start_size[1]), u64(start_size[0]), 0}
		// The screen in force of the budgets: the budget of the compositor
		// and of each module with screen pictures pays them at this size.
		screen_of_memory_size = start_size
	}
	system.value_put(&values, COMPOSITOR_VALUE_WIDTH, screen_values[0])
	system.value_put(&values, COMPOSITOR_VALUE_HEIGHT, screen_values[1])
	system.value_put(&values, COMPOSITOR_VALUE_PIXELS_PER_LINE, screen_values[2])
	system.value_put(&values, COMPOSITOR_VALUE_FORMAT, screen_values[3])
	// The compositor is also a service (src/modules/system/compositor/exports.odin):
	// a service ring and its own file, as start() gives to a service. Its
	// values 0 to 3 are the screen, so the file is at values 4 and 5.
	// The file, the settings page, the font outlines, the script font set,
	// the date page, the fresh bytes page, the storage file, and the plan
	// values page.
	mappings: [9]system.Mapping
	mapping_count := 0
	for &item in system.image_entries(image) {
		if system.name_of(item.name[:]) == display_name && item.offset % system.PAGE_SIZE == 0 && item.offset <= u64(len(image)) && item.size <= u64(len(image)) - item.offset {
			file_mapping, given := image_entry_mapping(&item, isolated.FILE_ADDRESS)
			if !given {
				served^ = {}
				return .Argument_Refused
			}
			served.service_memory, served.service, status = system.ring_create()
			if status != .Succeeded {
				system.log_fact(.Warning, Compositor_Service_Ring_Failed{status = status})
				served^ = {}
				return status
			}
			system.grant_put(&context_grants, system.GRANT_SERVICE, {served.service_memory, {.Read, .Write}})
			system.value_put(&values, COMPOSITOR_VALUE_FILE_ADDRESS, isolated.FILE_ADDRESS)
			system.value_put(&values, COMPOSITOR_VALUE_FILE_SIZE, item.size)
			mappings[0] = file_mapping
			mapping_count = 1
			served.hash = item.hash
		}
	}
	text_settings_give(mappings[:], &mapping_count, &values, .Machine)
	date_page_give(mappings[:], &mapping_count, &values)
	fresh_bytes_page_give(served, mappings[:], &mapping_count, &values)
	measure_run_value_give(&values)
	// Set the start grant set before display_role_store_give so grant_for
	// sees the Store grant when opening the role store connection.
	served.start_grant_set = start_grant_set
	display_role_store_give(served, display_name, &context_grants, &values, mappings[:], &mapping_count)
	plan_values_page_give(served, display_name, mappings[:], &mapping_count, &values)
	if context_refused(display_name, &context_grants, &values) {
		display_holder_place_free(served)
		return .Wrong_State
	}
	// The compositor imports the drawing module: its load needs the boot
	// image as the source of its imports. Pass Start_Wiring so its `acts`
	// record output receives a wiring ring for wide-grant auditing.
	display_holder_load_error: module.Load_Error
	display_budget, display_budget_ok := budget_of(image_file_checked(display_name), display_name)
	if !display_budget_ok {
		display_holder_place_free(served)
		return .Budget_Or_Capacity_Exhausted
	}
	display_wiring: system.Start_Wiring
	display_holder, status = system.process_start(image_file_checked(display_name), display_name, context_grants.grants, random.values_with_seed(&process_generator, values.values), display_budget.amounts, mappings[:mapping_count], &prepared, load_source(), &display_holder_load_error, wiring = &display_wiring, ready = &served.ready)
	if status != .Succeeded {
		if display_holder_load_error.stage != u32(module.Load_Stage.None) {
			system.log_fact(.Error, Compositor_Load_Refused{})
			load_error_log(.Error, &display_holder_load_error)
		}
		system.log_fact(.Warning, Compositor_Start_Failed{status = status})
		display_holder = 0
		display_holder_place_free(served)
		return status
	}
	desktop_of_memory = memory
	if memory {
		system.log_fact(.Info, Compositor_On_Screen_Of_Memory{width = u64(screen_of_memory_size[0]), height = u64(screen_of_memory_size[1])})
	}
	served.process = display_holder
	served.process_slot, served.process_serial, _ = system.process_place(display_holder)
	session_table_record_slot(served)
	start_budget_note(served, display_budget)
	served.start_grant_set = start_grant_set
	served.wiring_memory = display_wiring.wiring_memory
	copy(served.name[:len(served.name) - 1], display_name)
	for &item in system.image_entries(image) {
		if system.name_of(item.name[:]) == display_name {
			served.module_offset = item.offset
			served.module_size = item.size
		}
	}
	if wiring_process != nil {
		wiring_register_process(served)
	}
	started_log(display_name, principals.MACHINE, false)
	powerbox_service_start() // powerbox_picker.odin
	return .Succeeded
}

// display_role_store_give gives the holder of the display the store of its
// role (src/md/features/module_settings.md, "The role store"), in the
// places of a private store: the edge of the bar, "do not disturb" and the
// other choices of the role survive a restart of the holder and a change of
// its module. With no storage service (no data disk), the holder runs with
// no store and draws with the defaults of its contract: one line says so.
display_role_store_give :: proc "contextless" (served: ^Started, display_name: string, context_grants: ^system.Context_Grants, values: ^system.Context_Values, mappings: []system.Mapping, mapping_count: ^int) {
	// connection_open names the store by its caller, so the place takes the
	// name of the holder first.
	copy(served.name[:len(served.name) - 1], display_name)
	open_refusal: [7]u64
	_, storage_service, ring_memory, region_memory, opened := connection_open(served, role_holder_name(.Storage), &open_refusal, u32(root_ring.Root_Command.Connect))
	if opened != .Succeeded {
		system.log_fact(.Warning, Display_Role_Store_Not_Given{outcome = opened})
		return
	}
	for &item in system.image_entries(image) {
		if is_role_holder(system.name_of(item.name[:]), .Storage) && item.offset % system.PAGE_SIZE == 0 && item.offset <= u64(len(image)) && item.size <= u64(len(image)) - item.offset && mapping_count^ < len(mappings) {
			mapping, given := image_entry_mapping(&item, storage.FILE_ADDRESS)
			if !given {
				system.log_fact(.Warning, Display_Role_Store_Not_Given{outcome = .Argument_Refused})
				return
			}
			mappings[mapping_count^] = mapping
			mapping_count^ += 1
			system.value_put(values, COMPOSITOR_VALUE_STORAGE_FILE_SIZE, item.size)
		}
	}
	system.grant_put(context_grants, system.GRANT_STORAGE_RING, {ring_memory, {.Read, .Write}})
	system.grant_put(context_grants, system.GRANT_STORAGE_REGION, {region_memory, {.Read, .Write}})
	system.grant_put(context_grants, system.GRANT_STORAGE_SERVICE, {storage_service.process, {.Read}})
}

// display_holder_place_free frees the place of a display holder that did not
// start, with its service ring.
display_holder_place_free :: proc "contextless" (served: ^Started) {
	if served.service.head != nil {
		system.ring_close(&served.service)
		system.close(served.service_memory)
	}
	served^ = {}
}

// display_holder_end forgets the display holder that stopped: no process gets a
// window until a start policy starts another one, and the boot display,
// on the page 0 of the framebuffer of the firmware, is on the screen again.
display_holder_end :: proc "contextless" () {
	display_holder = 0
	// Each window ring was a handle in the table of that compositor, and
	// died with it: a later Client_Remove for one would name a handle of
	// the next compositor. This clears the window of each disk process too,
	// as it is a place of the same table.
	for &item in started {
		item.client = 0
	}
	if display_registers_address != nil {
		bochs_display.page_show(display_registers_address, 0, display_screen_height)
	}
}

// Fresh display holder restart requested by principal_lock: the old holder
// stops as a root-asked stop, reap cleans up its handles and screen budget,
// and the next loop pass starts a fresh display holder before unlock opens.
display_holder_restart_due: bool
display_holder_restart_screen_of_memory: [2]u32

// display_holder_restart_request isolates display state at the end of a named
// session (src/md/features/several_principals.md, "The seat, and a display for
// each session"). When no surviving machine window remains attached to the
// display holder, it stops the display holder cleanly so the next loop pass
// starts a fresh instance. When a surviving machine window (such as the
// principal-0 console) still holds a display ring on this display holder, it
// sends `Session_Reset` instead so the compositor wipes clipboard,
// notifications, palette recents, and open menus without stranding that window.
display_holder_restart_request :: proc "contextless" () -> bool {
	if display_holder == 0 {
		return false
	}
	surviving_window := false
	for &item in started {
		if item.process != 0 && item.process != display_holder && item.client != 0 && !item.stop_asked_by_root_service {
			if item.principal == principals.MACHINE && system.name_of(item.name[:]) != "unlock" {
				surviving_window = true
				break
			}
		}
	}
	if surviving_window {
		_ = system.send(&control.commands, ring.Record{kind = u32(display.Control.Session_Reset)})
		return false
	}
	for &item in started {
		if item.process == display_holder {
			display_holder_restart_due = true
			display_holder_restart_screen_of_memory = desktop_of_memory ? screen_of_memory_size : {}
			item.stop_asked_by_root_service = true
			started_process_stop(&item)
			return true
		}
	}
	return false
}

// display_holder_restart_step starts a fresh display holder once the stopped
// holder from the previous session has been reaped.
display_holder_restart_step :: proc "contextless" () {
	if !display_holder_restart_due || display_holder != 0 {
		return
	}
	display_holder_restart_due = false
	size := display_holder_restart_screen_of_memory
	display_holder_restart_screen_of_memory = {}
	_ = display_holder_start(size)
}

// The places of the one wait of the loop, with each queue of each place
// (root_ring.root_wait_words): made by root_tables_start.
root_wait_set: system.Wait_Set

// root_loop_pass is one pass of the loop of this service: the control ring
// of the compositor, the root ring of each process, the answers of the
// services that it waits for, the reap of the processes that stopped, then
// one wait for the next event or deadline.
root_loop_pass :: proc "contextless" () {
	// The stop of a process is an event.
	wait := system.wait_begin(&root_wait_set)
	control_ring_serve()
	screen_budgets_drain() // screen_budgets.odin
	for &item in started {
		if item.process != 0 && item.requests.head != nil {
			root_ring_serve(&item)
		}
		if item.process != 0 && item.ready.mapped.head != nil {
			ready_ring_serve(&item) // budgets.odin
		}
	}
	// Before reap: an entropy service that answered and stopped still has
	// its answers in the ring.
	entropy_answers(&wait)
	reap()
	// After reap: a pass of settings that stopped lets a window of it start.
	settings_start_due_step() // text_settings.odin
	// After reap: the processes of a failed start policy are gone, and the
	// rescue can start (start_policy.odin).
	start_policy_step()
	// After the start policy: the read of the script font set starts when
	// the machine is usable (script_fonts.odin).
	script_fonts_step()
	// After reap: a stopped display holder from a session lock restarts fresh
	// before unlock opens on it.
	display_holder_restart_step()
	// After reap: a principal that is locked has a window of unlock.
	unlock_for_a_locked_principal()
	// After reap: a storage service that stopped ended its connections.
	disk_load_step(&wait)
	// After disk_load_step: an ended load or Cancelled return lets the next
	// script font step (cache fallback, resolved manifest, or disk cache
	// write) start immediately in the same pass while disk_processes_ring is
	// already registered in wait.
	script_fonts_step()
	persisted_tables_step()
	storage_reclaim_step(&wait) // principals.odin
	network_answers(&wait)
	wiring_request_step(&wait)
	devices_answers(&wait)
	principals_answers(&wait)
	powerbox_answers(&wait) // powerbox_picker.odin
	wide_grant_deadline := wide_grant_pass(&wait) // wide_grant_authority.odin
	// After wide_grant_pass: a settled lock-end flush can owe a storage key
	// erase that must register wait_room in this same pass.
	storage_erase_step(&wait) // principals.odin
	apps_pressure_step(&wait) // budgets.odin
	system.wait_records(&wait, &control.completions)
	for &item in started {
		if item.process != 0 && item.requests.head != nil {
			system.wait_records(&wait, &item.requests.commands)
		}
		if item.process != 0 && item.ready.mapped.head != nil {
			system.wait_records(&wait, &item.ready.mapped.commands)
		}
	}
	// The count of wait_words.odin keeps each list in the wait.
	root_wait_full_tell(&wait)
	// A load from the disk and a call for the disk grant table have a
	// deadline: the wait ends there, with or without an answer of the
	// storage service. The next read of the fresh bytes has one too, a
	// read of the entropy device in flight (entropy.odin), the hang
	// bound of a start policy that runs, and any in-flight request to
	// the delegated wiring service.
	system.wait_end(&wait, min(disk_load_deadline(), persisted_tables_deadline(), fresh_bytes_deadline, entropy_read_deadline_time(), start_policy_wake(), wiring_request_deadline(), screen_budgets_drain_wake(), picker_listing_deadline(), wide_grant_deadline))
}

// control_ring_serve answers the control ring of the compositor: a start
// or a stop from the desktop.
control_ring_serve :: proc "contextless" () {
	for record in root_receive(&control.completions, "the compositor") {
		control_word, known := enum_word.member_of_word(display.Control, u64(record.kind))
		if !known {
			system.log_fact(.Warning, Compositor_Record_Unknown{record_kind = u64(record.kind)})
			continue
		}
		switch control_word {
		case .Appearance_Next:
			settings_appearance_next_start() // text_settings.odin
		case .Keyboard_Layout_Set:
			if !settings_keyboard_layout_from_control(record.values) {
				system.log_fact(.Warning, Compositor_Record_Not_Taken{record_kind = u64(record.kind)})
			}
		case .Screen_Budget_Release:
			screen_budget_release(.Compositor, record.values[0], role_holder_name(.Display)) // screen_budgets.odin
		case .Wide_Grant_Screen_Answer:
			wide_grant_screen_answered(record.values) // wide_grant_authority.odin
		case .Wide_Grant_Revoke_Pressed:
			wide_grant_revoke_pressed(record.values)
		case .None, .Client_Add, .Client_Remove, .Palette_Provider_Add, .Palette_Provider_Remove, .Client_Started, .Settings_Raise, .Screen_Budget_Give, .Wide_Grant_Screen_Show, .Wide_Grant_Mark, .Session_Reset, .Memory_Pressure:
			// This service sends these to the compositor, and takes none
			// from it.
			system.log_fact(.Warning, Compositor_Record_Not_Taken{record_kind = u64(record.kind)})
		case .Start:
			// The desktop starts a process in the session that runs; values[4..6] must be 0.
			if record.values[4] != 0 || record.values[5] != 0 || record.values[6] != 0 {
				system.log_fact(.Warning, Compositor_Record_Not_Taken{record_kind = u64(record.kind)})
				continue
			}
			name := system.name_unpack({record.values[0], record.values[1], record.values[2], record.values[3]})
			// The name of the role, or of the module that holds it, reaches
			// the holder of Settings in force.
			if resolved, has_holder := role_target_resolve_strict(system.name_of(name[:])); has_holder && is_role_holder(resolved, .Settings) {
				settings_window_start(desktop_principal()) // text_settings.odin: waits for a pass that runs
			} else {
				// The desktop reads no completion: a start that the rule of
				// a module that runs once refuses writes its line here.
				desktop_refusal: [7]u64
				desktop_outcome := start(system.name_of(name[:]), desktop_principal(), refusal = &desktop_refusal)
				desktop_record := errors.completion_record(desktop_refusal)
				refused_process := module_name_field(system.name_of(name[:]))
				switch {
				case desktop_outcome == .Name_Already_Taken && desktop_record.unit == i64(errors.Unit.Processes) && desktop_record.value == module.PROCESSES_RUNS_RECORD_VALUE:
					system.log_fact(.Info, Desktop_Start_Refused_Runs_Once{refused_process = refused_process})
				case desktop_outcome == .Callee_Busy && desktop_record.unit == i64(errors.Unit.Processes) && desktop_record.value == module.PROCESSES_STOPS_RECORD_VALUE:
					system.log_fact(.Info, Desktop_Start_Refused_Once_Stops{refused_process = refused_process})
				}
			}
		case .Stop:
			for &item in started {
				if item.process != 0 && item.client == system.Handle(record.values[0]) && item.client_generation == record.tag {
					// A close of the window of unlock is a stop that this
					// service asked: it does not count toward the bound of
					// its restarts.
					if !item.is_terminal && system.name_of(item.name[:]) == "unlock" {
						unlock_stop_ask()
					}
					// The compositor sends this record only for a close of
					// the window by the principal: the mark comes before the
					// stop, so the start policy finds it when it sees the stop.
					principal_close_mark(&item)
					// The close of the window of a terminal closes its writer
					// too: the mark comes now, before any stop, so a writer
					// that stops itself when its terminal ends was closed.
					if item.is_terminal && item.writer != nil && item.writer.process != 0 {
						writer_state, _, _ := system.process_state(item.writer.process)
						if principal_closes.writer_close_marks(item.first_stop_ask, item.writer.first_stop_ask, writer_state == .Stopped) {
							principal_close_mark(item.writer)
						}
					}
					started_process_stop(&item)
				}
			}
		}
	}
}

// The pages that the budget of this service can still pay: at the last
// read, and the lowest count of each read. A read comes after each start
// of a process, when the budget of the process left this budget.
budget_pages_now: u64
budget_pages_lowest: u64 = max(u64)

budget_pages_note :: proc "contextless" () {
	if own, status := system.budget_read(); status == .Succeeded {
		budget_pages_now = own.pages
		budget_pages_lowest = min(budget_pages_lowest, own.pages)
	}
}

// started_log writes the fact of a start, with a terminal or not, and with
// the session of a named principal: "root: started notes, in the session
// of principal 1 \"alice\"".
started_log :: proc "contextless" (name: string, principal: u64, with_terminal: bool) {
	budget_pages_note()
	started_process := module_name_field(name)
	machine_principal := principal == principals.MACHINE
	switch {
	case machine_principal && !with_terminal:
		system.log_fact(.Info, Process_Started{started_process = started_process})
	case machine_principal && with_terminal:
		system.log_fact(.Info, Process_Started_With_Terminal{started_process = started_process})
	case !with_terminal:
		system.log_fact(.Info, Process_Started_In_Session{started_process = started_process, principal = principal, principal_name = text_field(principal_name(principal), 24)})
	case:
		system.log_fact(.Info, Process_Started_With_Terminal_In_Session{started_process = started_process, principal = principal, principal_name = text_field(principal_name(principal), 24)})
	}
}

// find gives the process with a name that this service started. A terminal
// has the name of no process.
find :: proc "contextless" (name: string) -> ^Started {
	for &item in started {
		if item.process != 0 && !item.is_terminal && system.name_of(item.name[:]) == name {
			return &item
		}
	}
	return nil
}

// find_for_principal finds a running non-terminal process with name belonging
// specifically to principal so a same-named process of another principal never
// shadows it.
find_for_principal :: proc "contextless" (name: string, principal: u64) -> ^Started {
	for &item in started {
		if item.process != 0 && !item.is_terminal && item.principal == principal && system.name_of(item.name[:]) == name {
			return &item
		}
	}
	return nil
}

// grants_held gives the grants of the start of a process that it still
// holds: a grant that was revoked from it is not a grant that it holds.
// The revocation names a grant of system.Root_Grant; the machine is one
// handle, so its revocation ends each right of the machine.
grants_held :: proc "contextless" (item: ^Started) -> bit_set[Grant] {
	held := item.start_grant_set.grants
	if .Machine in item.revoked {
		held -= {.Inspect, .Stop, .Schedule, .Counters}
	}
	if .Image in item.revoked {
		held -= {.Image}
	}
	if .Log_Records in item.revoked {
		held -= {.Log_Records}
	}
	if .Store in item.revoked {
		held -= {.Store}
	}
	if .Network in item.revoked {
		held -= {.Network}
	}
	if .Acts_For_Principal in item.revoked {
		held -= {.Acts_For_Principal}
	}
	if .History in item.revoked {
		held -= {.History_Store}
	}
	if .Palette in item.revoked {
		held -= {.Palette}
	}
	return held
}

// debug_refusing_grant says if a grant of a process refuses the debug
// access to it for a caller, and which one. A debugger acts with each
// handle of the process that it debugs, and reads each byte of it: the
// right Debug on a process is each grant of that process. So the rule is
// one comparison of two sets of grants, with no name of a process in it:
//
// - each grant that this service gave the process at its start
//   (Started.start_grant_set) is a grant that the caller holds itself and that was not
//   revoked from it (grants_held): the caller then gains nothing that this
//   service did not give it;
// - a grant refuses the debug access for each caller when what it reaches
//   belongs to that one process (GRANTS_OF_ONE_PROCESS): the same grant of
//   the caller reaches another thing, so two holders of the grant do not
//   hold the same thing.
//
// What follows, with no list: a process with no grant can be debugged, and
// a process whose grants reach only what the caller reaches by the same
// grants (the machine, the boot image); a service, a device service, the
// compositor, a terminal, and a process with a private store, an endpoint
// of the network, a terminal or a device cannot.
// The rule reads the state of the process that runs, so it holds for a
// process that came from a disk as for one of the boot image.
//
// A window is not a grant: each process with no terminal has one. The
// debugger of a process draws in its window and reads the input that the
// compositor sends to it.
debug_refusing_grant :: proc "contextless" (caller: ^Started, target: ^Started) -> (grant: Grant, refuses: bool) {
	held := grants_held(caller)
	for candidate in Grant {
		if candidate in target.start_grant_set.grants && (candidate in GRANTS_OF_ONE_PROCESS || candidate not_in held) {
			return candidate, true
		}
	}
	return .Root_Ring, false
}

// The grants that refuse the debug access for each caller: what the grant
// reaches belongs to the one process that holds it, so two holders of the
// grant do not hold the same thing.
// - Serve: a service holds what its callers lent it and what it keeps for
//   them;
// - Terminal: a terminal of its own, with the keys typed in it;
// - Store, History_Store: a store of its own. A caller that acts for the
//   principal reads each store of that principal, and writes only its own:
//   through the registers of the process, a debugger would write the store
//   of the process;
// - Data_Disk, Scratch_Disk, Network_Device, Sound_Device: a device service
//   that this service started for the process alone, and its ring;
// - Network: an endpoint names its own remote and its own ports;
// - Connect: the services that a process can connect to are its own list;
// - Principals: a ring of its own, and the records of the principals;
// - Tpm: the ring and the region of the TPM service, which hold the
//   machine key during a request;
// - Debugger: a ring of its own, and the debuggings of its callers;
// - System_Part: handles that no other grant names;
// - Versions_Erase: the versions of the objects of its own store;
// - Remote_Clients: a connection for a row of the client table acts for the
//   principal of that row, which is not the principal of the caller;
// - Start_Policy: a root ring that starts and stops the processes of the
//   machine, which no caller holds;
// - Screen_Capture: the copy of the screen and the input of the desktop,
//   which show and drive each window of the principal in front;
// - Plans: the roles page, which names the holders of the roles of the
//   machine;
// - Read_Only_Trees: read-only image-tree subtrees granted to one process on
//   its storage connection.
// Each other grant reaches one thing that each of its holders reaches: the
// machine by its rights, the boot image, the debug image, the replacement
// table, the settings page, the date page, the records of the log, the
// commands of the root ring.
GRANTS_OF_ONE_PROCESS :: bit_set[Grant]{.Serve, .Terminal, .Store, .History_Store, .Data_Disk, .Scratch_Disk, .Network_Device, .Sound_Device, .Network, .Connect, .Principals, .Tpm, .Debugger, .System_Part, .Versions_Erase, .Remote_Clients, .Start_Policy, .Screen_Capture, .Plans, .Read_Only_Trees}

// debug gives the debugger service the handle of the process with a name,
// with the right Debug and no other, on behalf of one of its callers:
// debug access is a handle to one process, and the principal grants it.
// `holder` is the debugger service, which sent the command;
// `connection_ring` is the call ring of one of its connections, as the
// service names it: this service made that connection, so it knows the
// caller, and the service cannot name a process that is not one of its
// callers. values is the completion of Root_Command.Debug: the handle,
// then the hash of the file of the process, then its principal. A refusal
// writes its error record there.
//
// The rule is applied to the caller, not to the service:
//
// - the caller acts for the principal whose session runs the process: the
//   grant Acts_For_Principal, not revoked, and the same principal. So a
//   process of the machine does not debug a process of a named principal,
//   and a process of one principal does not debug a process of another;
// - no grant of the process refuses (debug_refusing_grant).
//
// This service records the grant of the caller (`debug` in Grants) and can
// revoke it: the kernel then ends the handle, and the debugging with it.
// The handle also ends when the connection of the caller to the service
// ends, and when the caller stops.
//
// With `end`, the service says that it ended the debugging of the process
// for that caller: this service forgets the debug access (debug_end).
//
// Nothing_Has_That_Name: the ring names no connection of the service, no
// process has the name, or the service debugs no process of the name for
// the caller (end). Grant_Or_Right_Missing: a grant of the process refuses,
// the process is the caller or the service, the caller does not act for the
// principal of the process, or the grant debug was revoked from it.
// Callee_Busy: another caller debugs the process.
debug :: proc "contextless" (holder: ^Started, name: string, connection_ring: u64, end: bool, values: ^[7]u64) -> call_outcome.Call_Outcome {
	kind := u32(root_ring.Root_Command.Debug)
	caller, caller_principal, caller_row := debug_caller_of(holder, connection_ring)
	if caller == nil {
		return root_ring.refuse(values, .Nothing_Has_That_Name, kind, .Absent, .Connections, 2)
	}
	// The service ended the debugging of the process for this caller: this
	// service forgets the debug access, and another caller can ask for it.
	// Each process with the name that the service debugs for this caller
	// ends, not the first with the name: a replay (Debug_Start) has the
	// name of the process that was recorded.
	if end {
		ended: u64
		found := false
		for &item in started {
			if item.process != 0 && !item.is_terminal && system.name_of(item.name[:]) == name && item.debugger == holder && item.debug_for == caller && item.debug_for_row == caller_row {
				ended += debug_end(&item)
				found = true
			}
		}
		if !found {
			return root_ring.refuse(values, .Nothing_Has_That_Name, kind, .Absent, .Debugged_Processes, 1)
		}
		values[0] = ended
		system.log_fact(.Info, Debugging_Ended{debugger = module_name_field(system.name_of(holder.name[:])), target = module_name_field(name), caller = module_name_field(system.name_of(caller.name[:]))})
		return .Succeeded
	}
	// The grants of the caller first: a caller with no grant learns
	// nothing of the name.
	if .Debug in caller.revoked {
		return root_ring.refuse(values, .Grant_Or_Right_Missing, kind, .No_Grant, .Debug_Access, 1)
	}
	if .Acts_For_Principal not_in grants_held(caller) {
		return root_ring.refuse(values, .Grant_Or_Right_Missing, kind, .No_Grant, .Acts_For_Principal, 1)
	}
	target := find(name)
	if target == nil {
		return root_ring.refuse(values, .Nothing_Has_That_Name, kind, .Absent, .Processes, 1)
	}
	if target == caller || target == holder {
		return root_ring.refuse(values, .Grant_Or_Right_Missing, kind, .No_Grant, .Debug_Access, 1)
	}
	if target.principal != caller_principal {
		return root_ring.refuse(values, .Grant_Or_Right_Missing, kind, .No_Grant, .Acts_For_Principal, 1)
	}
	if grant, refuses := debug_refusing_grant(caller, target); refuses {
		system.log_fact(.Info, Debug_Access_Refused{caller = module_name_field(system.name_of(caller.name[:])), target = module_name_field(name), grant = text_field(start_grant.GRANT_NAMES[grant], 24)})
		return root_ring.refuse(values, .Grant_Or_Right_Missing, kind, .No_Grant, .Debug_Access, 1, 0, 0, 1 + i64(grant))
	}
	// One debugger for one process: the kernel has the same rule. The place
	// frees when the other caller ends its debugging.
	if target.debugger != nil && (target.debugger != holder || target.debug_for != caller || target.debug_for_row != caller_row) {
		return root_ring.refuse(values, .Callee_Busy, kind, .Full, .Debugged_Processes, 1, 0, 1)
	}
	return debug_give(holder, caller, caller_principal, caller_row, target, name, kind, values)
}

// debuggable gives the name of the next process, from a place of the table
// of the started processes, whose debug access debug would give to the
// caller of the debugger service with this call ring: the same checks, in
// the same order, with no handle given and nothing recorded. So the list of
// a debugger window and its attach never disagree. A process that another
// caller debugs is listed: its attach says that it is taken. values is the
// completion: the packed name and the place after it, or zeros when no
// process is left (src/md/features/debugger_window.md, "The list of the
// processes").
debuggable :: proc "contextless" (holder: ^Started, command: [7]u64, values: ^[7]u64) -> call_outcome.Call_Outcome {
	kind := u32(root_ring.Root_Command.Debuggable)
	place, border, refusal := root_ring.debuggable_border(command)
	if border != .Succeeded {
		values^ = refusal
		return border
	}
	caller, caller_principal, _ := debug_caller_of(holder, command[4])
	if caller == nil {
		return root_ring.refuse(values, .Nothing_Has_That_Name, kind, .Absent, .Connections, 2)
	}
	// The grants of the caller first: a caller with no grant learns no
	// name.
	if .Debug in caller.revoked {
		return root_ring.refuse(values, .Grant_Or_Right_Missing, kind, .No_Grant, .Debug_Access, 1)
	}
	if .Acts_For_Principal not_in grants_held(caller) {
		return root_ring.refuse(values, .Grant_Or_Right_Missing, kind, .No_Grant, .Acts_For_Principal, 1)
	}
	values^ = {}
	// The place comes from another process: a place past the table ends
	// the search, whatever its size.
	if place >= u64(len(started)) {
		return .Succeeded
	}
	for index in int(place) ..< len(started) {
		target := &started[index]
		// The checks of debug, past the name: find skips a free place and a
		// terminal.
		if target.process == 0 || target.is_terminal || target == caller || target == holder || target.principal != caller_principal {
			continue
		}
		if _, refuses := debug_refusing_grant(caller, target); refuses {
			continue
		}
		// debug names a process by its name, and takes the first process
		// with it: a later process with the same name is not the one that
		// an attach reaches, and the name is listed once. find runs only
		// for a process that passed the rule, so the walk stays one pass
		// for a caller that can debug few processes.
		// A name of zeros ends the list for the reader: a process with no
		// name is not listed, and an attach cannot name it.
		name := system.name_of(target.name[:])
		if name == "" || find(name) != target {
			continue
		}
		packed := system.name_pack(name)
		values^ = {packed[0], packed[1], packed[2], packed[3], u64(index) + 1, 0, 0}
		return .Succeeded
	}
	return .Succeeded
}

// debug_caller_of gives the caller of the debugger service whose connection
// has this call ring, the principal that it acts for through that
// connection, and the row of the client table of that connection. A
// connection of `remote` for a row of the client table acts for the
// principal of the row, not for the session of `remote`. nil: the ring
// names no connection of the service.
debug_caller_of :: proc "contextless" (holder: ^Started, connection_ring: u64) -> (caller: ^Started, caller_principal: u64, caller_row: int) {
	for &connection in connections {
		if connection.caller != nil && connection.service == holder && !connection.history && u64(connection.ring) == connection_ring {
			caller = connection.caller
			caller_principal = connection_principal(&connection)
			caller_row = connection.client.place
		}
	}
	return caller, caller_principal, caller_row
}

// debug_give gives the debugger service the handle of a process with the
// right Debug and no other, for a caller, and records the debug access.
// values is the completion: the handle, the hash of the file of the
// process, its principal. kind names the command of a refusal.
debug_give :: proc "contextless" (holder: ^Started, caller: ^Started, caller_principal: u64, caller_row: int, target: ^Started, name: string, kind: u32, values: ^[7]u64) -> call_outcome.Call_Outcome {
	given, status := system.give(holder.requests_memory, target.process, {.Debug})
	if status != .Succeeded {
		return kernel_refused(values, kind, status)
	}
	target.debugger = holder
	target.debug_for = caller
	target.debug_for_row = caller_row
	caller.granted += {.Debug}
	hash := transmute([4]u64)target.hash
	values^ = {u64(given), hash[0], hash[1], hash[2], hash[3], target.principal, 0}
	system.log_fact(.Info, Debug_Right_Given{debugger = module_name_field(system.name_of(holder.name[:])), target = module_name_field(name), caller = module_name_field(system.name_of(caller.name[:])), principal = caller_principal})
	return .Succeeded
}

// debug_end ends the debug access to one process: the handle that the
// debugger service received ends there, and the kernel ends the debugging
// of the process with its last handle. The caller keeps the grant `debug`
// only while the service debugs another process for it. It gives the count
// of the holdings that ended.
debug_end :: proc "contextless" (target: ^Started) -> (count: u64) {
	// A process held before its first instruction runs at the end of its
	// debugging, as each thread that a debugger held does. A held replay
	// stops: it has no context of its own to run with.
	if target.held_entry != 0 {
		if target.held_for_replay {
			target.held_entry = 0
			started_process_stop(target)
		} else {
			_ = held_process_release(target)
		}
	}
	holder, caller := target.debugger, target.debug_for
	target.debugger, target.debug_for, target.debug_for_row = nil, nil, 0
	// The connection to the store of the debug object is a part of the
	// debug access, and ends with it.
	debug_store_end(target)
	if holder != nil && holder.process != 0 && target.process != 0 {
		count, _ = system.handle_revoke(target.process, holder.process)
	}
	if caller == nil {
		return count
	}
	for &other in started {
		if other.process != 0 && other.debug_for == caller {
			return count
		}
	}
	caller.granted -= {.Debug}
	return count
}

// revoke ends one grant of a process that runs: access is never given for
// ever, and each grant can be revoked. Each grant
// here is a handle that this service keeps: the handle of the process came
// from it, and the kernel ends what came from it in that process
// (Handle_Revoke). What the process gave to other processes ends too.
// values is the completion of Root_Command.Revoke.
revoke :: proc "contextless" (caller: ^Started, tag: u32, name: string, grant: u64, values: ^[7]u64) -> (outcome: call_outcome.Call_Outcome, held: bool) {
	outcome, held = revoke_grant(caller, tag, name, grant, values)
	if outcome == .Succeeded && !held {
		target := grants_manage_only(caller) ? find_for_principal(name, caller.principal) : find(name)
		if target != nil {
			debug_check_again(target)
		}
	}
	return outcome, held
}

// debug_check_again ends each debugging that runs for a caller and that
// the rule no longer gives it, after a grant of the caller was revoked: a
// grant that the caller lost must not stay in its hands through the
// registers of a process that holds it. The process is given back as on a
// detach: the kernel resumes each thread that the debugger held. The end
// needs nothing of the caller, so a caller that lost the grant to act for
// the principal leaves no thread stopped.
debug_check_again :: proc "contextless" (caller: ^Started) {
	for &other in started {
		if other.process == 0 || other.debug_for != caller {
			continue
		}
		_, refuses := debug_refusing_grant(caller, &other)
		if refuses || .Acts_For_Principal not_in grants_held(caller) {
			debug_end(&other)
			system.log_fact(.Info, Debugging_Ended_After_Revocation{target = module_name_field(system.name_of(other.name[:])), caller = module_name_field(system.name_of(caller.name[:]))})
		}
	}
}

// revoke_grant is revoke, before the check of the debuggings of the
// process.
revoke_grant :: proc "contextless" (caller: ^Started, tag: u32, name: string, grant: u64, values: ^[7]u64) -> (outcome: call_outcome.Call_Outcome, held: bool) {
	kind := u32(root_ring.Root_Command.Revoke)
	item := grants_manage_only(caller) ? find_for_principal(name, caller.principal) : find(name)
	if item == nil {
		return root_ring.refuse(values, .Nothing_Has_That_Name, kind, .Absent, .Processes, 1), false
	}
	which, known := enum_word.member_of_word(system.Root_Grant, grant)
	if !known {
		return root_ring.refuse(values, .Argument_Refused, kind, .Bad_Value, .None, 2, i64(min(grant, 1 << 62)), i64(max(system.Root_Grant))), false
	}
	if which not_in item.granted {
		return root_ring.refuse(values, .Nothing_Has_That_Name, kind, .Absent, .Grants, 2), false
	}
	handle: system.Handle
	switch which {
	case .Store:
		// The store is data of the storage service: the root service tells it
		// on its service ring that the grant of each connection changed.
		// Each Grant record must fit before anything changes, as for
		// Acts_For_Principal: else the revocation is refused and nothing
		// changes.
		if grant_room_short(item, .Store) != nil {
			return root_ring.refuse(values, .Callee_Busy, kind, .Busy, .Requests), false
		}
		count: u64
		for &connection in connections {
			if !revoked_connection(&connection, item, .Store) {
				continue
			}
			// The amount ends, and the grant to erase versions with it, as it
			// is a right over the store; the principal and the flag to act for
			// it stay.
			kept := grant_for(item, connection.service) &~ (isolated.CALLER_AMOUNT_MASK | isolated.CALLER_ERASES_VERSIONS)
			if system.send(&connection.service.service.commands, ring.Record{kind = u32(isolated.Service_Command.Grant), tag = connection.serial, values = {0 = u64(connection.ring), 6 = kept}}) {
				count += 1
			}
		}
		item.granted -= {which}
		item.revoked += {which}
		values[0] = count
		system.log_fact(.Info, Grant_Revoked_Connections{holder = module_name_field(name), grant = text_field(system.root_grant_names[which], 24), connections = count})
		return .Succeeded, false
	case .Acts_For_Principal:
		// The grant is data of each service that the process is connected
		// to: the root service tells each one that the grant of the
		// connection changed. A new connection has no grant to act for the
		// principal either (grant_for).
		// A connection whose new grant does not reach its service would keep
		// the grant to act for the principal, and with it the whole log,
		// while the record of this service says that the grant is revoked.
		// So each service ring must hold each Grant record before anything
		// changes; else the revocation is refused and nothing changes. This
		// service is the one writer of a service ring, so the room cannot
		// shrink between the check and the sends.
		if service := grant_room_short(item, .All); service != nil {
			system.log_fact(.Warning, Acts_For_Principal_Revocation_Refused{holder = module_name_field(name), service = module_name_field(system.name_of(service.name[:]))})
			return root_ring.refuse(values, .Callee_Busy, kind, .Busy, .Requests), false
		}
		item.granted -= {which}
		item.revoked += {which}
		count: u64
		for &connection in connections {
			if connection.caller != item {
				continue
			}
			if system.send(&connection.service.service.commands, ring.Record{kind = u32(isolated.Service_Command.Grant), tag = connection.serial, values = {0 = u64(connection.ring), 6 = connection_grant(&connection)}}) {
				count += 1
			}
		}
		values[0] = count
		system.log_fact(.Info, Grant_Revoked_Connections{holder = module_name_field(name), grant = text_field(system.root_grant_names[which], 24), connections = count})
		return .Succeeded, false
	case .History:
		// The store of the history is data of the storage service, as the
		// private store: the storage service ends the grant of the
		// connection, and the process keeps its history in its memory only.
		// Each Grant record must fit before anything changes.
		if grant_room_short(item, .History) != nil {
			return root_ring.refuse(values, .Callee_Busy, kind, .Busy, .Requests), false
		}
		item.granted -= {which}
		item.revoked += {which}
		count: u64
		for &connection in connections {
			if !revoked_connection(&connection, item, .History) {
				continue
			}
			if system.send(&connection.service.service.commands, ring.Record{kind = u32(isolated.Service_Command.Grant), tag = connection.serial, values = {0 = u64(connection.ring), 6 = isolated.caller_grant_make(0, item.principal, false)}}) {
				count += 1
			}
		}
		values[0] = count
		system.log_fact(.Info, Grant_Revoked_Connections{holder = module_name_field(name), grant = text_field(system.root_grant_names[which], 24), connections = count})
		return .Succeeded, false
	case .Network:
		// The endpoint is data of the network service, as a store is data of
		// the storage service: the network service ends the grant.
		count := endpoint_revoke(item)
		item.granted -= {which}
		item.revoked += {which}
		values[0] = count
		system.log_fact(.Info, Grant_Revoked_Endpoints{holder = module_name_field(name), endpoints = count})
		return .Succeeded, false
	case .Debug:
		// One handle for each process that the command Debug named for
		// this caller: each one ends in the debugger service, and the
		// kernel ends the debugging of that process with its last handle.
		count: u64
		for &other in started {
			if other.process == 0 || other.debug_for != item {
				continue
			}
			count += debug_end(&other)
		}
		item.granted -= {which}
		item.revoked += {which}
		values[0] = count
		system.log_fact(.Info, Grant_Revoked_Holdings{holder = module_name_field(name), grant = text_field(system.root_grant_names[which], 24), holdings = count})
		return .Succeeded, false
	case .Palette:
		// The table and the ring end in the process, and the compositor
		// unmaps its side: the palette keeps the modules and the windows.
		count := palette_provider_end(item, true)
		item.granted -= {which}
		item.revoked += {which}
		values[0] = count
		system.log_fact(.Info, Grant_Revoked_Holdings{holder = module_name_field(name), grant = text_field(system.root_grant_names[which], 24), holdings = count})
		return .Succeeded, false
	case .Wirings:
		// Each wiring that the process asked for ends with the end word
		// Revoked in the delegated wiring service; the process can ask for
		// new ones, as a revocation ends what was given and not the right
		// to ask.
		return wirings_revoke_begin(caller, item, tag, values)
	case .Log:
		handle = system.context_record().handles[op.CONTEXT_LOG]
	case .Machine:
		handle = machine
	case .Image:
		handle = image_memory
	case .Log_Records:
		handle = system.context_record().handles[op.ROOT_LOG_RECORDS]
	}
	count, revoke_status := system.handle_revoke(handle, item.process)
	if revoke_status != .Succeeded {
		return kernel_refused(values, kind, revoke_status), false
	}
	item.granted -= {which}
	item.revoked += {which}
	values[0] = count
	system.log_fact(.Info, Grant_Revoked_Holdings{holder = module_name_field(name), grant = text_field(system.root_grant_names[which], 24), holdings = count})
	return .Succeeded, false
}

// Tight startup grace bound (milliseconds) for a freshly started service to
// complete its first ring_open(..., receive_handles = true). Once ready^ is
// true, no retry runs so a live service that unmaps its ring cannot stall root.
SERVICE_RING_STARTUP_GRACE_MS :: 200

// give_through_service_ring gives a handle to a service through a ring that
// the service opens with Receive_Handles at its start. Retries Wrong_State
// (No_Target) only while !ready^ (freshly started) within
// SERVICE_RING_STARTUP_GRACE_MS, failing immediately if the service stops or
// refuses consent (Grant_Or_Right_Missing).
give_through_service_ring :: proc "contextless" (target_process, ring_memory, handle: system.Handle, rights: system.Rights, ready: ^bool) -> (given: system.Handle, status: call_outcome.Call_Outcome) {
	given, status = system.give(ring_memory, handle, rights)
	if status == .Succeeded {
		ready^ = true
		return given, .Succeeded
	}
	if status != .Wrong_State || ready^ {
		return 0, status
	}
	deadline := system.time() + SERVICE_RING_STARTUP_GRACE_MS
	for system.time() < deadline {
		if target_process != 0 {
			if state, _, _ := system.process_state(target_process); state == .Stopped || state == .None {
				return 0, .Wrong_State
			}
		}
		system.sleep(system.time() + 1)
		given, status = system.give(ring_memory, handle, rights)
		if status == .Succeeded {
			ready^ = true
			return given, .Succeeded
		}
		if status != .Wrong_State {
			return 0, status
		}
	}
	return 0, status
}

// The palette provider (docs/CONSOLE.md, "8. The palette provider"): the one
// process that gives the palette of the desktop entries of its own. This
// service keeps a handle of the entry table and of the ring, so that a
// revocation ends what the provider holds of them.
palette_provider: ^Started // nil: no provider.
palette_table_memory, palette_ring_memory: system.Handle
palette_table_in_display_holder, palette_ring_in_display_holder: system.Handle

// palette_provide makes a process with the grant Palette the palette
// provider: a new entry table and a new ring, which the process and the
// compositor receive. The process gets the table with Write; the
// compositor gets it with Read only, and learns of both on its control
// ring. values is the completion of Root_Command.Palette_Provide.
palette_provide :: proc "contextless" (caller: ^Started, values: ^[7]u64) -> call_outcome.Call_Outcome {
	kind := u32(root_ring.Root_Command.Palette_Provide)
	if .Palette not_in caller.start_grant_set.grants || .Palette in caller.revoked {
		values^ = root_ring.sender_refusal(.Palette_Provide)
		return .Grant_Or_Right_Missing
	}
	if palette_provider != nil {
		return root_ring.refuse(values, .Name_Already_Taken, kind, .Exists, .Processes)
	}
	status: call_outcome.Call_Outcome
	initial_pages, pages_ok := palette_table.table_pages_for(palette_table.INITIAL_ENTRY_CAPACITY)
	if !pages_ok {
		// The constants of the table give no count of pages: a fault of
		// this service, which no caller can change.
		return root_ring.refuse(values, .Callee_Unavailable, kind, .Refused)
	}
	palette_table_memory, status = system.memory_create(initial_pages)
	if status != .Succeeded {
		return kernel_refused(values, kind, status)
	}
	palette_ring_memory, status = system.memory_create(ring.PAGE_COUNT)
	given_table, given_ring: system.Handle
	if status == .Succeeded {
		palette_table_in_display_holder, status = system.give(display_holder, palette_table_memory, {.Read})
	}
	if status == .Succeeded {
		palette_ring_in_display_holder, status = system.give(display_holder, palette_ring_memory, {.Read, .Write})
	}
	if status == .Succeeded {
		given_table, status = system.give(caller.requests_memory, palette_table_memory, {.Read, .Write})
	}
	if status == .Succeeded {
		given_ring, status = system.give(caller.requests_memory, palette_ring_memory, {.Read, .Write})
	}
	if status != .Succeeded {
		system.close(palette_table_memory)
		if palette_ring_memory != 0 {
			system.close(palette_ring_memory)
		}
		palette_table_memory, palette_ring_memory = 0, 0
		return kernel_refused(values, kind, status)
	}
	palette_provider = caller
	caller.granted += {.Palette}
	values^ = {0 = u64(given_table), 1 = u64(given_ring)}
	system.send(&control.commands, ring.Record{kind = u32(display.Control.Palette_Provider_Add), values = {0 = u64(palette_ring_in_display_holder), 1 = u64(palette_table_in_display_holder)}})
	system.log_fact(.Info, Palette_Provider_Set{provider = module_name_field(system.name_of(caller.name[:]))})
	return .Succeeded
}

// palette_provider_end ends the palette provider: the compositor unmaps
// the table and the ring. With revoke, each handle and each mapping of
// the two objects ends in the process, which runs on; without, the process
// stopped. It gives the count of the holdings that ended.
palette_provider_end :: proc "contextless" (item: ^Started, revoke: bool) -> (count: u64) {
	if palette_provider != item {
		return 0
	}
	if revoke {
		for handle in ([2]system.Handle{palette_table_memory, palette_ring_memory}) {
			ended, _ := system.handle_revoke(handle, item.process)
			count += ended
		}
	}
	system.send(&control.commands, ring.Record{kind = u32(display.Control.Palette_Provider_Remove), values = {0 = u64(palette_ring_in_display_holder), 1 = u64(palette_table_in_display_holder)}})
	system.close(palette_table_memory)
	system.close(palette_ring_memory)
	palette_provider = nil
	palette_table_memory, palette_ring_memory = 0, 0
	system.log_fact(.Info, Palette_Provider_Absent{})
	return count
}

// terminal_start starts the terminal of a process that runs, by the
// renderer that the boot image chose (role_holders.odin): a window of the
// desktop, or a renderer that draws no window.
terminal_start :: proc "contextless" (view: ^Started, writer: ^Started, ring_memory, text_memory: system.Handle) -> call_outcome.Call_Outcome {
	switch console_renderer {
	case .Desktop_Terminal:
		return window_terminal_start(view, writer, ring_memory, text_memory)
	case .Serial_Terminal, .Grid_Terminal, .Dom_Terminal:
		return renderer_terminal_start(view, writer, ring_memory, text_memory)
	}
	return .Wrong_State
}

// renderer_terminal_start starts the terminal of a process when the
// terminal draws no window (src/md/features/console_renderers.md, "The
// context of a renderer"): serial_terminal or dom_terminal with the ports
// of the second serial port, or grid_terminal with the framebuffer and the input ring,
// which it reads in place of the compositor. Each receives the terminal
// ring, the text region with the right Read, and a handle that reads the
// state of the process, and nothing of the start grant set of the process.
//
// One renderer runs at a time, and only the module of the renderer that
// the image chose: a second one, or a module that a plan named, never gets
// COM2 or the framebuffer (role_policy.console_renderer_start_check).
renderer_terminal_start :: proc "contextless" (view: ^Started, writer: ^Started, ring_memory, text_memory: system.Handle) -> call_outcome.Call_Outcome {
	view^ = {}
	terminal_name := role_holder_name(.Terminal)
	running := console_renderer_view != nil && console_renderer_view.process != 0
	switch role_policy.console_renderer_start_check(console_renderer, terminal_name, running) {
	case .None:
	case .Desktop_Terminal, .Holder_Is_Not_The_Renderer:
		system.log_fact(.Warning, Console_Renderer_Refused_Holder{refused_process = module_name_field(terminal_name)})
		return .Argument_Refused
	case .Renderer_Running:
		system.log_fact(.Warning, Console_Renderer_Refused_Running{refused_process = module_name_field(terminal_name)})
		return .Wrong_State
	}
	start_grant_set := start_grant_set_of(terminal_name)
	columns, rows, _ := start_grant_set_terminal(&writer.start_grant_set)
	handles := terminal.Renderer_Handles{ring = ring_memory, text = text_memory, writer = writer.process, log = log_grant(start_grant_set)}
	screen_size: terminal.Renderer_Screen
	// The renderer holds its own handle of the ports after its start.
	serial_ports: system.Handle
	defer if serial_ports != 0 {
		system.close(serial_ports)
	}
	switch console_renderer {
	case .Desktop_Terminal:
		return .Wrong_State
	case .Serial_Terminal, .Dom_Terminal:
		results, ports_status := system.call(.Device_Create, u64(machine), u64(op.Device_Kind.Ports), terminal.SERIAL_PORT_FIRST, terminal.SERIAL_PORT_COUNT)
		if ports_status != .Succeeded {
			return ports_status
		}
		serial_ports = system.Handle(results[0])
		handles.device = {serial_ports, {}}
	case .Grid_Terminal:
		if screen_absent {
			return .Wrong_State
		}
		handles.device = {root_framebuffer, {.Read, .Write}}
		handles.input = {input_memory, {.Read, .Write}}
		screen_size = {width = root_screen_values[0], height = root_screen_values[1], pixels_per_line = root_screen_values[2]}
	}
	context_grants: system.Context_Grants
	values: system.Context_Values
	terminal.renderer_context_of(&context_grants, &values, handles, system.name_pack(system.name_of(writer.name[:])), columns, rows, screen_size)
	mappings: [1]system.Mapping
	mapping_count := 0
	fresh_bytes_page_give(view, mappings[:], &mapping_count, &values)
	if context_refused(terminal_name, &context_grants, &values) {
		fresh_bytes_forget(view)
		return .Wrong_State
	}
	load_error: module.Load_Error
	terminal_budget, terminal_budget_ok := budget_of(image_file_checked(terminal_name), terminal_name)
	if !terminal_budget_ok {
		fresh_bytes_forget(view)
		return .Budget_Or_Capacity_Exhausted
	}
	process, status := system.process_start(image_file_checked(terminal_name), terminal_name, context_grants.grants, random.values_with_seed(&process_generator, values.values), terminal_budget.amounts, mappings[:mapping_count], &prepared, load_source(), &load_error, ready = &view.ready)
	if status != .Succeeded {
		fresh_bytes_forget(view)
		if load_error.stage != u32(module.Load_Stage.None) {
			system.log_fact(.Warning, Terminal_Load_Refused{})
			load_error_log(.Warning, &load_error)
		}
		return status
	}
	start_budget_note(view, terminal_budget)
	view.process, view.writer, view.is_terminal = process, writer, true
	view.start_grant_set = start_grant_set
	view.principal = writer.principal // The lock stops the terminal of a process of the session with it.
	session_table_record_slot(view)
	copy(view.name[:len(view.name) - 1], terminal_name)
	console_renderer_view = view
	if console_renderer == .Grid_Terminal {
		screen_given_to_renderer = true
	}
	return .Succeeded
}

// console_renderer_release forgets the renderer of the terminal when it
// stops, and stops it when its process stops: a renderer whose process is
// gone keeps no serial port and no screen. The boot display can then draw
// again, and the next console gets a renderer.
console_renderer_release :: proc "contextless" (item: ^Started) {
	view := console_renderer_view
	if view == nil {
		return
	}
	if item == view {
		console_renderer_view = nil
		screen_given_to_renderer = false
		return
	}
	if view.writer == item && view.process != 0 {
		started_process_stop(view)
	}
}

// window_terminal_start starts the terminal of a process as a window of
// the desktop. The terminal receives a surface, the terminal ring, the text
// region with the right Read, and a handle that reads the state of the
// process. It receives nothing of the start grant set of the process.
window_terminal_start :: proc "contextless" (view: ^Started, writer: ^Started, ring_memory, text_memory: system.Handle) -> call_outcome.Call_Outcome {
	view^ = {}
	display_memory := system.memory_create(ring.PAGE_COUNT) or_return
	defer system.close(display_memory)
	client := system.give(display_holder, display_memory, {.Read, .Write}) or_return
	system.send(&control.commands, ring.Record{kind = u32(display.Control.Client_Add), tag = client_generation_next(view), values = {0 = u64(client)}})

	// The slots of a terminal are its own: the terminal has no other role.
	terminal_name := role_holder_name(.Terminal)
	start_grant_set := start_grant_set_of(terminal_name)
	context_grants: system.Context_Grants
	values: system.Context_Values
	columns, rows, measure := start_grant_set_terminal(&writer.start_grant_set)
	handles := terminal.Terminal_Handles{display = display_memory, ring = ring_memory, text = text_memory, writer = writer.process, log = log_grant(start_grant_set)}
	terminal.context_of(&context_grants, &values, handles, system.name_pack(system.name_of(writer.name[:])), columns, rows, measure)
	// The settings page, fresh bytes page, and storage file (fonts-only connection).
	mappings: [4]system.Mapping
	mapping_count := 0
	text_settings_give(mappings[:], &mapping_count, &values, .Presentation, view)
	fresh_bytes_page_give(view, mappings[:], &mapping_count, &values)
	measure_run_value_give(&values)
	// Attach a short-lived fonts-only storage connection so the terminal maps
	// "fonts/font_outlines" and "fonts/script_fonts" at startup and closes the
	// connection immediately via CALL_CLOSE.
	view.start_grant_set = start_grant_set
	view.principal = writer.principal
	copy(view.name[:len(view.name) - 1], terminal_name)
	store_conn: ^Connection
	store_ring, store_region: system.Handle
	defer if store_ring != 0 {
		system.close(store_ring)
		system.close(store_region)
	}
	if image_has_module(role_holder_name(.Storage)) && storage_start() == .Succeeded {
		open_refusal: [7]u64
		storage_service: ^Started
		opened: call_outcome.Call_Outcome
		store_conn, storage_service, store_ring, store_region, opened = connection_open(view, role_holder_name(.Storage), &open_refusal, u32(root_ring.Root_Command.Start), fonts_only = true)
		if opened == .Succeeded {
			file_mapped := false
			for &item in system.image_entries(image) {
				if is_role_holder(system.name_of(item.name[:]), .Storage) && item.offset % system.PAGE_SIZE == 0 && item.offset <= u64(len(image)) && item.size <= u64(len(image)) - item.offset && mapping_count < len(mappings) {
					if mapping, given := image_entry_mapping(&item, storage.FILE_ADDRESS); given {
						mappings[mapping_count] = mapping
						mapping_count += 1
						system.value_put(&values, system.GRANT_VALUE_STORAGE_FILE_SIZE, item.size)
						system.value_put(&values, system.GRANT_VALUE_STORAGE_FONTS_ONLY, 1)
						file_mapped = true
					}
					break
				}
			}
			if file_mapped {
				system.grant_put(&context_grants, system.GRANT_STORAGE_RING, {store_ring, {.Read, .Write}})
				system.grant_put(&context_grants, system.GRANT_STORAGE_REGION, {store_region, {.Read, .Write}})
				system.grant_put(&context_grants, system.GRANT_STORAGE_SERVICE, {storage_service.process, {.Read}})
			} else {
				disconnect(store_conn)
				store_conn = nil
			}
		}
	}
	if context_refused(terminal_name, &context_grants, &values) {
		if store_conn != nil {
			disconnect(store_conn)
		}
		fresh_bytes_forget(view)
		system.send(&control.commands, ring.Record{kind = u32(display.Control.Client_Remove), values = {0 = u64(client)}})
		return .Wrong_State
	}
	// The terminal imports the drawing module: its load needs the boot
	// image as the source of its imports.
	load_error: module.Load_Error
	terminal_budget, terminal_budget_ok := budget_of(image_file_checked(terminal_name), terminal_name)
	if !terminal_budget_ok {
		if store_conn != nil {
			disconnect(store_conn)
		}
		fresh_bytes_forget(view)
		system.send(&control.commands, ring.Record{kind = u32(display.Control.Client_Remove), values = {0 = u64(client)}})
		return .Budget_Or_Capacity_Exhausted
	}
	process, status := system.process_start(image_file_checked(terminal_name), terminal_name, context_grants.grants, random.values_with_seed(&process_generator, values.values), terminal_budget.amounts, mappings[:mapping_count], &prepared, load_source(), &load_error, ready = &view.ready)
	if status != .Succeeded {
		if store_conn != nil {
			disconnect(store_conn)
		}
		fresh_bytes_forget(view)
		if load_error.stage != u32(module.Load_Stage.None) {
			system.log_fact(.Warning, Terminal_Load_Refused{})
			load_error_log(.Warning, &load_error)
		}
		system.send(&control.commands, ring.Record{kind = u32(display.Control.Client_Remove), values = {0 = u64(client)}})
		return status
	}
	start_budget_note(view, terminal_budget)
	view.process, view.client, view.writer, view.is_terminal = process, client, writer, true
	session_table_record_slot(view)
	return .Succeeded
}

// connect makes a connection from a caller to the service with a name: a
// new call ring and a new call region, that the two processes receive. This
// service pays for the two memory objects and does not keep them. values is
// the completion of Root_Command.Connect. client: the row of the client
// table that the connection is for, or none.
connect :: proc "contextless" (caller: ^Started, name: string, values: ^[7]u64, history := false, client: Client_Grant = {}) -> call_outcome.Call_Outcome {
	kind := u32(history ? root_ring.Root_Command.Connect_History : root_ring.Root_Command.Connect)
	free, service, ring_memory, region_memory, opened := connection_open(caller, name, values, kind, history, client)
	if opened != .Succeeded {
		return opened
	}
	defer system.close(ring_memory)
	defer system.close(region_memory)
	// The caller receives its handles through its ring to this service.
	status: call_outcome.Call_Outcome
	given: [3]system.Handle
	// The process handle of the service, with Read only and never Give: a
	// handle with Read and Give lends to log.process_records, and would give
	// each client the log records of the service
	// (src/md/features/log_reader_scope.md).
	given[0], status = system.give(caller.requests_memory, service.process, {.Read})
	if status == .Succeeded {
		given[1], status = system.give(caller.requests_memory, ring_memory, {.Read, .Write})
	}
	if status == .Succeeded {
		given[2], status = system.give(caller.requests_memory, region_memory, {.Read, .Write})
	}
	if status != .Succeeded {
		disconnect(free)
		return kernel_refused(values, kind, status)
	}
	free.caller_service_handle = given[0]
	hash := transmute([4]u64)service.hash
	values^ = {u64(given[0]), u64(given[1]), u64(given[2]), hash[0], hash[1], hash[2], hash[3]}
	// The principal of the connection, and whether the caller acts for it.
	acts := connection_grant(free) & isolated.CALLER_ACTS_FOR_PRINCIPAL != 0
	switch {
	case history:
		system.log_fact(.Info, Connected_History{caller = module_name_field(system.name_of(caller.name[:])), service = module_name_field(name), limit = HISTORY_STORE_LIMIT, principal = caller.principal})
	case client.place != 0 && acts:
		head: [16]u8
		system.log_fact(.Info, Connected_Acting_With_Client_Key{caller = module_name_field(system.name_of(caller.name[:])), service = module_name_field(name), principal = client.principal, client_key = text_field(key_head_text(&head, client.key), 24)})
	case client.place != 0:
		head: [16]u8
		system.log_fact(.Info, Connected_With_Client_Key{caller = module_name_field(system.name_of(caller.name[:])), service = module_name_field(name), principal = client.principal, client_key = text_field(key_head_text(&head, client.key), 24)})
	case acts:
		system.log_fact(.Info, Connected_Acting{caller = module_name_field(system.name_of(caller.name[:])), service = module_name_field(name), principal = caller.principal})
	case:
		system.log_fact(.Info, Connected{caller = module_name_field(system.name_of(caller.name[:])), service = module_name_field(name), principal = caller.principal})
	}
	return .Succeeded
}

// tree_grant_list_add appends tree_path to out if not already present.
@(private = "file")
tree_grant_list_add :: proc "contextless" (out: ^[READ_ONLY_TREE_LIMIT]string, count: ^int, tree_path: string) {
	if len(tree_path) == 0 || count^ >= len(out) {
		return
	}
	for i in 0 ..< count^ {
		if out[i] == tree_path {
			return
		}
	}
	out[count^] = tree_path
	count^ += 1
}

// caller_needs_fonts_tree reports whether caller receives the read-only
// "fonts" tree grant on its storage connection. Root internal proxies,
// headless services, storage itself, start_policy, date, and console renderers
// do not.
@(private = "file")
caller_needs_fonts_tree :: proc "contextless" (caller: ^Started) -> bool {
	if caller == &disk_reader || caller == &disk_script_fonts_writer || persisted_table_keeper_is(caller) || caller == &debug_store_reader || caller == &picker_store_lister {
		return false
	}
	if caller.from_disk {
		return true
	}
	name := system.name_of(caller.name[:])
	if is_role_holder(name, .Display) || name == "terminal" {
		return true
	}
	return name_is_a_font_consumer(name)
}

// connection_read_only_trees collects the read-only image-tree subtrees that
// root attaches to caller's storage connection via Service_Command.Tree_Grant.
// The holder of Display receives `pointer_themes` regardless of which module
// fills the role, and every process that renders or inspects fonts receives
// `fonts`.
connection_read_only_trees :: proc "contextless" (caller: ^Started, out: ^[READ_ONLY_TREE_LIMIT]string) -> []string {
	count := 0
	if !caller.from_disk {
		if .Read_Only_Trees in caller.start_grant_set.grants {
			for tree_path in caller.start_grant_set.read_only_trees {
				tree_grant_list_add(out, &count, tree_path)
			}
		}
		if is_role_holder(system.name_of(caller.name[:]), .Display) {
			tree_grant_list_add(out, &count, "pointer_themes")
		}
	}
	if caller_needs_fonts_tree(caller) {
		tree_grant_list_add(out, &count, "fonts")
	}
	return out[:count]
}

// connection_open makes the service side of a connection from a caller to
// the service with a name, and starts the service if it starts on demand.
// It gives the call ring and the call region: give them to the caller,
// then close them. A refusal writes its record in refusal, with the
// command kind as its operation.
connection_open :: proc "contextless" (caller: ^Started, name: string, refusal: ^[7]u64, kind: u32, history := false, client: Client_Grant = {}, store_override: string = "", store_limit_override: u64 = 0, fonts_only := false) -> (free: ^Connection, service: ^Started, ring_memory, region_memory: system.Handle, outcome: call_outcome.Call_Outcome) {
	// Session-scope services run per principal (with that principal's own
	// encrypted store); machine-scope services accept named-principal callers
	// only when they appear in the closed joint_process_names list.
	target_principal := client.place != 0 ? client.principal : caller.principal
	row_name := role_policy.grant_row_name_of_module(&role_holder_names, name)
	target_scope := service_scope_of(row_name)
	if target_scope == .Machine && target_principal != principals.MACHINE && !name_is_a_joint_process(row_name) {
		return nil, nil, 0, 0, root_ring.refuse(refusal, .Grant_Or_Right_Missing, kind, .No_Grant, .Connection, 1)
	}
	service_principal := target_scope == .Session ? target_principal : principals.MACHINE
	for pass in 0 ..< 2 {
		for &item in started {
			if item.process != 0 && item.service.head != nil && system.name_of(item.name[:]) == name {
				if target_scope == .Session && item.principal != service_principal {
					continue
				}
				service = &item
			}
		}
		if service != nil || pass == 1 || !on_demand(name) {
			break
		}
		// A service on demand that does not start: the party that the
		// connection needs failed (needed_service_failed).
		started_outcome := is_role_holder(name, .Storage) ? storage_start(refusal) : start(name, principal = service_principal, refusal = refusal)
		if started_outcome != .Succeeded {
			return nil, nil, 0, 0, needed_service_failed(refusal)
		}
	}
	if service == nil {
		return nil, nil, 0, 0, root_ring.refuse(refusal, .Nothing_Has_That_Name, kind, .Absent, .Services, 1)
	}
	if service == caller {
		return nil, nil, 0, 0, root_ring.refuse(refusal, .Argument_Refused, kind, .Bad_Value, .Services, 1)
	}
	count := 0
	used := 0
	if is_role_holder(system.name_of(service.name[:]), .Storage) {
		storage_completions_drain(service)
		script_fonts_publish_to_storage()
	}
	used_for_client_rows := 0
	for &connection in connections {
		if connection.caller == nil {
			free = &connection
			continue
		}
		used += 1
		if connection.client.place != 0 {
			used_for_client_rows += 1
		}
		if connection.service == service {
			count += 1
			if connection.caller == caller && connection.history == history && connection.client.place == client.place {
				return nil, nil, 0, 0, root_ring.refuse(refusal, .Name_Already_Taken, kind, .Exists, .Connections, 1)
			}
		}
	}
	// The table of the connections frees a place when a connection ends.
	if free == nil {
		return nil, nil, 0, 0, root_ring.refuse(refusal, .Callee_Busy, kind, .Full, .Connections, 0, 0, i64(len(connections)))
	}
	// A connection for a row of the client table (a client of another
	// machine) never takes the last places of the table or of the service:
	// the clients that a principal allowed cannot shut out a local caller.
	if !isolated.connection_place_open(client.place != 0, count, used, used_for_client_rows, CONNECTION_CAPACITY, remote.ROOT_PLACES_FOR_CLIENT_ROWS) {
		return nil, nil, 0, 0, root_ring.refuse(refusal, .Callee_Busy, kind, .Full, .Connections, 0, i64(count), isolated.SERVICE_CONNECTION_CAPACITY)
	}
	is_storage_service := is_role_holder(system.name_of(service.name[:]), .Storage)
	tree_grants_buf: [READ_ONLY_TREE_LIMIT]string
	tree_grants: []string
	if is_storage_service && !history && client.place == 0 {
		if fonts_only {
			tree_grants_buf[0] = "fonts"
			tree_grants = tree_grants_buf[:1]
		} else {
			tree_grants = connection_read_only_trees(caller, &tree_grants_buf)
		}
	}
	tree_grant_count := len(tree_grants)
	// The service ring keeps room for one Disconnect for each connection, plus
	// Connect and any connection-level read-only tree grants: this service
	// never waits for a service that does not read its ring.
	names := &service.service.commands
	if ring.capacity(names) - ring.count(names) < u32(count) + 2 + u32(tree_grant_count) {
		return nil, nil, 0, 0, root_ring.refuse(refusal, .Callee_Busy, kind, .Busy, .Requests)
	}
	// The storage service names the store of a connection by the name that
	// it receives: the store of the history has the name of the caller and
	// ".history", which no module of the boot image has, and the store of a
	// named principal has its number after it (src/library/driver/principals). Each
	// other service receives the name of the process. A name that does not
	// fit is refused before anything is made: a cut name can be the name of
	// another store.
	store_name: system.Name
	if is_storage_service && fonts_only {
		// Fonts-only connections carry no store name so storage refuses all
		// store-scoped exports even if the caller bypasses client checks.
	} else if is_storage_service {
		if store_override != "" {
			if len(store_override) >= len(store_name) {
				return nil, nil, 0, 0, root_ring.refuse(refusal, .Argument_Refused, kind, .Too_Long, .Bytes, 1, i64(len(store_override)), i64(len(store_name) - 1))
			}
			copy(store_name[:len(store_name) - 1], store_override)
		} else {
			// The store of a disk process is the store of its nickname, with a
			// prefix that no module name has (disk_processes.odin). The store of
			// the holder of a role is the store of the role, which a new holder
			// gets back (role_policy.store_name_of_module).
			process_of_the_store := role_policy.store_name_of_module(&role_holder_names, system.name_of(caller.name[:]))
			if process_of_the_store == "" {
				system.log_fact(.Warning, Role_Store_Refused{caller = module_name_field(system.name_of(caller.name[:]))})
				return nil, nil, 0, 0, root_ring.refuse(refusal, .Nothing_Has_That_Name, kind, .Absent, .Stores, 1)
			}
			disk_store_name: [32]u8
			if caller.from_disk {
				process_of_the_store = disk_process.store_process_name(&disk_store_name, process_of_the_store)
			}
			// A connection for a row of the client table belongs to the
			// principal of the row.
			principal_of_the_store := client.place != 0 ? client.principal : caller.principal
			if !principals.store_name_write(&store_name, process_of_the_store, principal_of_the_store, history) {
				system.log_fact(.Warning, Store_Name_Too_Long{principal = caller.principal, caller = module_name_field(system.name_of(caller.name[:]))})
				return nil, nil, 0, 0, root_ring.refuse(refusal, .Argument_Refused, kind, .Too_Long, .Bytes, 1, 0, i64(len(store_name) - 1))
			}
		}
	} else {
		copy(store_name[:len(store_name) - 1], system.name_of(caller.name[:]))
	}
	status: call_outcome.Call_Outcome
	if ring_memory, status = system.memory_create(ring.PAGE_COUNT); status != .Succeeded {
		return nil, nil, 0, 0, kernel_refused(refusal, kind, status)
	}
	region_memory, status = system.memory_create(isolated.REGION_PAGES)
	in_service_ring, in_service_region: system.Handle
	if status == .Succeeded {
		in_service_ring, status = give_through_service_ring(service.process, service.service_memory, ring_memory, {.Read, .Write}, &service.service_ring_ready)
	}
	if status == .Succeeded {
		in_service_region, status = give_through_service_ring(service.process, service.service_memory, region_memory, {.Read, .Write}, &service.service_ring_ready)
	}
	if status != .Succeeded {
		system.close(ring_memory)
		if region_memory != 0 {
			system.close(region_memory)
		}
		return nil, nil, 0, 0, kernel_refused(refusal, kind, status)
	}
	caller_name := transmute([4]u64)store_name
	grant: u64
	switch {
	case is_storage_service && fonts_only:
		// Zero blocks, principal 0, no Acts_For_Principal, read-only: the
		// caller can map only its granted read-only "fonts" subtree.
		grant = isolated.caller_grant_make(0, principals.MACHINE, false) | isolated.CALLER_READS_ONLY
	case store_override != "":
		grant = isolated.caller_grant_make(store_limit_override, caller.principal, false)
	case history:
		grant = isolated.caller_grant_make(HISTORY_STORE_LIMIT, caller.principal, false)
	case client.place != 0:
		grant = client_connection_grant(caller, client)
	case:
		grant = grant_for(caller, service)
	}
	is_storage := is_storage_service
	is_root_proxy := caller == &disk_reader || caller == &disk_script_fonts_writer || persisted_table_keeper_is(caller) || caller == &debug_store_reader || caller == &picker_store_lister
	charged_blocks: u64
	if is_storage && !fonts_only && !is_root_proxy && caller.principal != principals.MACHINE {
		requested_blocks := grant & isolated.CALLER_AMOUNT_MASK
		if requested_blocks != 0 {
			granted_blocks, charge_ok := session_storage_blocks_charge(caller.principal, requested_blocks)
			if !charge_ok {
				system.close(ring_memory)
				system.close(region_memory)
				return nil, nil, 0, 0, root_ring.refuse(refusal, .Budget_Or_Capacity_Exhausted, kind, .Budget, .Blocks)
			}
			charged_blocks = granted_blocks
			grant = (grant & ~isolated.CALLER_AMOUNT_MASK) | granted_blocks
		}
	}
	serial := connection_serial_next()
	if !system.send(&service.service.commands, ring.Record{kind = u32(isolated.Service_Command.Connect), tag = serial, values = {0 = u64(in_service_ring), 1 = u64(in_service_region), 2 = caller_name[0], 3 = caller_name[1], 4 = caller_name[2], 5 = caller_name[3], 6 = grant}}) {
		session_storage_blocks_release(caller.principal, charged_blocks)
		system.close(ring_memory)
		system.close(region_memory)
		return nil, nil, 0, 0, root_ring.refuse(refusal, .Callee_Busy, kind, .Busy, .Requests)
	}
	if len(tree_grants) > 0 {
		for tree_path in tree_grants {
			if packed, pack_ok := isolated.tree_grant_pack(tree_path); pack_ok {
				_ = system.send(&service.service.commands, ring.Record{kind = u32(isolated.Service_Command.Tree_Grant), tag = serial, values = {0 = u64(in_service_ring), 1 = packed[0], 2 = packed[1], 3 = packed[2], 4 = packed[3], 5 = packed[4], 6 = packed[5]}})
			}
		}
	}
	// An amount is a store for the storage service only: for the log
	// service, it names the process of the caller.
	if grant & isolated.CALLER_AMOUNT_MASK != 0 && is_storage {
		caller.granted += {history ? system.Root_Grant.History : system.Root_Grant.Store}
	}
	free^ = {
		caller                 = caller,
		service                = service,
		ring                   = in_service_ring,
		region                 = in_service_region,
		history                = history,
		client                 = client,
		storage_blocks_charged = charged_blocks,
		serial                 = serial,
	}
	return free, service, ring_memory, region_memory, .Succeeded
}

// The connections of a process whose service a revocation tells that the
// grant of the connection changed.
Revoked_Connections :: enum u8 {
	All,     // Acts_For_Principal: each connection.
	Store,   // Store: the connections to the storage service, past the history.
	History, // History: the connections to the store of the history.
}

// revoked_connection says if a revocation of the grants of item tells the
// service of connection.
revoked_connection :: proc "contextless" (connection: ^Connection, item: ^Started, which: Revoked_Connections) -> bool {
	if connection.caller != item {
		return false
	}
	switch which {
	case .All:
		return true
	case .Store:
		return !connection.history && is_role_holder(system.name_of(connection.service.name[:]), .Storage)
	case .History:
		return connection.history
	}
	return false
}

// grant_room_short gives the first service whose service ring cannot hold
// one Grant record for each connection of a process to it that the
// revocation tells, with the room for one Disconnect of each connection of
// that service still kept (connection_open keeps it, so that an end of a
// connection always reaches the service). nil: each ring holds them. This
// service is the one writer of a service ring, so the room cannot shrink
// between the check and the sends.
grant_room_short :: proc "contextless" (item: ^Started, which: Revoked_Connections) -> ^Started {
	for &asked in connections {
		if !revoked_connection(&asked, item, which) {
			continue
		}
		grants: u32
		connected: u32
		for &other in connections {
			if other.caller == nil || other.service != asked.service {
				continue
			}
			connected += 1
			if revoked_connection(&other, item, which) {
				grants += 1
			}
		}
		names := &asked.service.service.commands
		if ring.capacity(names) - ring.count(names) < grants + connected {
			return asked.service
		}
	}
	return nil
}

// connection_closed_by_service reclaims root's Connection record when the
// service already unmapped and closed the connection after a client CALL_CLOSE.
connection_closed_by_service :: proc "contextless" (service: ^Started, ring_handle, region_handle: system.Handle, serial: u32) {
	if service == nil || ring_handle == 0 || region_handle == 0 || serial == 0 {
		return
	}
	for &connection in connections {
		if connection.caller == nil || connection.service != service || connection.ring != ring_handle || connection.region != region_handle || connection.serial != serial {
			continue
		}
		if !connection.history {
			for &other in started {
				if other.process != 0 && other.debugger == connection.service && other.debug_for == connection.caller && other.debug_for_row == connection.client.place {
					debug_end(&other)
				}
			}
		}
		system.log_fact(.Info, Disconnected{caller = module_name_field(system.name_of(connection.caller.name[:])), service = module_name_field(system.name_of(connection.service.name[:]))})
		if disk_load.connection == &connection {
			disk_load.connection = nil
		}
		persisted_table_connection_ended(&connection)
		picker_listing_connection_ended(&connection)
		if debug_store.connection == &connection {
			debug_store = {}
		}
		if connection.storage_blocks_charged != 0 && connection.caller != nil {
			session_storage_blocks_release(connection.caller.principal, connection.storage_blocks_charged)
		}
		connection = {}
		return
	}
}

// disconnect ends a connection: the service unmaps the call ring and the
// call region. The service ring has room for the record (see connect); a
// service that gives a false count of records read keeps its own mappings.
disconnect :: proc "contextless" (connection: ^Connection) {
	// The debug access that the service has for this caller ends with the
	// connection: the service debugs a process only for a caller that can
	// still call it.
	if !connection.history {
		for &other in started {
			if other.process != 0 && other.debugger == connection.service && other.debug_for == connection.caller && other.debug_for_row == connection.client.place {
				debug_end(&other)
			}
		}
	}
	if connection.service.process != 0 {
		system.send(&connection.service.service.commands, ring.Record{kind = u32(isolated.Service_Command.Disconnect), tag = connection.serial, values = {0 = u64(connection.ring), 1 = u64(connection.region)}})
	}
	system.log_fact(.Info, Disconnected{caller = module_name_field(system.name_of(connection.caller.name[:])), service = module_name_field(system.name_of(connection.service.name[:]))})
	// The connection of the service disk_processes for a load from the
	// disk: the load learns here that it ended.
	if disk_load.connection == connection {
		disk_load.connection = nil
	}
	persisted_table_connection_ended(connection)
	picker_listing_connection_ended(connection)
	if debug_store.connection == connection {
		debug_store = {}
	}
	if connection.storage_blocks_charged != 0 && connection.caller != nil {
		session_storage_blocks_release(connection.caller.principal, connection.storage_blocks_charged)
	}
	connection^ = {}
}

// The stop of a process as the reap read it from the kernel: one read of
// Process_State for the fact of the stop and for the end words.
Process_Stop :: struct {
	state:   op.Process_State,
	cause:   op.Stop_Cause,
	outcome: op.Stop_Outcome,
}

// release frees what this service holds for a process, and tells the
// compositor. stop is the stop that the reap read; a start that this
// service abandons, or a process that it lets go with no reap, gives none.
release :: proc "contextless" (item: ^Started, stop: Process_Stop = {}) {
	// The row goes before the handle closes: the kernel can then give the
	// slot to another process, which the row must not name.
	disk_process_page_remove(item)
	// The connections of the process end: those that it made, and those
	// that it served.
	served := item.service.head != nil
	// A terminal that stops: its process stops. A process that stops: its
	// terminal stays, and shows what the process wrote; but a renderer of
	// the terminal with a device stops with its process.
	if item.writer != nil && item.writer.process != 0 {
		// The close of the window of a terminal marked its writer at the
		// close (control_ring_serve); this stop asks no mark.
		started_process_stop(item.writer)
	}
	console_renderer_release(item)
	// A debugged process that stops, a debugger service that stops, and a
	// caller of the debugger service that stops: the debug access ends.
	if item.debugger != nil {
		debug_end(item)
	}
	// Emit Process_Stop_Notice on the core's `stops` output so the
	// delegated wiring service ends each wiring of this process and frees
	// its slots, then release core wiring handles.
	wiring_service_end(item)
	disk_processes_service_end(item)
	devices_service_end(item)
	principals_service_end(item)
	powerbox_service_end(item) // powerbox_picker.odin
	wide_grant_process_released(item) // wide_grant_authority.odin
	if gpu_device_started == item {
		gpu_device_started = nil
	}
	if usb_xhci_device_started == item {
		usb_xhci_device_started = nil
	}
	if usb_hid_service_started == item {
		usb_hid_service_started = nil
	}
	wiring_emit_stop_notice(item, stop)
	for &other in started {
		if other.process != 0 && (other.debugger == item || other.debug_for == item) {
			debug_end(&other)
		}
		if other.writer == item {
			other.writer = nil
		}
		if other.asker == item {
			other.asker = nil
		}
		if other.driver == item {
			other.driver = nil
		}
	}
	// The connection for a kept stop report ends with its caller and with
	// the debugger service.
	debug_store_release(item)
	// A client that stops: its device service stops (bus master off first).
	// A device service that stops: the device stops using memory.
	if item.driver != nil && item.driver.process != 0 {
		started_process_stop(item.driver)
	}
	if item.is_driver {
		driver_end(item)
	}
	tpm_service_end(item)
	entropy_service_end(item)
	fresh_bytes_forget(item)
	endpoint_close(item)
	disk_load_forget(item)
	principal_change_forget(item)
	storage_reclaim_forget(item)
	if is_role_holder(system.name_of(item.name[:]), .Storage) {
		script_fonts_published_serial = 0
	}
	if palette_provider == item {
		palette_provider_end(item, false)
	}
	if item.network.head != nil {
		network_end(item)
	}
	if item.process != 0 && item.process == display_holder {
		display_holder_end()
	}
	if item.process != 0 {
		system.close(item.process)
		item.process = 0
	}
	for &connection in connections {
		if connection.caller == item || connection.service == item {
			disconnect(&connection)
		}
	}
	if served {
		system.ring_close(&item.service)
		system.close(item.service_memory)
	}
	if item.client != 0 {
		system.send(&control.commands, ring.Record{kind = u32(display.Control.Client_Remove), values = {0 = u64(item.client)}})
	}
	if item.requests.head != nil {
		system.ring_close(&item.requests)
	}
	// A root ring that ended for false counters keeps its handle to here.
	if item.requests_memory != 0 {
		system.close(item.requests_memory)
	}
	// A process that stopped before its first state of work says nothing:
	// its floor is not checked.
	system.ready_ring_close(&item.ready)
	if item.process != 0 {
		system.close(item.process)
	}
	if index, ok := started_index_of(item); ok && index < len(start_policy_handles) {
		start_policy_handles[index] = 0
	}
	item^ = {}
}

// reap finds the processes that stopped.
reap :: proc "contextless" () {
	for &item in started {
		if item.process == 0 {
			continue
		}
		state, cause, outcome := system.process_state(item.process)
		if state == .Stopped {
			// A finished work, a clean stop that a call or an event asked,
			// and a stop by a holder are the expected ends; each other stop
			// is a warning.
			level := op.Log_Level.Warning
			switch cause {
			case .Itself:
				switch outcome {
				case .Done, .Stopped_On_Request:
					level = .Info
				case .None, .Failed, .Refused:
				}
			case .Holder:
				level = .Info
			case .None, .Last_Thread_Ended, .Handles_Closed, .Fault, .Not_Committed, .Cannot_Return, .Fault_Unanswered:
			}
			// The run of `unlock` before the start policy has a line of its
			// own: a wait for the stop of the run of the start list never
			// takes it. A template has no condition: a stop of itself has
			// its outcome, each other stop has none, so each sentence is a
			// fact type.
			stopped_process := module_name_field(system.name_of(item.name[:]))
			without_window := unlock_without_window_running(&item)
			switch {
			case without_window && cause == .Itself:
				system.log_fact(level, Unlock_Without_Window_Stopped{stopped_process = stopped_process, cause = cause, outcome = outcome})
			case without_window:
				system.log_fact(level, Unlock_Without_Window_Stopped_Without_Outcome{stopped_process = stopped_process, cause = cause})
			case cause == .Itself:
				system.log_fact(level, Process_Stopped{stopped_process = stopped_process, cause = cause, outcome = outcome})
			case:
				system.log_fact(level, Process_Stopped_Without_Outcome{stopped_process = stopped_process, cause = cause})
			}
			// The kernel forgets the stop report with the last handle,
			// which release closes: a disk process keeps it here.
			if stopped_role := role_of_module_name(system.name_of(item.name[:])); stopped_role != .None {
				_ = role_supervision_advance(stopped_role, nil)
				_, _ = delegated_service_on_stop(system.name_of(item.name[:]), system.time(), true)
			}
			stop_report_keep(&item)
			if !item.is_terminal && system.name_of(item.name[:]) == "unlock" {
				unlock_stopped()
			}
			start_policy_stopped(&item, cause, outcome)
			// release closes the handle of the process, which is the handle
			// of the compositor: no later start may give to it.
			display_holder_reaped := item.process == display_holder
			// The extra budget of a screen of memory of a process that stopped:
			// the stop closed its handle and its objects, and this service
			// closes its own, so the pages return (screen_budgets.odin).
			if display_holder_reaped {
				screen_budget_stopped(.Compositor, system.name_of(item.name[:]))
			}
			if .Screen_Capture in item.start_grant_set.grants {
				screen_budget_stopped(.Service, system.name_of(item.name[:]))
			}
			// A compositor that this service stopped for the rescue is
			// started again by the rescue: it is no absence of the screen.
			stopped_for_the_rescue := item.stop_asked_by_root_service
			// The stop of an asker of wirings: the tables of this service,
			// after the wirings of the asker ended, as a measure of its
			// margin (own_tables.odin).
			asker_name: system.Name
			asker_measured := root_ring.sender_allowed(.Wire, item.start_grant_set.grants)
			if asker_measured {
				asker_name = item.name
			}
			// The one read of the stop serves the fact above and the end
			// words of the wirings of the process.
			release(&item, {state = state, cause = cause, outcome = outcome})
			if asker_measured {
				own_tables_measure(system.name_of(asker_name[:]))
			}
			// A later start gets no window and a start with a terminal is
			// refused (start_view_give), and nothing starts here.
			if display_holder_reaped {
				display_holder = 0
				switch {
				case desktop_of_memory:
					// The machine had no screen already: the end of its
					// desktop of memory is the line of a compositor that
					// stopped.
					desktop_of_memory = false
					if !stopped_for_the_rescue {
						system.log_fact(.Warning, Compositor_Stopped{})
					}
				case !stopped_for_the_rescue:
					screen_absence_note()
				}
			}
		}
	}
}
