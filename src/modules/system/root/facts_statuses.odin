package root

import "modus:contract/call_outcome"
import "modus:contract/errors"
import "modus:contract/value_kinds"

// The log facts of the root service whose line says the status of a kernel
// operation (src/md/features/log_facts.md, "Field kinds"). The line wrote
// the status as its number; the field of the kind Status writes the name
// of its member, so the sentence says "status No_Memory" where it said
// "status 7". A word that names no member stays its number. A status after
// a field of 8 bytes is the word type call_outcome.Call_Outcome_Word, so the record has no
// padding.

@(log_fact = "root: cannot make the budget of the disk processes: status {status}")
Disk_Processes_Budget_Refused :: struct {
	status: call_outcome.Call_Outcome,
}

// The slots that the budget of the disk processes asks and that the budget
// of this service holds, beside the refusal: the status alone does not say
// which amount is short.
@(log_fact = "root: the budget of the disk processes asks {needed_pages}, {needed_processes} process slots, {needed_threads} thread slots and {needed_log_records} log records a second; this service holds {held_pages}, {held_processes}, {held_threads} and {held_log_records}, and {held_handles} handles")
Disk_Processes_Budget_Slots :: struct {
	needed_pages:       value_kinds.Size_In_Pages,
	held_pages:         value_kinds.Size_In_Pages,
	needed_processes:   u64,
	needed_threads:     u64,
	needed_log_records: u64,
	held_processes:     u64,
	held_threads:       u64,
	held_log_records:   u64,
	held_handles:       u64,
}

// The error record of the kernel for the refusal of the budget of the disk
// processes: Budget_Or_Capacity_Exhausted is either an amount of the budget
// of this service or its full handle table, and the record names which.
@(log_fact = "root: the kernel refused the budget of the disk processes: kind {kind}, unit {unit}, operation {operation}, argument {argument}, value {value}, limit {limit}, found {found}")
Disk_Processes_Budget_Refusal_Record :: distinct errors.Error_Record_Fact_Fields

@(log_fact = "root: cannot read the configuration of the bus for the entropy device: status {status}: the random seed of the system has the sources of the processor only")
Entropy_Configuration_Unread :: struct {
	status: call_outcome.Call_Outcome,
}

@(log_fact = "root: cannot start the entropy service: status {status}: the random seed of the system has the sources of the processor only")
Entropy_Service_Start_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

@(log_fact = "root: cannot open the entropy ring: status {status}: the random seed of the system has the sources of the processor only")
Entropy_Ring_Open_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

@(log_fact = "root: cannot create the fresh bytes pages: status {status}: a running process mixes no new bytes into its generator")
Fresh_Bytes_Pages_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

@(log_fact = "root: cannot create the pages of the plan values: status {status}: each owner holds the defaults of its contract")
Plan_Values_Pages_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

@(log_fact = "root: cannot create the presentation pages: status {status}: each window draws with the defaults")
Presentation_Pages_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

@(log_fact = "root: cannot start shortage: status {status}")
Shortage_Start_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

@(log_fact = "root: cannot start operation_fuzzing: status {status}")
Operation_Fuzzing_Start_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

// The root service cannot go on: the boot display shows the failure, and
// the service serves nothing more. The failure is a sentence of a closed
// set of this service, or the sentence of a fault of the check of the boot
// image with the name of its entry: at most 112 bytes.
@(log_fact = "root: {failure}: status {status}")
Root_Failed :: struct {
	status:  call_outcome.Call_Outcome,
	failure: [136]u8,
}

@(log_fact = "root: cannot start input: status {status}")
Input_Start_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

// The virtio tablet was classified but could not be armed: the input
// service starts with the PS/2 controller only.
@(log_fact = "root: cannot give the virtio tablet to input: status {status}: the pointer is the PS/2 mouse only")
Input_Tablet_Arm_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

@(log_fact = "root: cannot start the compositor: no control ring: status {status}")
Compositor_Control_Ring_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

@(log_fact = "root: cannot start the compositor: no service ring: status {status}")
Compositor_Service_Ring_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

@(log_fact = "root: the holder of the display gets no role store ({outcome}): it draws with the defaults of its contract, and keeps no choice")
Display_Role_Store_Not_Given :: struct {
	outcome: call_outcome.Call_Outcome,
}

@(log_fact = "root: cannot start the compositor: status {status}")
Compositor_Start_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

@(log_fact = "root: unlock did not start (outcome {outcome}): no named principal can be created or unlocked")
Unlock_Start_Failed :: struct {
	outcome: call_outcome.Call_Outcome,
}

// A start refused by the kernel with a status, and no error of the loader.
@(log_fact = "root: cannot start {refused_process}: status {status}")
Start_Failed :: struct {
	status:          call_outcome.Call_Outcome,
	refused_process: value_kinds.Module_Name_Field,
}

@(log_fact = "root: no choice of a start policy is read: unlock did not start, with the outcome {outcome}")
Start_Policy_Choice_Unread_Unlock_Failed :: struct {
	outcome: call_outcome.Call_Outcome,
}

@(log_fact = "root: the chosen start policy \"{nickname}\" is not read: no connection to the storage service, outcome {outcome}: the rescue start policy starts")
Chosen_Start_Policy_No_Connection :: struct {
	outcome:  call_outcome.Call_Outcome,
	nickname: value_kinds.Module_Name_Field,
}

@(log_fact = "root: the chosen start policy \"{nickname}\" is not started, with the outcome {outcome}: the rescue start policy starts")
Chosen_Start_Policy_Not_Started :: struct {
	outcome:  call_outcome.Call_Outcome,
	nickname: value_kinds.Module_Name_Field,
}

@(log_fact = "root: cannot create the machine parts page: status {status}")
Machine_Parts_Page_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

@(log_fact = "root: the boot pass of settings did not start (outcome {outcome}): the settings are the defaults")
Settings_Boot_Pass_Failed :: struct {
	outcome: call_outcome.Call_Outcome,
}

// The start of the window of settings that waited for a pass, after the
// pass stopped.
@(log_fact = "root: the start of settings that waited for its pass did not start (outcome {outcome})")
Settings_Due_Start_Failed :: struct {
	outcome: call_outcome.Call_Outcome,
}

// The tile of the Control Center asked for the next appearance, and the
// pass of settings did not start.
@(log_fact = "root: the next appearance of the Control Center did not start settings (outcome {outcome})")
Appearance_Next_Not_Started :: struct {
	outcome: call_outcome.Call_Outcome,
}

// A keyboard layout hint from the display holder did not start settings.
@(log_fact = "root: the keyboard layout hint did not start settings (outcome {outcome})")
Keyboard_Layout_Hint_Not_Started :: struct {
	outcome: call_outcome.Call_Outcome,
}

@(log_fact = "root: cannot start the TPM service: status {status}")
Tpm_Service_Start_Failed :: struct {
	status: call_outcome.Call_Outcome,
}

// The registers of the TPM refused: the address in 16 digits with no
// "0x", as system.Hex wrote it.
@(log_fact = "root: no TPM service: the registers of the TPM at {registers} are refused: status {status}")
Tpm_Registers_Refused :: struct {
	registers: value_kinds.Hexadecimal_Sixteen_Digits,
	status:    call_outcome.Call_Outcome_Word,
}
