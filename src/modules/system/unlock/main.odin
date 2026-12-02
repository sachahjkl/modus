// The unlock of a named principal (docs/PRINCIPALS.md): the process that
// keeps the record of a named principal in its private store, and asks for
// its passphrase in its window.
//
// A principal is a key pair: an Ed25519 key, to sign grants, and an X25519
// key, to unlock documents. Its record is the file "principal" of the store
// of this process: its name, its two public keys, and its two secret keys
// sealed with ChaCha20-Poly1305 under a key that Argon2id derives from the
// passphrase and a salt (src/library/driver/principals). A wrong passphrase gives
// another key, and the seal does not open: no passphrase and no hash of it
// is kept or compared.
//
// The root service starts this process at boot. With no file it stops at
// once: the machine runs as principal 0 only, with no unlock. With a file
// it gives the public part of the record to the root service and asks for
// the passphrase; when the seal opens, it tells the root service, which
// starts the session of the principal, and it stops. With that command it
// gives the root service one key: the key of the tag of the disk grant
// table of the principal, which keyed BLAKE2b gives from the secret unlock
// key. The secret keys are then erased. The root service
// starts it again after a lock. To create a principal, the root service
// starts it with a name: the passphrase is typed two times, the keys are
// made from the generator of the process, and the session starts.
//
// The passphrase shows as dots. On a machine with the TPM service and
// Secure Boot on, the file of a new principal has the form sealed by the TPM
// (docs/PRINCIPALS.md, "The keys sealed by the TPM"): the TPM releases a
// secret only to the system of the seal and to the authorization value that
// the passphrase gives, and counts each wrong passphrase; the secret and the
// passphrase together open the keys. A recovery key, shown one time at the
// creation, opens a copy of the keys when the TPM refuses or when the
// passphrase is lost; a new passphrase then seals them again. With no TPM
// service, or with Secure Boot off, the keys are sealed under the passphrase
// alone: the strength of that file is the strength of the passphrase
// against Argon2id with 19 MiB and 2 passes, on a copy of the disk.
//
// It also keeps the record of the machine key, the object "machine" of its
// store, in one of three forms
// (docs/PRINCIPALS.md, "Principal 0 and its machine passphrase";
// docs/PRINCIPALS.md, "The machine passphrase with the TPM";
// docs/PRINCIPALS.md, "The machine key sealed by the TPM"):
//
// - the machine key, 32 random bytes, sealed under the machine passphrase.
//   With the TPM service and Secure Boot on, the TPM seals it with the
//   passphrase, as the keys of a named principal: the TPM counts each wrong
//   machine passphrase, another system opens nothing with the right one,
//   and a recovery key, shown one time, opens a copy. Else the passphrase
//   alone seals it. With either record, and when the root service does not
//   hold the key yet, it asks for the machine passphrase first. The root
//   service starts it with the mode Unlock_Mode.Set_Machine_Passphrase after
//   `machine_passphrase()`;
// - the machine key sealed by the TPM service to PCR 7 and PCR 11, with a
//   copy under a recovery key. At each start the TPM releases the key with
//   no typing; when it refuses (another system, another machine, no TPM),
//   the window asks for the recovery key, and the key is sealed again to
//   the system that runs. The root service starts it with the mode
//   Unlock_Mode.Seal_Machine_Key after `machine_seal()`: the window shows the
//   recovery key one time.
//
// When a record gives the machine key, it gives the root service the key of
// the tag of the disk grant table of principal 0, which the machine key
// gives, and erases the other keys: the root service then needs no key
// that opens a seal.
//
// **What it is for.** It separates who holds the machine (principal 0) from
// a named principal whose processes run in a session of their own, with
// stores of their own. It is the only process that the root service
// believes when it says that a passphrase opened a seal.
//
// **Start**: the root service starts it; no line of the console does.
//
// - At boot, two times on a machine with a TPM service and a data disk:
//   first before the start policy, with no window, to unseal the machine
//   key (Unlock_Mode.Machine_Key_Without_Window), then as a row of the
//   start list; and again after `lock()` in the console.
// - With a name, after `principal_create("alice")` in the console: the
//   window asks for the passphrase two times.
// - During a session, after `passphrase_change()` or
//   `recovery_key_change()` in a console of the session: the window asks
//   for the current passphrase, then for the new one, or shows the new
//   recovery key (docs/PRINCIPALS.md, "A change of the passphrase").
//
// A lock stops it, whatever its mode: no window that a session asked for
// outlives the session (docs/PRINCIPALS.md, "4. The unlock and the lock").
//
// **Grants**, as the root service gives them:
//
// - **Store**: its private store, which holds the file "principal".
// - **Principals**: a ring to the root service for `Principal_Record`,
//   `Principal_Unlock`, `Machine_Key` and `Principal_Change_End` only. No other process can send
//   these commands, so no other process can start a session or give the
//   key of a disk grant table.
// - **Tpm**: the ring and the region of the TPM service, when the system is
//   measured into a TPM: Seal, Unseal, and the read and the write of the
//   TPM pins of its record and its file (modus:contract/tpm_service,
//   pins.odin).
// - **Versions_Erase**: the storage service lets it end the versions of
//   the objects of its own store, with zeros over their blocks
//   ([erase_versions](storage.erase_versions)). No other process has it.
//
// **What a reader sees**: a window with the name of the principal and the
// passphrase as dots; Enter tries it, Backspace removes one byte, Escape
// clears it. The log has, for example:
//
// - `unlock: principal 1 "alice" is locked: its passphrase opens its session`;
// - `unlock: the passphrase of principal 1 "alice" opens its seal; ...`;
// - `unlock: the passphrase of principal 1 "alice" is wrong: ...`;
// - `unlock: the machine passphrase opens the machine key; ...`;
// - `unlock: the TPM releases the machine key: the system is the system of
//   the seal; ...`.
//
// **What it does not prove**: the secret keys sign and decrypt nothing yet;
// the unlock key only gives the key of the tag of the disk grant table.
// With the file under the passphrase alone, a wrong passphrase costs one
// derivation of Argon2id, and nothing counts or slows the tries.
//
// The design: (docs/PRINCIPALS.md, "4. The unlock and the lock").
package unlock

import "base:intrinsics"
import "modus:contract/call_outcome"
import "modus:contract/errors"
import "modus:contract/ring"
import "modus:contract/settings"
import "modus:contract/text_encoding"
import "modus:contract/tpm_service"
import "modus:disk_process"
import "modus:display"
import "modus:graphics"
import "modus:interface"
import "driver:keyboard_layout"
import "driver:principals"
import "modus:random"
import "modus:storage"
import "modus:contract/root_ring"
import "modus:system"
import "driver:tpm2"

// The Argon2id work buffer allocated before ready.
DERIVATION_MEMORY_PAGES :: 4864
#assert(DERIVATION_MEMORY_PAGES == principals.DERIVATION_MEMORY_PAGES)
// The Argon2id work buffer allocated before the first present.
MODULE_START_OBJECTS :: [?]system.Start_Object{DERIVATION_MEMORY_PAGES}

// The tool counts the module, its stack, its window at the largest scale and
// the Argon2id work buffer in MODULE_START_OBJECTS.
MODULE_BUDGET :: system.Stated_Budget{window_width = WIDTH, window_height = HEIGHT}

// The cost record of the export argon2id of the module cryptography: the
// same fields, in the same order (src/modules/libraries/cryptography).
Argon2id_Cost :: struct {
	memory_kibibytes: i64,
	passes:           i64,
	lanes:            i64,
	tag_bytes:        i64,
}

foreign _ {
	@(require_results)
	argon2id :: proc "c" (password, salt: ^string, cost: ^Argon2id_Cost, work: ^system.Bytes_To_Change, result: ^[]u8, error: ^errors.Error_Record) -> (call_outcome.Call_Outcome, i64) ---
	@(require_results)
	seal_with_chacha20_poly1305 :: proc "c" (key, nonce, additional, text: ^string, result: ^[]u8, error: ^errors.Error_Record) -> (call_outcome.Call_Outcome, i64) ---
	@(require_results)
	open_with_chacha20_poly1305 :: proc "c" (key, nonce, additional, sealed: ^string, result: ^[]u8, error: ^errors.Error_Record) -> (call_outcome.Call_Outcome, i64) ---
	@(require_results)
	x25519 :: proc "c" (scalar, point: ^string, result: ^[]u8, error: ^errors.Error_Record) -> (call_outcome.Call_Outcome, i64) ---
	@(require_results)
	ed25519_public_key :: proc "c" (secret: ^string, result: ^[]u8, error: ^errors.Error_Record) -> (call_outcome.Call_Outcome, i64) ---
}

WIDTH :: 520
HEIGHT :: 180
// The bound of an answer of the root service: it answers each command at
// once, so this bound only ends a wait for a service that stopped.
ROOT_ANSWER_LIMIT :: 10_000

records_now, records_before: [320]interface.Draw_Record
text_words_now, text_words_before: [4096 / 4]u32 // Four-byte aligned for Draw_Table path points.
drawing: interface.Window_Drawing

Mode :: enum {
	Unlock, // The passphrase of the principal of the file.
	Create_First, // The passphrase of a new principal.
	Create_Again, // The same passphrase again.
	Machine_Unlock, // The machine passphrase, before the passphrase of a named principal.
	Machine_Create_First, // A new machine passphrase.
	Machine_Create_Again, // The same machine passphrase again.
	Machine_Recovery, // The TPM did not release the machine key: the recovery key, before the passphrase of a named principal.
	Machine_Reseal_First, // The recovery key opened a machine key sealed with the machine passphrase: a new machine passphrase that seals it again.
	Machine_Reseal_Again, // The same machine passphrase again.
	Machine_Reseal_Result, // The new seal after a recovery failed: its sentence, shown until Enter, before the named principal.
	Recovery_Shown, // The recovery key of a new machine key sealed by the TPM, shown one time.
	Principal_Recovery, // The TPM did not release the keys of the named principal: its recovery key.
	Principal_Recovery_Shown, // A new recovery key of a named principal sealed by the TPM, shown one time.
	New_Passphrase_First, // The recovery key or the current passphrase opened the keys: a new passphrase that seals them again.
	New_Passphrase_Again, // The same passphrase again.
	Change_Current, // A change that the principal asked for: its current passphrase, which proves it.
	Change_Result, // The end of a change, shown until Enter: what changed, or why nothing changed.
	Write_Result, // The store did not keep the record or the file whose recovery key was shown: the sentence until Enter.
	Write_Unknown, // The store did not answer the write, and the read back failed: the record or the file may be on the disk, so its recovery key stays shown until Enter.
	Done,
}

// The write that waits for Enter while the window shows a new recovery
// key: nothing is written before its principal wrote the key down, so a
// stop (a lock, a close, a fault) loses no key that nobody saw. A new
// recovery key of a change has its own file (renewed_recovery_file).
Pending_Write :: enum u8 {
	None,
	Principal_Created, // The file of a new principal sealed by the TPM, then its record and its session.
	Machine_Passphrase_Set, // The record of a machine passphrase sealed by the TPM, then the key of the table.
	Machine_Key_Sealed, // The record of a machine key sealed by the TPM alone, then the key of the table.
}
pending_write: Pending_Write

mode: Mode
// The change that the root service started this process for:
// .Change_Passphrase or .New_Recovery_Key. Any other mode, as the zero
// value .Unlock, is no change.
change_mode: principals.Unlock_Mode
principal_found: bool // The store holds the file of a named principal: its unlock comes after the machine key.

// The record of the machine key, as the store gave it, in its form.
machine_form: principals.Machine_Record_Form
machine_file: principals.Machine_File
machine_file_bytes: [principals.MACHINE_FILE_SIZE]u8
machine_tpm_file: principals.Machine_Tpm_File
machine_tpm_file_bytes: [principals.MACHINE_TPM_FILE_SIZE]u8
machine_tpm_passphrase_file: principals.Machine_Tpm_Passphrase_File
machine_tpm_passphrase_file_bytes: [principals.MACHINE_TPM_PASSPHRASE_FILE_SIZE]u8
machine_refusals: u64 // The wrong machine passphrases and recovery keys since the start.
// The machine key that a recovery key opened, until a new machine
// passphrase seals it again by the TPM; erased then, or at Enter with
// nothing. Also a new machine key, while the window shows its recovery
// key, until the write of its record after Enter.
opened_machine_key: [principals.MACHINE_KEY_SIZE]u8

// The TPM service: its ring and its region, when the root service gave
// them. The first tag is random: a completion that an earlier run of this
// process left in the ring never has the tag of a command of this run.
has_tpm: bool
tpm_requests: ring.Ring
tpm_region: []u8
tpm_tag: u32
tpm_process: system.Handle // The TPM service, with the right Read: its state says at once when it stopped.
seal_allowed: bool // The firmware verified the boot program: a seal and a new seal are allowed (principals.VALUE_SEAL_ALLOWED).
// The bound of an answer of the TPM service. It only ends a wait for a TPM
// that does not answer; the service ends each request at its own bound,
// which is below this one, and a stop of the service ends the wait at once.
TPM_ANSWER_LIMIT :: 600_000

// The recovery key of a new seal, as its user reads it, while the window
// shows it; erased when the window ends it.
recovery_text: [principals.RECOVERY_TEXT_SIZE]u8
// The most characters of a typed recovery key: its 39 characters and some
// spaces. The typed text is drawn: a recovery key is copied from paper.
RECOVERY_TYPED_LIMIT :: principals.RECOVERY_TEXT_SIZE + 8
requests: ring.Ring
request_tag: u32
generator: random.Generator
client: storage.Client

name: [principals.NAME_LIMIT]u8
name_length: int
number: u64 // The number of the principal in the root service: a slot of this run.
// The principal identifier: drawn at the creation, read from the file at
// each other run, and given to the root service after the record.
identifier: principals.Principal_Identifier
// The file of the named principal, in its form: under the passphrase alone
// (file), or sealed by the TPM with the passphrase (principal_tpm_file).
principal_form: principals.Principal_Record_Form
file: principals.Principal_File
file_bytes: [principals.FILE_SIZE]u8
principal_tpm_file: principals.Principal_Tpm_File
principal_tpm_file_bytes: [principals.PRINCIPAL_TPM_FILE_SIZE]u8
// The public keys of the named principal, from its file in either form.
signing_public_key: [principals.PUBLIC_KEY_SIZE]u8
unlock_public_key: [principals.PUBLIC_KEY_SIZE]u8
// Public unlock hints read from the principal file (authenticated under seal
// AAD) or captured from the active presentation settings during creation /
// passphrase-proved reseal.
unlock_hints: principals.Unlock_Hints
unlock_hints_loaded: bool
unlock_dead_key: keyboard_layout.Dead_Key_State
unlock_alt_graph_held: bool
// The secret keys that a recovery key, or the current passphrase of a
// change, opened, until a new passphrase seals them again; erased then.
// Also the keys of a new principal, while the window shows its recovery
// key, until the write of its file and the start of its session after
// Enter.
opened_secrets: [principals.SECRET_KEYS_SIZE]u8
// The recovery copy of a named principal under the passphrase alone
// (NON_TPM_RECOVERY_OBJECT), when present and valid in the store.
principal_non_tpm_recovery_present: bool
principal_non_tpm_recovery_bytes: [principals.NON_TPM_RECOVERY_SIZE]u8
// The file with the copy under a new recovery key, while the window shows
// that key: it is written only after Enter, so a key that nobody saw never
// becomes the key of the file.
renewed_recovery_file: principals.Principal_Tpm_File
renewed_recovery_bytes: [principals.PRINCIPAL_TPM_FILE_SIZE]u8
renewed_non_tpm_recovery_bytes: [principals.NON_TPM_RECOVERY_SIZE]u8

typed: [principals.PASSPHRASE_LIMIT]u8
typed_count: int
first: [principals.PASSPHRASE_LIMIT]u8 // The first passphrase of a creation, until the second one.
first_count: int
message: string = ""
message_failed: bool
refusals: u64 // The wrong passphrases since the start.

// The blocks of Argon2id: 19 MiB, one memory object of this process.
work: system.Bytes_To_Change

// erase writes 0 over a secret with volatile stores, which the compiler
// cannot remove.
erase :: proc "contextless" (bytes: []u8) {
	for &item in bytes {
		intrinsics.volatile_store(&item, 0)
	}
}

// Multi-principal chooser state discovered at Unlock start.
Discovered_Principal :: struct {
	slot:        u64,
	name:        [principals.NAME_LIMIT]u8,
	name_length: int,
}
discovered_principals: [principals.PRINCIPAL_CAPACITY]Discovered_Principal
discovered_count: int
discovered_selected: int

// Target slot for Create_Principal (default 1) or Remove_Principal_By_Grant.
creation_slot: u64 = 1
removal_target_slot: u64
removal_target_identifier: principals.Principal_Identifier
removal_target_pin_generation: u64
removal_target_name: [principals.NAME_LIMIT]u8
removal_target_name_length: int

// principal_file_object returns the store object name of `slot`.
principal_file_object :: proc "contextless" (out: ^[32]u8, slot: u64) -> string {
	resolved := slot != principals.MACHINE && slot < principals.PRINCIPAL_CAPACITY ? slot : 1
	obj, _ := principals.principal_file_object_name(out, resolved)
	return obj
}

// principal_recovery_object returns the non-TPM recovery object name of `slot`.
principal_recovery_object :: proc "contextless" (out: ^[32]u8, slot: u64) -> string {
	resolved := slot != principals.MACHINE && slot < principals.PRINCIPAL_CAPACITY ? slot : 1
	obj, _ := principals.principal_recovery_object_name(out, resolved)
	return obj
}

the_name :: proc "contextless" () -> string {
	return string(name[:name_length])
}

// object_versions_erase ends the versions of an object of the store of
// unlock, and the store writes zeros over their blocks. A version of the
// file of a principal opens with the passphrase or the recovery key from
// before a change, and a version of the record of the machine key with the
// seal from before a recovery (src/md/features/version_erase.md). Only
// unlock holds the grant Versions_Erase for it. An object with no version
// changes nothing, so each unlock asks again once the current file or
// record opened: a stop between a write and its erase is repaired then.
object_versions_erase :: proc "contextless" (object: string) {
	error: errors.Error_Record
	measure, status := storage.erase_versions(&client, storage.ROOT, object, &error)
	switch {
	case status == .Failed:
		fields := errors.error_record_fact_fields(error)
		system.log_fact(.Info, Versions_Erase_Failed{kind = fields.kind, unit = fields.unit, operation = fields.operation, argument = fields.argument, value = fields.value, limit = fields.limit, found = fields.found, object = object_field(object)})
	case status != .Ok:
		system.log_fact(.Info, Versions_Not_Erased{status_word = u64(status), object = object_field(object)})
	case measure.versions != 0 || measure.damaged != 0:
		system.log_fact(.Info, Versions_Erased{versions = u64(measure.versions), zeroed = u64(measure.zeroed), kept = u64(measure.kept), damaged = u64(measure.damaged), object = object_field(object)})
	}
}

// root_command sends a command of the principals to the root service and
// waits for its completion. values is passed by pointer so key commands leave
// no copy in the call parameter slot.
root_command :: proc "contextless" (kind: root_ring.Root_Command, values: ^[7]u64) -> (completion: ring.Record, answered: bool) {
	request_tag += 1
	command_record := ring.Record{kind = u32(kind), tag = request_tag, values = values^}
	sent := system.send(&requests.commands, command_record)
	// Key commands carry secrets in values: leave no copy on this stack.
	erase(([^]u8)(&command_record)[:size_of(command_record)])
	if !sent {
		return {}, false
	}
	limit := system.time() + ROOT_ANSWER_LIMIT
	for {
		for record in system.receive(&requests.completions) {
			if record.tag == request_tag {
				return record, true
			}
		}
		wait: system.Wait
		system.wait_records(&wait, &requests.completions)
		if system.wait_end(&wait, limit) >= limit {
			return {}, false
		}
	}
}

// record_give gives the public part of the record and its explicit slot to
// the root service, and checks that the root service assigned that exact slot.
record_give :: proc "contextless" (slot: u64) -> bool {
	key := transmute([4]u64)signing_public_key
	packed := principals.record_name_and_slot_pack(the_name(), slot)
	record_values := [7]u64{key[0], key[1], key[2], key[3], packed[0], packed[1], packed[2]}
	completion, answered := root_command(.Principal_Record, &record_values)
	if !answered || completion.kind != u32(call_outcome.Call_Outcome.Succeeded) {
		system.log_fact(.Info, Record_Not_Taken{outcome = outcome_field(completion.kind), principal_name = principal_name_field()})
		return false
	}
	if slot != principals.MACHINE && completion.values[0] != slot {
		system.log_fact(.Info, Record_Not_Taken{outcome = outcome_field(u32(call_outcome.Call_Outcome.Wrong_State)), principal_name = principal_name_field()})
		return false
	}
	number = completion.values[0]
	words := transmute([4]u64)identifier
	id_values := [7]u64{words[0], words[1], words[2], words[3], number, 0, 0}
	identified, identifier_answered := root_command(.Principal_Identifier, &id_values)
	if !identifier_answered || identified.kind != u32(call_outcome.Call_Outcome.Succeeded) {
		system.log_fact(.Info, Record_Not_Taken{outcome = outcome_field(identified.kind), principal_name = principal_name_field()})
		return false
	}
	return true
}

// identifier_draw draws the identifier of a new principal: 256 bits of the
// generator of this process, refused from a weak seed, as a key is.
identifier_draw :: proc "contextless" () -> bool {
	error: errors.Error_Record
	if !random.fill_for_a_key(&generator, identifier[:], .Processor, &error) || principals.identifier_is_zero(identifier[:]) {
		system.log_fact(.Info, Principal_Not_Created_Seed_Too_Weak{})
		message, message_failed = "The seed of the machine is too weak for a key.", true
		return false
	}
	return true
}

// derive gives the key of a seal from a passphrase and the salt of its
// record.
derive :: proc "contextless" (passphrase: []u8, salt_bytes: []u8, key: ^[principals.KEY_SIZE]u8) -> bool {
	password := string(passphrase)
	salt := string(salt_bytes)
	result := key^[:]
	error: errors.Error_Record
	cost := Argon2id_Cost {
		memory_kibibytes = principals.DERIVATION_MEMORY_KIBIBYTES,
		passes           = principals.DERIVATION_PASSES,
		lanes            = 1,
		tag_bytes        = principals.KEY_SIZE,
	}
	outcome, count := argon2id(&password, &salt, &cost, &work, &result, &error)
	if outcome != .Succeeded || count != principals.KEY_SIZE {
		system.log_fact(.Info, Derivation_Refused{error_kind = error.kind, error_argument = error.argument})
		return false
	}
	return true
}

// public_keys_of gives the two public keys of the two secret keys.
public_keys_of :: proc "contextless" (secrets: ^[principals.SECRET_KEYS_SIZE]u8) -> (signing, unlocking: [principals.PUBLIC_KEY_SIZE]u8, ok: bool) {
	error: errors.Error_Record
	seed := string(secrets^[:32])
	signing_result := signing[:]
	if crypto_outcome, crypto_count := ed25519_public_key(&seed, &signing_result, &error); crypto_outcome != .Succeeded || crypto_count != 32 {
		return {}, {}, false
	}
	base_point: [32]u8
	base_point[0] = 9 // The base point of X25519 (RFC 7748, section 4.1).
	scalar := string(secrets^[32:])
	point := string(base_point[:])
	unlocking_result := unlocking[:]
	if crypto_outcome, crypto_count := x25519(&scalar, &point, &unlocking_result, &error); crypto_outcome != .Succeeded || crypto_count != 32 {
		return {}, {}, false
	}
	return signing, unlocking, true
}

// create makes a new principal: its keys, its file, its record in the root
// service, and its session. With the TPM service and Secure Boot on, the
// TPM seals the keys with the passphrase; else the passphrase alone does.
create :: proc "contextless" () {
	if has_tpm && seal_allowed {
		create_sealed_by_the_tpm()
		return
	}
	if has_tpm {
		system.log_fact(.Info, New_Principal_Sealed_Without_Secure_Boot{})
	} else {
		system.log_fact(.Info, New_Principal_Sealed_Without_Tpm{})
	}
	secrets: [principals.SECRET_KEYS_SIZE]u8
	defer erase(secrets[:])
	error: errors.Error_Record
	// The keys come from the generator of this process, seeded by the root
	// service from the sources of the processor; a weak seed is refused.
	if !random.fill_for_a_key(&generator, secrets[:], .Processor, &error) {
		system.log_fact(.Info, Principal_Not_Created_Seed_Too_Weak{})
		message, message_failed = "The seed of the machine is too weak for a key.", true
		return
	}
	ok: bool
	file.signing_public_key, file.unlock_public_key, ok = public_keys_of(&secrets)
	if !ok {
		message, message_failed = "The module cryptography refused the keys.", true
		return
	}
	if !identifier_draw() {
		return
	}
	file.name, file.name_length = name, name_length
	file.identifier = identifier
	file.hints = unlock_hints_capture()
	unlock_hints = file.hints
	signing_public_key, unlock_public_key = file.signing_public_key, file.unlock_public_key
	principal_form = .Passphrase
	derived, sealed := passphrase_file_seal(&secrets, &file, &file_bytes)
	if !sealed {
		return
	}
	file_obj_buf: [32]u8
	file_obj := principal_file_object(&file_obj_buf, creation_slot)
	if _, status := storage.write(&client, storage.ROOT, file_obj, file_bytes[:]); status != .Ok {
		system.log_fact(.Info, Principal_File_Not_Kept{status_word = u64(status)})
		message, message_failed = "The store did not keep the account.", true
		return
	}
	if !record_give(creation_slot) {
		message, message_failed = "The root service did not take the record.", true
		return
	}
	principal_pin_after_creation(file_bytes[:])
	system.log_fact(.Info, Principal_Created{principal = number, derivation = derivation_field(derived), principal_name = principal_name_field()})
	session_start(&secrets, root_ring.Principal_Key_Origin.New)
}

// active_settings_layout reads the keyboard layout currently active in the
// input service's settings page (default United_States).
active_settings_layout :: proc "contextless" () -> settings.Keyboard_Layout {
	if display.settings_page == nil {
		return .United_States
	}
	if choice, ok := settings.read(display.settings_page); ok {
		return choice.keyboard_layout
	}
	return .United_States
}

// unlock_hints_capture reads the active presentation settings page for the
// keyboard layout in which the passphrase is being typed. Updated into a
// principal file only at creation or after passphrase proof.
unlock_hints_capture :: proc "contextless" () -> (hints: principals.Unlock_Hints) {
	hints.keyboard_layout = active_settings_layout()
	return hints
}

// passphrase_file_seal seals the secret keys in a file of the form under the
// passphrase alone: a new salt and a new nonce, the key of the passphrase
// typed, and the seal. The name and the public keys are in the file
// already. It gives the milliseconds of the derivation. On a failure the
// file can be half written: the caller writes it to the store only on
// success.
passphrase_file_seal :: proc "contextless" (secrets: ^[principals.SECRET_KEYS_SIZE]u8, sealed_file: ^principals.Principal_File, sealed_bytes: ^[principals.FILE_SIZE]u8) -> (derived: u64, ok: bool) {
	key: [principals.KEY_SIZE]u8
	defer erase(key[:])
	error: errors.Error_Record
	// A new salt and a new nonce at each seal: a nonce is never used again
	// under one key.
	if !random.fill_for_a_key(&generator, sealed_file.salt[:], .Processor, &error) || !random.fill_for_a_key(&generator, sealed_file.nonce[:], .Processor, &error) {
		system.log_fact(.Info, Keys_Not_Sealed_Seed_Too_Weak{})
		message, message_failed = "The seed of the machine is too weak for a key.", true
		return 0, false
	}
	started := system.time()
	if !derive(typed[:typed_count], sealed_file.salt[:], &key) {
		message, message_failed = "The key was not derived: cryptography refused it. Try again.", true
		return 0, false
	}
	derived = system.time() - started
	principals.file_encode(sealed_file, sealed_bytes)
	key_text := string(key[:])
	nonce_text := string(sealed_file.nonce[:])
	additional := string(principals.file_additional_data(sealed_bytes))
	text := string(secrets^[:])
	sealed := sealed_file.sealed[:]
	if crypto_outcome, crypto_count := seal_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &text, &sealed, &error); crypto_outcome != .Succeeded || crypto_count != principals.SEALED_SIZE {
		message, message_failed = "The keys were not sealed: cryptography refused the seal.", true
		return 0, false
	}
	principals.file_encode(sealed_file, sealed_bytes)
	return derived, true
}

// public_keys_match says if two secret keys give the public keys of the
// file: a file whose public part does not match its seal is refused.
public_keys_match :: proc "contextless" (secrets: ^[principals.SECRET_KEYS_SIZE]u8) -> bool {
	signing, unlocking, ok := public_keys_of(secrets)
	return ok && signing == signing_public_key && unlocking == unlock_public_key
}

// What the passphrase typed gave when it opened the keys of the file.
Open_Outcome :: enum u8 {
	Opened, // The keys opened, and they give the public keys of the file.
	Derivation_Failed, // Argon2id gave no key.
	Wrong, // A wrong passphrase: the seal does not open, or the TPM refused its value and counted it.
	Locked_Out, // The TPM counted too many wrong passphrases, and refuses each try for now.
	Tpm_Refused, // The TPM did not release the TPM secret: another system, no answer, a record that it did not make.
	Not_Consistent, // The seal opened, and its keys are not the keys of the public part of the file.
}

// principal_keys_open opens the keys of the file of the named principal
// with the passphrase typed, in the form of the file. A wrong passphrase
// gives another key: the open fails. In the form sealed by the TPM, the
// TPM counts it.
principal_keys_open :: proc "contextless" (secrets: ^[principals.SECRET_KEYS_SIZE]u8) -> Open_Outcome {
	if principal_form == .Sealed_By_The_Tpm {
		return principal_tpm_open(secrets)
	}
	key: [principals.KEY_SIZE]u8
	defer erase(key[:])
	if !derive(typed[:typed_count], file.salt[:], &key) {
		return .Derivation_Failed
	}
	error: errors.Error_Record
	key_text := string(key[:])
	nonce_text := string(file.nonce[:])
	additional := string(principals.file_additional_data(&file_bytes))
	sealed := string(file.sealed[:])
	result := secrets^[:]
	if crypto_outcome, crypto_count := open_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &sealed, &result, &error); crypto_outcome != .Succeeded || crypto_count != principals.SECRET_KEYS_SIZE {
		return .Wrong
	}
	// The secret keys must be the keys of the record: a file whose public
	// part does not match its seal is refused.
	if !public_keys_match(secrets) {
		return .Not_Consistent
	}
	return .Opened
}

// passphrase_try opens the keys with the passphrase typed, and starts the
// session. A wrong passphrase opens nothing; when the TPM refuses, the
// window asks for the recovery key.
passphrase_try :: proc "contextless" () {
	secrets: [principals.SECRET_KEYS_SIZE]u8
	defer erase(secrets[:])
	sealed_by_the_tpm := principal_form == .Sealed_By_The_Tpm
	switch principal_keys_open(&secrets) {
	case .Derivation_Failed:
		message, message_failed = "Nothing unlocked: cryptography refused key derivation.", true
	case .Wrong:
		refusals += 1
		if sealed_by_the_tpm {
			system.log_fact(.Info, Passphrase_Wrong_Counted_By_Tpm{principal = number, refusals = refusals, principal_name = principal_name_field()})
			message, message_failed = "Wrong passphrase: the TPM counts each wrong try.", true
		} else {
			system.log_fact(.Info, Passphrase_Wrong{principal = number, refusals = refusals, principal_name = principal_name_field()})
			message, message_failed = "Wrong passphrase: nothing is unlocked.", true
		}
	case .Locked_Out:
		system.log_fact(.Info, Passphrase_Locked_Out{principal = number, principal_name = principal_name_field()})
		principal_recovery_ask("The TPM refuses tries for now: type your recovery key.")
	case .Tpm_Refused:
		principal_recovery_ask("The TPM refused: type your recovery key.")
	case .Not_Consistent:
		if sealed_by_the_tpm {
			system.log_fact(.Info, Keys_Not_Consistent_With_Tpm_Secret{principal = number})
			principal_recovery_ask("The file is not consistent: type your recovery key.")
		} else {
			system.log_fact(.Info, Keys_Do_Not_Match_Public_Keys{principal = number})
			message, message_failed = "The record is not consistent: nothing is unlocked.", true
		}
	case .Opened:
		if sealed_by_the_tpm {
			system.log_fact(.Info, Keys_Released_By_Tpm{principal = number, principal_name = principal_name_field()})
		} else {
			system.log_fact(.Info, Passphrase_Opened_Seal{principal = number, principal_name = principal_name_field()})
		}
		session_start(&secrets, root_ring.Principal_Key_Origin.Opened)
	}
}

// machine_key_give gives the root service the key of the tag of the disk
// grant table of principal 0, which the machine key gives, and nothing
// else: the root service needs no key that opens the record. origin is
// .Opened or .New: the root service writes over a table that does not
// verify only under a key of a new passphrase.
machine_key_give :: proc "contextless" (machine_key: ^[principals.MACHINE_KEY_SIZE]u8, origin: root_ring.Machine_Key_State) -> bool {
	// The current record gave the machine key: an erase that a stop missed
	// is done now, as for the file of a principal. A new key opened no
	// record.
	if origin == .Opened {
		object_versions_erase(principals.MACHINE_OBJECT)
	}
	table_key := disk_process.table_key_of_machine_key(machine_key)
	values := transmute([4]u64)table_key
	defer erase(table_key[:])
	defer erase(([^]u8)(rawptr(&values))[:size_of(values)])
	cmd_values := [7]u64{values[0], values[1], values[2], values[3], u64(origin), 0, 0}
	defer erase(([^]u8)(&cmd_values)[:size_of(cmd_values)])
	completion, answered := root_command(.Machine_Key, &cmd_values)
	if !answered || completion.kind != u32(call_outcome.Call_Outcome.Succeeded) {
		system.log_fact(.Info, Machine_Table_Key_Not_Taken{outcome = outcome_field(completion.kind)})
		return false
	}
	return true
}

// after_machine goes on after the machine passphrase: to the passphrase of
// the named principal of the file, or to the end.
after_machine :: proc "contextless" () {
	erase(typed[:])
	typed_count = 0
	if !principal_found {
		mode = .Done
		return
	}
	principal_ask()
}

// principal_ask asks for the passphrase of the named principal of the file,
// or for its recovery key when its keys are sealed by the TPM and no TPM
// service runs.
principal_ask :: proc "contextless" () {
	if principal_form == .Sealed_By_The_Tpm && !has_tpm {
		system.log_fact(.Info, Principal_Keys_Need_Tpm{principal = number, principal_name = principal_name_field()})
		principal_recovery_ask("No TPM: type your recovery key.")
		return
	}
	mode = .Unlock
	message, message_failed = "", false
	system.log_fact(.Info, Principal_Locked{principal = number, principal_name = principal_name_field()})
}

// no_screen_stop ends a run that needs typing on a machine with no screen,
// with one line that names what cannot be typed and what stays absent. The
// root service starts no `unlock` again on such a machine.
no_screen_stop :: proc "contextless" () -> ! {
	if mode == .Machine_Unlock || mode == .Machine_Recovery {
		system.log_fact(.Info, No_Screen_For_Machine_Passphrase{})
	} else if mode == .Unlock || mode == .Principal_Recovery {
		system.log_fact(.Info, No_Screen_For_Passphrase{principal = number, principal_name = principal_name_field()})
	} else {
		system.log_fact(.Info, No_Screen_For_Window{})
	}
	system.stop(.Done)
}

// principal_recovery_ask asks for the recovery key of the named principal.
principal_recovery_ask :: proc "contextless" (sentence: string) {
	mode = .Principal_Recovery
	message, message_failed = sentence, true
	system.log_fact(.Info, Principal_Recovery_Awaited{principal = number, principal_name = principal_name_field()})
}

// machine_try opens the record of the machine with the machine passphrase
// typed, in the form of the record.
machine_try :: proc "contextless" () {
	if machine_form == .Sealed_By_The_Tpm_With_Passphrase {
		machine_tpm_passphrase_try()
		return
	}
	machine_passphrase_alone_try()
}

// machine_passphrase_alone_try opens the record under the machine
// passphrase alone. A wrong passphrase gives another key: the open fails,
// and the root service receives nothing.
machine_passphrase_alone_try :: proc "contextless" () {
	machine_key: [principals.MACHINE_KEY_SIZE]u8
	defer erase(machine_key[:])
	if !machine_passphrase_alone_open(&machine_key) {
		return
	}
	if !machine_key_give(&machine_key, root_ring.Machine_Key_State.Opened) {
		message, message_failed = "The root service did not take the key.", true
		return
	}
	system.log_fact(.Info, Machine_Passphrase_Opened{})
	after_machine()
}

// machine_passphrase_alone_open opens the machine key under the machine
// passphrase alone, and gives it to no one. A refusal sets the message.
machine_passphrase_alone_open :: proc "contextless" (machine_key: ^[principals.MACHINE_KEY_SIZE]u8) -> bool {
	key: [principals.KEY_SIZE]u8
	defer erase(key[:])
	if !derive(typed[:typed_count], machine_file.salt[:], &key) {
		message, message_failed = "Machine key not opened: cryptography refused key derivation.", true
		return false
	}
	error: errors.Error_Record
	key_text := string(key[:])
	nonce_text := string(machine_file.nonce[:])
	additional := string(principals.machine_file_additional_data(&machine_file_bytes))
	sealed := string(machine_file.sealed[:])
	result := machine_key^[:]
	if crypto_outcome, crypto_count := open_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &sealed, &result, &error); crypto_outcome != .Succeeded || crypto_count != principals.MACHINE_KEY_SIZE {
		machine_refusals += 1
		system.log_fact(.Info, Machine_Passphrase_Wrong{refusals = machine_refusals})
		message, message_failed = "Wrong passphrase: nothing is opened.", true
		return false
	}
	return true
}

// machine_create sets the machine passphrase. With the TPM service and
// Secure Boot on, the TPM seals the machine key with the passphrase; else
// the passphrase alone does.
machine_create :: proc "contextless" () {
	if has_tpm && seal_allowed {
		machine_tpm_passphrase_create()
		return
	}
	if has_tpm {
		system.log_fact(.Info, Machine_Passphrase_Set_Without_Secure_Boot{})
	} else {
		system.log_fact(.Info, Machine_Passphrase_Set_Without_Tpm{})
	}
	machine_passphrase_alone_create()
}

// machine_passphrase_alone_create sets the machine passphrase alone: a new
// machine key, sealed in the record "machine" of the store of this process,
// and the key of the tag to the root service. It writes at most one record
// in a run: after the write it ends with the mode Done, or stops the
// process.
machine_passphrase_alone_create :: proc "contextless" () {
	machine_key: [principals.MACHINE_KEY_SIZE]u8
	key: [principals.KEY_SIZE]u8
	defer erase(machine_key[:])
	defer erase(key[:])
	error: errors.Error_Record
	// The key comes from the generator of this process, seeded by the root
	// service from the sources of the processor; a weak seed is refused.
	if !random.fill_for_a_key(&generator, machine_key[:], .Processor, &error) || !random.fill_for_a_key(&generator, machine_file.salt[:], .Processor, &error) || !random.fill_for_a_key(&generator, machine_file.nonce[:], .Processor, &error) {
		system.log_fact(.Info, Machine_Passphrase_Not_Set_Seed_Too_Weak{})
		message, message_failed = "The seed of the machine is too weak for a key.", true
		return
	}
	started := system.time()
	if !derive(typed[:typed_count], machine_file.salt[:], &key) {
		message, message_failed = "The key was not derived: cryptography refused it. Try again.", true
		return
	}
	derived := system.time() - started
	principals.machine_file_encode(&machine_file, &machine_file_bytes)
	key_text := string(key[:])
	nonce_text := string(machine_file.nonce[:])
	additional := string(principals.machine_file_additional_data(&machine_file_bytes))
	text := string(machine_key[:])
	sealed := machine_file.sealed[:]
	if crypto_outcome, crypto_count := seal_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &text, &sealed, &error); crypto_outcome != .Succeeded || crypto_count != principals.MACHINE_SEALED_SIZE {
		message, message_failed = "The key was not sealed: cryptography refused the seal.", true
		return
	}
	principals.machine_file_encode(&machine_file, &machine_file_bytes)
	if !pin_announce(.Machine_Key, machine_file_bytes[:]) {
		message, message_failed = "The pin of the TPM refuses the record.", true
		return
	}
	if _, status := storage.write(&client, storage.ROOT, principals.MACHINE_OBJECT, machine_file_bytes[:]); status != .Ok {
		system.log_fact(.Info, Machine_Passphrase_Record_Not_Kept{status_word = u64(status)})
		message, message_failed = "The store did not keep the record.", true
		return
	}
	pin_settle(.Machine_Key, machine_file_bytes[:])
	system.log_fact(.Info, Machine_Passphrase_Set{derivation = derivation_field(derived)})
	// The record is on the disk now: this run never writes a second one.
	// A root service that answers late can still take this key, and a new
	// record would then hold another key than the root service.
	if !machine_key_give(&machine_key, root_ring.Machine_Key_State.New) {
		system.log_fact(.Info, Machine_Passphrase_Key_Not_Taken{})
		erase(machine_key[:])
		erase(key[:])
		erase(typed[:])
		erase(first[:])
		system.stop(.Failed)
	}
	mode = .Done
}

// tpm_open maps the ring and the region of the TPM service, when the root
// service gave them, and drops each completion that an earlier run of this
// process left in the ring.
tpm_open :: proc "contextless" (ctx: ^system.Context) {
	seal_allowed = ctx.values[principals.VALUE_SEAL_ALLOWED] == 1
	if ctx.handles[tpm_service.GRANT_RING] == 0 || ctx.handles[tpm_service.GRANT_REGION] == 0 || ctx.handles[tpm_service.GRANT_SERVICE] == 0 {
		return
	}
	tpm_process = ctx.handles[tpm_service.GRANT_SERVICE]
	// The root service gave the TPM: from here on, a record or a file is
	// checked against its pin, and no failure of the service makes that
	// check pass (pins.odin).
	tpm_granted = true
	if !tpm_service_runs() {
		system.log_fact(.Info, Tpm_Service_Stopped_At_Start{})
		return
	}
	status: call_outcome.Call_Outcome
	if tpm_requests, status = system.ring_open(ctx.handles[tpm_service.GRANT_RING]); status != .Succeeded {
		system.log_fact(.Info, Tpm_Ring_Not_Opened{status = status_field(u32(status))})
		return
	}
	address, map_status := system.memory_map(ctx.handles[tpm_service.GRANT_REGION], {.Write})
	if map_status != .Succeeded {
		system.ring_close(&tpm_requests)
		system.log_fact(.Info, Tpm_Region_Not_Mapped{status = status_field(u32(map_status))})
		return
	}
	tpm_region = ([^]u8)(address)[:tpm_service.REGION_SIZE]
	// A run that stopped during a request (a lock stops a change) can have
	// left an authorization value or a secret in the region.
	erase(tpm_region[tpm_service.REGION_AUTHORIZATION:][:tpm_service.AUTHORIZATION_SIZE])
	erase(tpm_region[tpm_service.REGION_SECRET:][:tpm_service.SECRET_SIZE])
	for {
		_, has_record := system.receive(&tpm_requests.completions)
		if !has_record {
			break
		}
	}
	tag_bytes: [4]u8
	random.fill(&generator, tag_bytes[:])
	tpm_tag = transmute(u32)tag_bytes
	has_tpm = true
}

// tpm_service_runs says if the TPM service has not stopped.
tpm_service_runs :: proc "contextless" () -> bool {
	state, _, _ := system.process_state(tpm_process)
	return state != .Stopped && state != .None
}

// tpm_request sends one command to the TPM service and waits for its
// completion. The stop of the service is an event of this thread, as it
// holds the handle of the service: the wait ends at once, and no TPM is
// asked again in this run. outcome is the call outcome of the completion
// and record the error record of a failure, read only when answered.
tpm_request :: proc "contextless" (command: tpm_service.Command, values: [7]u64) -> (completion: ring.Record, outcome: call_outcome.Call_Outcome, record: errors.Error_Record, answered: bool) {
	tpm_tag += 1
	if !system.send(&tpm_requests.commands, ring.Record{kind = u32(command), tag = tpm_tag, values = values}) {
		return {}, .Callee_Unavailable, {}, false
	}
	reports := tpm_service.wait_reports_start(system.time())
	limit := reports.started + TPM_ANSWER_LIMIT
	request_words := tpm_request_field(command)
	for {
		wait := system.wait_begin()
		for record in system.receive(&tpm_requests.completions) {
			if record.tag != tpm_tag {
				continue
			}
			// The one border of the completion: an answer that this process
			// cannot read is said here, and the caller takes it as no answer.
			read, failure := call_outcome.completion_outcome(record.kind, record.values)
			if read == .Answer_Unreadable {
				system.log_fact(.Info, Tpm_Status_Unknown{outcome_word = u64(record.kind), command = u64(command)})
				return record, read, failure, false
			}
			return record, read, failure, true
		}
		if !tpm_service_runs() {
			system.log_fact(.Info, Tpm_Service_Stopped_During_Request{})
			has_tpm = false
			return {}, .Callee_Unavailable, {}, false
		}
		system.wait_records(&wait, &tpm_requests.completions)
		// The wait wakes at its bound or at its next wait report,
		// whichever comes first: a long wait says what it waits for while
		// it waits (src/md/features/tpm_sealed_machine_key.md, "A wait that
		// is long").
		now := system.wait_end(&wait, min(limit, tpm_service.wait_report_next(reports)))
		if now >= limit {
			system.log_fact(.Warning, Tpm_Wait_Bound_Reached{waited_milliseconds = now - reports.started, tpm_request = request_words})
			return {}, .Deadline_Passed_During_The_Call, {}, false
		}
		if due, passed_seconds := tpm_service.wait_report_due(&reports, now); due {
			system.log_fact(.Warning, Tpm_Wait_Passed{passed_seconds = passed_seconds, waited_milliseconds = now - reports.started, tpm_request = request_words})
		}
	}
}

// tpm_refusal_log writes why the TPM service did not do a request, from its
// outcome and its record (tpm_service, "The kind of a completion record").
// outcome is read only when answered.
tpm_refusal_log :: proc "contextless" (what: string, outcome: call_outcome.Call_Outcome, record: errors.Error_Record, answered: bool) {
	if !answered {
		system.log_fact(.Info, Tpm_No_Answer{request = request_field(what)})
		return
	}
	switch outcome {
	case .Succeeded:
		// No refusal: nothing to write.
	case .Wrong_State:
		system.log_fact(.Info, Tpm_Policy_Fails{request = request_field(what)})
	case .Callee_Unavailable:
		if record.kind != i64(errors.Kind.Device) {
			system.log_fact(.Info, Tpm_Refused_With_Response_Code{response_code = sixteen_digits_field(cast(u64)record.found), command_code = sixteen_digits_field(cast(u64)record.value), request = request_field(what)})
		} else if step, step_ok := tpm_service.device_step_of_word(cast(u64)record.found); step_ok && step != .None {
			// .None is no failed step: a failure of the device with it
			// names no step.
			system.log_fact(.Info, Tpm_Interface_Failed{request = request_field(what), step = step_field(step)})
		} else {
			system.log_fact(.Info, Tpm_Interface_Step_Unknown{step_word = cast(u64)record.found, request = request_field(what)})
		}
	case .Argument_Refused:
		// A wrong authorization value: the caller says it, with the name
		// of the principal.
		if record.kind == i64(errors.Kind.Not_Authentic) && !tpm_service.unseal_authorization_wrong(outcome, record) {
			system.log_fact(.Info, Tpm_Not_Authentic{request = request_field(what)})
		}
	case .Callee_Busy:
		// The caller says it, with the name of the principal.
	case .Budget_Or_Capacity_Exhausted:
		// Only a command of the measure ring of the root service gets it:
		// from the TPM ring it is no answer to this request.
		system.log_fact(.Info, Tpm_Measure_Limit_Status{request = request_field(what)})
	case .Data_Damaged, .Grant_Or_Right_Missing, .Operation_Unsupported, .Nothing_Has_That_Name, .Name_Already_Taken, .Another_Change_Came_First, .Stopped_After_A_Partial_Change, .Callee_Stopped_During_The_Call, .Connection_Ended_During_The_Call, .Deadline_Passed_During_The_Call, .Answer_Unreadable:
		system.log_fact(.Info, Tpm_Bad_Command{request = request_field(what)})
	}
}

// authorization_put puts an authorization value in the region of the TPM
// service, and gives the authorization of the request: .None with no
// value.
authorization_put :: proc "contextless" (authorization: []u8) -> tpm_service.Authorization {
	if len(authorization) != tpm_service.AUTHORIZATION_SIZE {
		return .None
	}
	copy(tpm_region[tpm_service.REGION_AUTHORIZATION:][:tpm_service.AUTHORIZATION_SIZE], authorization)
	return .Value
}

// tpm_seal asks the TPM service to seal a secret to PCR 7 and PCR 11, with
// an authorization value when one is given (32 bytes; nil for none), and
// puts the four parts of the sealed object in object. On a failure object
// keeps its parts.
tpm_seal :: proc "contextless" (secret: ^[tpm_service.SECRET_SIZE]u8, authorization: []u8, object: ^principals.Sealed_Object) -> bool {
	copy(tpm_region[tpm_service.REGION_SECRET:][:tpm_service.SECRET_SIZE], secret^[:])
	completion, outcome, record, answered := tpm_request(.Seal, {0 = u64(authorization_put(authorization))})
	// The service erases the secret and the value when it takes the
	// request; a service that did not answer can leave them in the region.
	erase(tpm_region[tpm_service.REGION_AUTHORIZATION:][:tpm_service.AUTHORIZATION_SIZE])
	if !answered || outcome != .Succeeded {
		erase(tpm_region[tpm_service.REGION_SECRET:][:tpm_service.SECRET_SIZE])
		tpm_refusal_log("seal", outcome, record, answered)
		return false
	}
	// The counts come from the service: they are checked before a copy.
	if completion.values[0] > tpm2.PUBLIC_AREA_LIMIT || completion.values[1] > tpm2.PRIVATE_AREA_LIMIT || completion.values[2] != u64(tpm2.PCR_SET) || completion.values[3] > tpm2.CREATION_DATA_LIMIT || completion.values[4] > tpm2.CREATION_TICKET_LIMIT {
		system.log_fact(.Info, Tpm_Seal_Parts_Refused{})
		return false
	}
	public_bytes, private_bytes := int(completion.values[0]), int(completion.values[1])
	creation_bytes, ticket_bytes := int(completion.values[3]), int(completion.values[4])
	object^ = {}
	copy(object.public_area[:public_bytes], tpm_region[tpm_service.REGION_PUBLIC_AREA:][:public_bytes])
	copy(object.private_area[:private_bytes], tpm_region[tpm_service.REGION_PRIVATE_AREA:][:private_bytes])
	copy(object.creation_data[:creation_bytes], tpm_region[tpm_service.REGION_CREATION_DATA:][:creation_bytes])
	copy(object.creation_ticket[:ticket_bytes], tpm_region[tpm_service.REGION_CREATION_TICKET:][:ticket_bytes])
	object.public_bytes, object.private_bytes = public_bytes, private_bytes
	object.creation_bytes, object.ticket_bytes = creation_bytes, ticket_bytes
	return true
}

// tpm_unseal asks the TPM service for the secret of a sealed object, with
// an authorization value when one is given. The TPM gives it only while
// PCR 7 and PCR 11 hold the values of the seal, and only to the right
// value. It gives the call outcome of the service: Succeeded with the
// secret.
tpm_unseal :: proc "contextless" (object: ^principals.Sealed_Object, authorization: []u8, secret: ^[tpm_service.SECRET_SIZE]u8) -> (outcome: call_outcome.Call_Outcome, record: errors.Error_Record, answered: bool) {
	public_bytes, private_bytes := object.public_bytes, object.private_bytes
	creation_bytes, ticket_bytes := object.creation_bytes, object.ticket_bytes
	copy(tpm_region[tpm_service.REGION_PUBLIC_AREA:][:public_bytes], object.public_area[:public_bytes])
	copy(tpm_region[tpm_service.REGION_PRIVATE_AREA:][:private_bytes], object.private_area[:private_bytes])
	copy(tpm_region[tpm_service.REGION_CREATION_DATA:][:creation_bytes], object.creation_data[:creation_bytes])
	copy(tpm_region[tpm_service.REGION_CREATION_TICKET:][:ticket_bytes], object.creation_ticket[:ticket_bytes])
	kind := authorization_put(authorization)
	completion: ring.Record
	completion, outcome, record, answered = tpm_request(.Unseal, {0 = u64(public_bytes), 1 = u64(private_bytes), 2 = u64(creation_bytes), 3 = u64(ticket_bytes), 4 = u64(kind)})
	defer erase(tpm_region[tpm_service.REGION_SECRET:][:tpm_service.SECRET_SIZE])
	erase(tpm_region[tpm_service.REGION_AUTHORIZATION:][:tpm_service.AUTHORIZATION_SIZE])
	if !answered {
		tpm_refusal_log("unseal", outcome, record, answered)
		return outcome, record, false
	}
	if outcome != .Succeeded {
		tpm_refusal_log("unseal", outcome, record, answered)
		return outcome, record, true
	}
	if completion.values[0] != tpm_service.SECRET_SIZE {
		system.log_fact(.Info, Tpm_Secret_Size_Wrong{secret_bytes = completion.values[0]})
		return .Answer_Unreadable, errors.error_make(.Bad_Value, .None, 1, i64(completion.values[0]), tpm_service.SECRET_SIZE), true
	}
	copy(secret^[:], tpm_region[tpm_service.REGION_SECRET:][:tpm_service.SECRET_SIZE])
	return .Succeeded, {}, true
}

// machine_key_passes says if a machine key has the key check of the record:
// a key that the TPM or the recovery key gives must have it.
machine_key_passes :: proc "contextless" (machine_key: ^[principals.MACHINE_KEY_SIZE]u8) -> bool {
	check := principals.machine_key_check(machine_key)
	return check == machine_tpm_file.key_check
}

// machine_seal_create makes a machine key sealed by the TPM: the key and a
// recovery key from the generator of this process, the seal by the TPM
// service, the copy under the recovery key, and the record in memory. It
// keeps the text of the recovery key for the window, which shows it one
// time; the record is written after Enter (machine_key_sealed_commit).
machine_seal_create :: proc "contextless" () -> bool {
	machine_key: [principals.MACHINE_KEY_SIZE]u8
	recovery_key: [principals.RECOVERY_KEY_SIZE]u8
	seal_key: [principals.KEY_SIZE]u8
	defer erase(machine_key[:])
	defer erase(recovery_key[:])
	defer erase(seal_key[:])
	error: errors.Error_Record
	machine_tpm_file = {}
	// The keys come from the generator of this process, seeded by the root
	// service from the sources of the processor; a weak seed is refused.
	if !random.fill_for_a_key(&generator, machine_key[:], .Processor, &error) || !random.fill_for_a_key(&generator, recovery_key[:], .Processor, &error) || !random.fill_for_a_key(&generator, machine_tpm_file.recovery_nonce[:], .Processor, &error) {
		system.log_fact(.Info, Machine_Key_Not_Sealed_Seed_Too_Weak{})
		return false
	}
	if !tpm_seal(&machine_key, nil, &machine_tpm_file.object) {
		system.log_fact(.Info, Machine_Key_Not_Sealed_By_Tpm{})
		return false
	}
	machine_tpm_file.pcrs = principals.MACHINE_TPM_PCRS
	machine_tpm_file.key_check = principals.machine_key_check(&machine_key)
	seal_key = principals.recovery_seal_key(&recovery_key)
	principals.machine_tpm_file_encode(&machine_tpm_file, &machine_tpm_file_bytes)
	key_text := string(seal_key[:])
	nonce_text := string(machine_tpm_file.recovery_nonce[:])
	additional := string(principals.machine_tpm_file_additional_data(&machine_tpm_file_bytes))
	text := string(machine_key[:])
	sealed := machine_tpm_file.recovery_sealed[:]
	if crypto_outcome, crypto_count := seal_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &text, &sealed, &error); crypto_outcome != .Succeeded || crypto_count != principals.MACHINE_SEALED_SIZE {
		system.log_fact(.Info, Machine_Key_Recovery_Copy_Failed{})
		return false
	}
	principals.machine_tpm_file_encode(&machine_tpm_file, &machine_tpm_file_bytes)
	// The record goes to the disk only when it decodes: the next start reads
	// it with the same checks.
	if _, _, problem := principals.machine_tpm_file_decode(machine_tpm_file_bytes[:]); problem != .None {
		system.log_fact(.Info, Machine_Tpm_Record_Not_Decoded{problem = problem_field(principals.machine_tpm_file_problem_sentences[problem])})
		return false
	}
	// The record waits in memory until Enter: a stop before it (a lock, a
	// close) leaves no record whose only recovery key nobody wrote down.
	recovery_text = principals.recovery_key_text(&recovery_key)
	opened_machine_key = machine_key
	pending_write = .Machine_Key_Sealed
	system.log_fact(.Info, Machine_Key_Sealed_By_Tpm{})
	return true
}

// machine_key_sealed_commit writes the record of the machine key sealed by
// the TPM after Enter, when the recovery key is written down, and gives the
// root service the key of the table. It writes at most one record in a run:
// the window ends after it, whatever the result.
machine_key_sealed_commit :: proc "contextless" () {
	defer erase(opened_machine_key[:])
	switch machine_record_write(machine_tpm_file_bytes[:]) {
	case .Kept:
		erase(recovery_text[:])
	case .Not_Kept:
		system.log_fact(.Info, Machine_Key_Record_Not_Kept{})
		write_failed()
		return
	case .Unknown:
		system.log_fact(.Info, Machine_Key_Record_Write_Unknown{})
		write_unknown()
		return
	}
	system.log_fact(.Info, Machine_Key_Record_Kept{})
	// The record holds the copy under the recovery key: a root service that
	// does not take the key changes nothing of it.
	if !machine_key_give(&opened_machine_key, root_ring.Machine_Key_State.New) {
		system.log_fact(.Info, Machine_Key_Not_Taken{})
	}
	mode = .Done
}

// write_failed shows, until Enter, that the store did not keep a record or
// a file whose recovery key the window showed: that key opens nothing, and
// nothing is set.
write_failed :: proc "contextless" () {
	erase(recovery_text[:])
	mode = .Write_Result
	message, message_failed = "The store did not keep it: nothing is set. Ask again.", true
}

// write_unknown shows, until Enter again, that the store gave no answer on
// a record or a file whose recovery key the window showed, and that its
// read back failed: it may be on the disk, so its recovery key stays on the
// screen, and the window never says that nothing is set. The root service
// receives nothing in this run; the next start of unlock reads what the
// disk holds. The caller writes the fact that names what was not answered.
write_unknown :: proc "contextless" () {
	mode = .Write_Unknown
	message, message_failed = "The record may be on the disk: keep this recovery key.", true
	if pending_write == .Principal_Created {
		message = "The file may be on the disk: keep this recovery key."
	}
}

// What the unseal at the start gave.
Unseal_Outcome :: enum u8 {
	Opened, // The root service has the key of the table.
	Refused, // The TPM did not release a key that passes its check: the window asks for the recovery key.
	Not_Taken, // The key passed, and the root service did not take it: a recovery key would not help, so the window does not ask for it.
}

// machine_tpm_unseal asks the TPM service for the machine key at the start,
// and gives the root service the key of the table when the key passes its
// check.
machine_tpm_unseal :: proc "contextless" () -> Unseal_Outcome {
	if !has_tpm {
		system.log_fact(.Info, Machine_Key_Needs_Tpm{})
		return .Refused
	}
	machine_key: [principals.MACHINE_KEY_SIZE]u8
	defer erase(machine_key[:])
	if outcome, _, answered := tpm_unseal(&machine_tpm_file.object, nil, &machine_key); !answered || outcome != .Succeeded {
		return .Refused
	}
	if !machine_key_passes(&machine_key) {
		system.log_fact(.Info, Machine_Key_Check_Failed{})
		return .Refused
	}
	if !machine_key_give(&machine_key, root_ring.Machine_Key_State.Opened) {
		system.log_fact(.Info, Machine_Key_Released_Not_Taken{})
		return .Not_Taken
	}
	system.log_fact(.Info, Machine_Key_Released_By_Tpm{})
	return .Opened
}

// machine_reseal seals the machine key again after a recovery, to PCR 7 and
// PCR 11 of the system that runs now: its next start then needs no
// recovery key. The copy under the recovery key and the key check stay:
// the machine key did not change, and the disk grant table keeps its tag.
// With Secure Boot off it does not: an attacker who turns Secure Boot off
// makes the TPM refuse as an update does, and a new seal after the
// recovery would then trust any boot program.
machine_reseal :: proc "contextless" (machine_key: ^[principals.MACHINE_KEY_SIZE]u8) {
	if !has_tpm {
		system.log_fact(.Info, Machine_Key_Not_Resealed_Without_Tpm{})
		return
	}
	if !seal_allowed {
		system.log_fact(.Info, Machine_Key_Not_Resealed_Without_Secure_Boot{})
		return
	}
	// A failed seal leaves the parts of the record as they were.
	renewed := machine_tpm_file.object
	if !tpm_seal(machine_key, nil, &renewed) {
		system.log_fact(.Info, Machine_Key_Not_Resealed{})
		return
	}
	machine_tpm_file.object = renewed
	principals.machine_tpm_file_encode(&machine_tpm_file, &machine_tpm_file_bytes)
	if !pin_announce(.Machine_Key, machine_tpm_file_bytes[:]) {
		return
	}
	if _, status := storage.write(&client, storage.ROOT, principals.MACHINE_OBJECT, machine_tpm_file_bytes[:]); status != .Ok {
		system.log_fact(.Info, Machine_Reseal_Not_Kept{status_word = u64(status)})
		return
	}
	pin_settle(.Machine_Key, machine_tpm_file_bytes[:])
	system.log_fact(.Info, Machine_Key_Resealed{})
	// The record of before holds a seal to the system that the TPM refused:
	// with it, a start of that older system would open the machine key.
	object_versions_erase(principals.MACHINE_OBJECT)
}

// recovery_try opens the copy of the machine key with the recovery key
// typed. A wrong recovery key does not open the seal, and the root service
// receives nothing.
recovery_try :: proc "contextless" () {
	recovery_key, problem := principals.recovery_key_parse(typed[:typed_count])
	defer erase(recovery_key[:])
	if problem != .None {
		message, message_failed = principals.recovery_problem_sentences[problem], true
		return
	}
	seal_key := principals.recovery_seal_key(&recovery_key)
	defer erase(seal_key[:])
	machine_key: [principals.MACHINE_KEY_SIZE]u8
	defer erase(machine_key[:])
	error: errors.Error_Record
	// The copy under the recovery key, in the form of the record. The form
	// sealed by the TPM alone has a key check, as its key from the TPM has
	// no seal of its own; the form with the passphrase has none.
	with_passphrase := machine_form == .Sealed_By_The_Tpm_With_Passphrase
	key_text := string(seal_key[:])
	nonce_text := string(machine_tpm_file.recovery_nonce[:])
	additional := string(principals.machine_tpm_file_additional_data(&machine_tpm_file_bytes))
	sealed := string(machine_tpm_file.recovery_sealed[:])
	if with_passphrase {
		nonce_text = string(machine_tpm_passphrase_file.recovery_nonce[:])
		additional = string(principals.machine_tpm_passphrase_file_recovery_additional_data(&machine_tpm_passphrase_file_bytes))
		sealed = string(machine_tpm_passphrase_file.recovery_sealed[:])
	}
	result := machine_key[:]
	opened_outcome, opened_count := open_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &sealed, &result, &error)
	opened := opened_outcome == .Succeeded && opened_count == principals.MACHINE_KEY_SIZE
	if opened && !with_passphrase {
		opened = machine_key_passes(&machine_key)
	}
	if !opened {
		machine_refusals += 1
		system.log_fact(.Info, Machine_Recovery_Key_Wrong{refusals = machine_refusals})
		message, message_failed = "Wrong recovery key: nothing is opened.", true
		return
	}
	if !machine_key_give(&machine_key, root_ring.Machine_Key_State.Opened) {
		message, message_failed = "The root service did not take the key.", true
		return
	}
	system.log_fact(.Info, Machine_Recovery_Key_Opened{})
	if with_passphrase {
		machine_passphrase_reseal_ask(&machine_key)
		return
	}
	machine_reseal(&machine_key)
	after_machine()
}

// machine_recovery_ask asks for the recovery key of the machine key: the
// TPM did not release it.
machine_recovery_ask :: proc "contextless" (sentence: string) {
	mode = .Machine_Recovery
	message, message_failed = sentence, true
	system.log_fact(.Info, Machine_Recovery_Awaited{})
}

// The owner of the secret that a seal by the TPM with a passphrase guards.
// The two seals derive another authorization value and another seal key,
// so that a value of one never opens the other, and their lines name the
// owner.
Secret_Owner :: enum u8 {
	Machine, // The machine key, under the machine passphrase.
	Named_Principal, // The secret keys of a named principal, under its passphrase.
}

// tpm_passphrase_seal_begin is the start that the two seals share: a new
// TPM secret, salt and nonce, the key of the passphrase typed, the seal of
// the TPM secret by the TPM service with the authorization value of that
// key, and the seal key from the two. salt and nonce are the fields of the
// file of the seal. A failure sets the message of the window and gives
// false; the TPM secret and the key of the passphrase never leave it.
tpm_passphrase_seal_begin :: proc "contextless" (owner: Secret_Owner, salt, nonce: []u8, object: ^principals.Sealed_Object) -> (seal_key: [principals.KEY_SIZE]u8, derived: u64, ok: bool) {
	passphrase_key: [principals.KEY_SIZE]u8
	tpm_secret: [principals.TPM_SECRET_SIZE]u8
	defer erase(passphrase_key[:])
	defer erase(tpm_secret[:])
	error: errors.Error_Record
	// The secret, the salt and the nonce come from the generator of this
	// process, seeded by the root service from the sources of the
	// processor; a weak seed is refused.
	if !random.fill_for_a_key(&generator, tpm_secret[:], .Processor, &error) || !random.fill_for_a_key(&generator, salt, .Processor, &error) || !random.fill_for_a_key(&generator, nonce, .Processor, &error) {
		switch owner {
		case .Machine:
			system.log_fact(.Info, Machine_Key_Not_Sealed_With_Passphrase_Seed_Too_Weak{})
		case .Named_Principal:
			system.log_fact(.Info, Keys_Not_Sealed_By_Tpm_Seed_Too_Weak{})
		}
		message, message_failed = "The seed of the machine is too weak for a key.", true
		return {}, 0, false
	}
	started := system.time()
	if !derive(typed[:typed_count], salt, &passphrase_key) {
		message, message_failed = "The key was not derived: cryptography refused it. Try again.", true
		return {}, 0, false
	}
	derived = system.time() - started
	authorization: [tpm2.AUTHORIZATION_VALUE_SIZE]u8
	switch owner {
	case .Machine:
		authorization = principals.machine_authorization_value(&passphrase_key)
	case .Named_Principal:
		authorization = principals.principal_authorization_value(&passphrase_key)
	}
	defer erase(authorization[:])
	if !tpm_seal(&tpm_secret, authorization[:], object) {
		switch owner {
		case .Machine:
			system.log_fact(.Info, Machine_Key_Not_Sealed_With_Passphrase{})
			message, message_failed = "The TPM service did not seal the key.", true
		case .Named_Principal:
			system.log_fact(.Info, Principal_Keys_Not_Sealed_By_Tpm{principal_name = principal_name_field()})
			message, message_failed = "The TPM service did not seal the keys.", true
		}
		return {}, 0, false
	}
	switch owner {
	case .Machine:
		seal_key = principals.machine_tpm_passphrase_seal_key(&tpm_secret, &passphrase_key)
	case .Named_Principal:
		seal_key = principals.principal_tpm_seal_key(&tpm_secret, &passphrase_key)
	}
	return seal_key, derived, true
}

// machine_tpm_passphrase_seal seals the machine key in a record of the form
// sealed by the TPM with the machine passphrase: a new salt and a new TPM
// secret, the key of the passphrase typed, the seal by the TPM service with
// its authorization value, and the machine key under the seal key. The copy
// under the recovery key is in the record already. On a failure the record
// can be half written: the caller writes it to the store only on success.
machine_tpm_passphrase_seal :: proc "contextless" (machine_key: ^[principals.MACHINE_KEY_SIZE]u8, sealed_file: ^principals.Machine_Tpm_Passphrase_File, sealed_bytes: ^[principals.MACHINE_TPM_PASSPHRASE_FILE_SIZE]u8) -> bool {
	seal_key, derived, began := tpm_passphrase_seal_begin(.Machine, sealed_file.salt[:], sealed_file.nonce[:], &sealed_file.object)
	defer erase(seal_key[:])
	if !began {
		return false
	}
	error: errors.Error_Record
	sealed_file.pcrs = principals.MACHINE_TPM_PASSPHRASE_PCRS
	principals.machine_tpm_passphrase_file_encode(sealed_file, sealed_bytes)
	key_text := string(seal_key[:])
	nonce_text := string(sealed_file.nonce[:])
	additional := string(principals.machine_tpm_passphrase_file_additional_data(sealed_bytes))
	text := string(machine_key^[:])
	sealed := sealed_file.sealed[:]
	if crypto_outcome, crypto_count := seal_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &text, &sealed, &error); crypto_outcome != .Succeeded || crypto_count != principals.MACHINE_SEALED_SIZE {
		message, message_failed = "The key was not sealed: cryptography refused the seal.", true
		return false
	}
	principals.machine_tpm_passphrase_file_encode(sealed_file, sealed_bytes)
	// The record goes to the disk only when it decodes: the next start reads
	// it with the same checks.
	if _, _, problem := principals.machine_tpm_passphrase_file_decode(sealed_bytes^[:]); problem != .None {
		system.log_fact(.Info, Machine_Tpm_Passphrase_Record_Not_Decoded{problem = problem_field(principals.machine_tpm_passphrase_file_problem_sentences[problem])})
		message, message_failed = "The record does not decode.", true
		return false
	}
	system.log_fact(.Info, Machine_Key_Sealed_With_Passphrase{derivation = derivation_field(derived)})
	return true
}

// machine_tpm_passphrase_create sets a machine passphrase that the TPM
// seals the machine key with: the key and a recovery key from the generator
// of this process, the copy under the recovery key, the seal, and the
// record in memory. The window then shows the recovery key one time; the
// record is written after Enter (machine_passphrase_commit).
machine_tpm_passphrase_create :: proc "contextless" () {
	machine_key: [principals.MACHINE_KEY_SIZE]u8
	recovery_key: [principals.RECOVERY_KEY_SIZE]u8
	defer erase(machine_key[:])
	defer erase(recovery_key[:])
	error: errors.Error_Record
	machine_tpm_passphrase_file = {}
	if !random.fill_for_a_key(&generator, machine_key[:], .Processor, &error) || !random.fill_for_a_key(&generator, recovery_key[:], .Processor, &error) || !random.fill_for_a_key(&generator, machine_tpm_passphrase_file.recovery_nonce[:], .Processor, &error) {
		system.log_fact(.Info, Machine_Passphrase_Not_Set_Seed_Too_Weak{})
		message, message_failed = "The seed of the machine is too weak for a key.", true
		return
	}
	// The copy under the recovery key: its additional data stops before the
	// salt, so it is sealed before the seal by the TPM chooses the salt.
	principals.machine_tpm_passphrase_file_encode(&machine_tpm_passphrase_file, &machine_tpm_passphrase_file_bytes)
	recovery_seal_key := principals.recovery_seal_key(&recovery_key)
	defer erase(recovery_seal_key[:])
	key_text := string(recovery_seal_key[:])
	nonce_text := string(machine_tpm_passphrase_file.recovery_nonce[:])
	additional := string(principals.machine_tpm_passphrase_file_recovery_additional_data(&machine_tpm_passphrase_file_bytes))
	text := string(machine_key[:])
	recovery_sealed := machine_tpm_passphrase_file.recovery_sealed[:]
	if crypto_outcome, crypto_count := seal_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &text, &recovery_sealed, &error); crypto_outcome != .Succeeded || crypto_count != principals.MACHINE_SEALED_SIZE {
		message, message_failed = "Recovery copy not sealed: cryptography refused the seal.", true
		return
	}
	if !machine_tpm_passphrase_seal(&machine_key, &machine_tpm_passphrase_file, &machine_tpm_passphrase_file_bytes) {
		return
	}
	// The record waits in memory until Enter: a stop before it (a lock of
	// the session whose console asked, a close) leaves no record whose only
	// recovery key nobody wrote down, and sets no machine passphrase.
	recovery_text = principals.recovery_key_text(&recovery_key)
	opened_machine_key = machine_key
	pending_write = .Machine_Passphrase_Set
	system.log_fact(.Info, Machine_Passphrase_Recovery_Key_Shown{})
	mode = .Recovery_Shown
	message, message_failed = "Write it down, then press Enter to set the passphrase.", false
}

// machine_passphrase_commit writes the record of the machine passphrase
// sealed by the TPM after Enter, when the recovery key is written down, and
// gives the root service the key of the table. It writes at most one record
// in a run: the window ends after it, whatever the result.
machine_passphrase_commit :: proc "contextless" () {
	defer erase(opened_machine_key[:])
	switch machine_record_write(machine_tpm_passphrase_file_bytes[:]) {
	case .Kept:
		erase(recovery_text[:])
	case .Not_Kept:
		system.log_fact(.Info, Machine_Passphrase_Tpm_Record_Not_Kept{})
		write_failed()
		return
	case .Unknown:
		system.log_fact(.Info, Machine_Passphrase_Record_Write_Unknown{})
		write_unknown()
		return
	}
	machine_form = .Sealed_By_The_Tpm_With_Passphrase
	system.log_fact(.Info, Machine_Passphrase_Sealed_By_Tpm{})
	// The record holds the copy under the recovery key: a root service that
	// does not take the key changes nothing of it.
	if !machine_key_give(&opened_machine_key, root_ring.Machine_Key_State.New) {
		system.log_fact(.Info, Machine_Passphrase_Key_Not_Taken{})
	}
	mode = .Done
}

// machine_tpm_passphrase_try opens a machine key that the TPM seals with
// the machine passphrase: the key of the passphrase gives the authorization
// value, the TPM releases the TPM secret only to it and to the system of the
// seal, and the two together give the seal key. The TPM counts each wrong
// passphrase. When the TPM refuses for another cause, the window asks for
// the recovery key.
machine_tpm_passphrase_try :: proc "contextless" () {
	machine_key: [principals.MACHINE_KEY_SIZE]u8
	defer erase(machine_key[:])
	if !machine_tpm_passphrase_open(&machine_key, recovery_offered = true) {
		return
	}
	if !machine_key_give(&machine_key, root_ring.Machine_Key_State.Opened) {
		message, message_failed = "The root service did not take the key.", true
		return
	}
	system.log_fact(.Info, Machine_Key_Released_To_Passphrase{})
	after_machine()
}

// machine_tpm_passphrase_open opens the machine key that the TPM seals
// with the machine passphrase, and gives it to no one. A refusal sets the
// message; with recovery_offered, a refusal of the TPM asks for the
// recovery key, else it ends the try.
machine_tpm_passphrase_open :: proc "contextless" (machine_key: ^[principals.MACHINE_KEY_SIZE]u8, recovery_offered: bool) -> bool {
	passphrase_key: [principals.KEY_SIZE]u8
	tpm_secret: [principals.TPM_SECRET_SIZE]u8
	defer erase(passphrase_key[:])
	defer erase(tpm_secret[:])
	if !derive(typed[:typed_count], machine_tpm_passphrase_file.salt[:], &passphrase_key) {
		message, message_failed = "Machine key not opened: cryptography refused key derivation.", true
		return false
	}
	authorization := principals.machine_authorization_value(&passphrase_key)
	defer erase(authorization[:])
	unsealed, refusal, answered := tpm_unseal(&machine_tpm_passphrase_file.object, authorization[:], &tpm_secret)
	switch {
	case answered && unsealed == .Succeeded:
	case answered && tpm_service.unseal_authorization_wrong(unsealed, refusal):
		machine_refusals += 1
		system.log_fact(.Info, Machine_Passphrase_Wrong_Counted_By_Tpm{refusals = machine_refusals})
		message, message_failed = "Wrong passphrase: the TPM counts each wrong try.", true
		return false
	case answered && unsealed == .Callee_Busy:
		system.log_fact(.Info, Machine_Passphrase_Locked_Out{})
		machine_open_refused(recovery_offered, "The TPM refuses tries for now: type the recovery key.", "The TPM refuses tries for now: no grant is given.")
		return false
	case:
		machine_open_refused(recovery_offered, "The TPM refused: type the machine recovery key.", "The TPM refused: no grant is given.")
		return false
	}
	seal_key := principals.machine_tpm_passphrase_seal_key(&tpm_secret, &passphrase_key)
	defer erase(seal_key[:])
	error: errors.Error_Record
	key_text := string(seal_key[:])
	nonce_text := string(machine_tpm_passphrase_file.nonce[:])
	additional := string(principals.machine_tpm_passphrase_file_additional_data(&machine_tpm_passphrase_file_bytes))
	sealed := string(machine_tpm_passphrase_file.sealed[:])
	result := machine_key^[:]
	if crypto_outcome, crypto_count := open_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &sealed, &result, &error); crypto_outcome != .Succeeded || crypto_count != principals.MACHINE_KEY_SIZE {
		system.log_fact(.Info, Machine_Key_Not_Consistent_With_Tpm_Secret{})
		machine_open_refused(recovery_offered, "The record is not consistent: type the recovery key.", "The record is not consistent: no grant is given.")
		return false
	}
	return true
}

// machine_open_refused asks for the recovery key at an unlock; the proof of
// a wide grant offers no recovery, and ends with its sentence.
@(private = "file")
machine_open_refused :: proc "contextless" (recovery_offered: bool, recovery_sentence: string, proof_sentence: string) {
	if recovery_offered {
		machine_recovery_ask(recovery_sentence)
		return
	}
	message, message_failed = proof_sentence, true
}

// machine_passphrase_reseal_ask goes on after the recovery key opened a
// machine key sealed with the machine passphrase: with the TPM service and
// Secure Boot on, the window asks for a new machine passphrase, which the
// TPM seals the key again with, to the system that runs. So the recovery
// also replaces a lost machine passphrase. Else nothing is sealed again.
machine_passphrase_reseal_ask :: proc "contextless" (machine_key: ^[principals.MACHINE_KEY_SIZE]u8) {
	switch {
	case !has_tpm:
		system.log_fact(.Info, Machine_Key_Not_Resealed_Without_Tpm{})
	case !seal_allowed:
		system.log_fact(.Info, Machine_Key_Not_Resealed_Without_Secure_Boot{})
	case:
		opened_machine_key = machine_key^
		mode = .Machine_Reseal_First
		message, message_failed = "Type a machine passphrase: the TPM seals the key to it.", false
		system.log_fact(.Info, Machine_Passphrase_Reseal_Awaited{})
		return
	}
	after_machine()
}

// machine_passphrase_reseal seals the machine key that the recovery key
// opened again by the TPM, to the new machine passphrase typed and to the
// system that runs, and writes the record. The copy under the recovery key
// stays. A seal that fails keeps the record as it was: the recovery key
// opens it at the next start too, and the window says it until Enter, so
// nobody believes that the new passphrase opens the key. The opened key is
// erased in each case: the window cannot ask again for a passphrase that it
// has no key to seal.
machine_passphrase_reseal :: proc "contextless" () {
	defer erase(opened_machine_key[:])
	renewed := machine_tpm_passphrase_file
	renewed_bytes: [principals.MACHINE_TPM_PASSPHRASE_FILE_SIZE]u8
	if !machine_tpm_passphrase_seal(&opened_machine_key, &renewed, &renewed_bytes) {
		system.log_fact(.Info, Machine_Key_Not_Resealed{})
		mode = .Machine_Reseal_Result
		message, message_failed = "Not sealed again: the recovery key opens it next start.", true
		return
	}
	if !pin_announce(.Machine_Key, renewed_bytes[:]) {
		mode = .Machine_Reseal_Result
		message, message_failed = "TPM pin refuses the seal: the recovery key opens it.", true
		return
	}
	if _, status := storage.write(&client, storage.ROOT, principals.MACHINE_OBJECT, renewed_bytes[:]); status != .Ok {
		system.log_fact(.Info, Machine_Reseal_Not_Kept{status_word = u64(status)})
		mode = .Machine_Reseal_Result
		message, message_failed = "Store did not keep the seal: the recovery key opens it.", true
		return
	}
	pin_settle(.Machine_Key, renewed_bytes[:])
	machine_tpm_passphrase_file, machine_tpm_passphrase_file_bytes = renewed, renewed_bytes
	system.log_fact(.Info, Machine_Key_Resealed_With_Passphrase{})
	// The record of before holds a seal that the old passphrase opens on
	// the system of that seal. No trial open comes first: the new record
	// keeps the copy under the recovery key byte for byte, and that copy
	// opened in this run, so a fault of the new seal costs one recovery and
	// not the key; a trial unseal would cost a use that the TPM counts.
	object_versions_erase(principals.MACHINE_OBJECT)
	after_machine()
}

// principal_tpm_seal seals the secret keys in a file of the form sealed by
// the TPM: a new salt and a new TPM secret, the key of the passphrase typed,
// the seal by the TPM service with its authorization value, and the keys
// under the seal key. The name, the public keys and the copy under the
// recovery key are in the file already. On a failure the file can be half
// written: the caller writes it to the store only on success.
principal_tpm_seal :: proc "contextless" (secrets: ^[principals.SECRET_KEYS_SIZE]u8, sealed_file: ^principals.Principal_Tpm_File, sealed_bytes: ^[principals.PRINCIPAL_TPM_FILE_SIZE]u8) -> bool {
	seal_key, derived, began := tpm_passphrase_seal_begin(.Named_Principal, sealed_file.salt[:], sealed_file.nonce[:], &sealed_file.object)
	defer erase(seal_key[:])
	if !began {
		return false
	}
	error: errors.Error_Record
	sealed_file.pcrs = principals.PRINCIPAL_TPM_PCRS
	principals.principal_tpm_file_encode(sealed_file, sealed_bytes)
	key_text := string(seal_key[:])
	nonce_text := string(sealed_file.nonce[:])
	additional := string(principals.principal_tpm_file_additional_data(sealed_bytes))
	text := string(secrets^[:])
	sealed := sealed_file.sealed[:]
	if crypto_outcome, crypto_count := seal_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &text, &sealed, &error); crypto_outcome != .Succeeded || crypto_count != principals.SEALED_SIZE {
		message, message_failed = "The keys were not sealed: cryptography refused the seal.", true
		return false
	}
	principals.principal_tpm_file_encode(sealed_file, sealed_bytes)
	// The file goes to the disk only when it decodes: the next start reads
	// it with the same checks.
	if _, _, problem := principals.principal_tpm_file_decode(sealed_bytes^[:]); problem != .None {
		system.log_fact(.Info, Principal_Tpm_File_Not_Decoded{problem = problem_field(principals.principal_tpm_file_problem_sentences[problem])})
		message, message_failed = "Your key file does not decode.", true
		return false
	}
	system.log_fact(.Info, Principal_Keys_Sealed_By_Tpm{derivation = derivation_field(derived), principal_name = principal_name_field()})
	return true
}

// create_sealed_by_the_tpm makes a new principal whose keys the TPM seals
// with its passphrase: the keys and a recovery key from the generator of
// this process, the copy under the recovery key, the seal, and the file in
// memory. The window then shows the recovery key one time; the file, the
// record in the root service and the session come after Enter
// (principal_created_commit).
create_sealed_by_the_tpm :: proc "contextless" () {
	secrets: [principals.SECRET_KEYS_SIZE]u8
	recovery_key: [principals.RECOVERY_KEY_SIZE]u8
	defer erase(secrets[:])
	defer erase(recovery_key[:])
	error: errors.Error_Record
	principal_tpm_file = {}
	if !random.fill_for_a_key(&generator, secrets[:], .Processor, &error) || !random.fill_for_a_key(&generator, recovery_key[:], .Processor, &error) || !random.fill_for_a_key(&generator, principal_tpm_file.recovery_nonce[:], .Processor, &error) {
		system.log_fact(.Info, Principal_Not_Created_Seed_Too_Weak{})
		message, message_failed = "The seed of the machine is too weak for a key.", true
		return
	}
	ok: bool
	principal_tpm_file.signing_public_key, principal_tpm_file.unlock_public_key, ok = public_keys_of(&secrets)
	if !ok {
		message, message_failed = "The module cryptography refused the keys.", true
		return
	}
	if !identifier_draw() {
		return
	}
	principal_tpm_file.name, principal_tpm_file.name_length = name, name_length
	principal_tpm_file.identifier = identifier
	principal_tpm_file.hints = unlock_hints_capture()
	unlock_hints = principal_tpm_file.hints
	signing_public_key, unlock_public_key = principal_tpm_file.signing_public_key, principal_tpm_file.unlock_public_key
	principal_form = .Sealed_By_The_Tpm
	// The copy under the recovery key: its additional data stops before the
	// salt, so it is sealed before the seal by the TPM chooses the salt.
	principals.principal_tpm_file_encode(&principal_tpm_file, &principal_tpm_file_bytes)
	recovery_seal_key := principals.principal_recovery_seal_key(&recovery_key)
	defer erase(recovery_seal_key[:])
	key_text := string(recovery_seal_key[:])
	nonce_text := string(principal_tpm_file.recovery_nonce[:])
	additional := string(principals.principal_tpm_file_recovery_additional_data(&principal_tpm_file_bytes))
	text := string(secrets[:])
	recovery_sealed := principal_tpm_file.recovery_sealed[:]
	if crypto_outcome, crypto_count := seal_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &text, &recovery_sealed, &error); crypto_outcome != .Succeeded || crypto_count != principals.SEALED_SIZE {
		message, message_failed = "Recovery copy not sealed: cryptography refused the seal.", true
		return
	}
	if !principal_tpm_seal(&secrets, &principal_tpm_file, &principal_tpm_file_bytes) {
		return
	}
	// The file waits in memory until Enter, and the keys with it, as the
	// session needs the key of its disk grant table: a stop before Enter
	// leaves no principal whose only recovery key nobody wrote down.
	recovery_text = principals.recovery_key_text(&recovery_key)
	opened_secrets = secrets
	pending_write = .Principal_Created
	system.log_fact(.Info, New_Principal_Sealed_By_Tpm{principal_name = principal_name_field()})
	mode = .Principal_Recovery_Shown
	message, message_failed = "Write it down, then press Enter to create the account.", false
}

// principal_created_commit writes the file of a new principal sealed by
// the TPM after Enter, when its recovery key is written down, then gives
// the record to the root service and starts the session. It writes at most
// one file in a run: the window ends after it, whatever the result, and
// the keys are erased.
principal_created_commit :: proc "contextless" () {
	defer erase(opened_secrets[:])
	switch principal_file_write(principal_tpm_file_bytes[:]) {
	case .Kept:
		erase(recovery_text[:])
	case .Not_Kept:
		system.log_fact(.Info, New_Principal_File_Not_Kept{})
		write_failed()
		return
	case .Unknown:
		system.log_fact(.Info, New_Principal_File_Write_Unknown{})
		write_unknown()
		return
	}
	// The file holds the copy under the recovery key: a root service that
	// does not take the record changes nothing of it.
	if !record_give(creation_slot) {
		system.log_fact(.Info, New_Principal_Record_Not_Taken{})
		mode = .Done
		return
	}
	principal_pin_after_creation(principal_tpm_file_bytes[:])
	system.log_fact(.Info, Principal_Created_Sealed_By_Tpm{principal = number, principal_name = principal_name_field()})
	session_start(&opened_secrets, root_ring.Principal_Key_Origin.New)
	// The keys are erased now: a session that did not start starts at the
	// next start of unlock, which reads the file.
	if mode != .Done {
		system.log_fact(.Info, Session_Not_Started_After_Creation{principal = number})
		mode = .Done
	}
}

// principal_tpm_open opens the keys of a principal whose file the TPM
// seals: the key of the passphrase gives the authorization value, the TPM
// releases the TPM secret only to it and to the system of the seal, and the
// two together give the seal key. The TPM counts each wrong passphrase.
principal_tpm_open :: proc "contextless" (secrets: ^[principals.SECRET_KEYS_SIZE]u8) -> Open_Outcome {
	passphrase_key: [principals.KEY_SIZE]u8
	tpm_secret: [principals.TPM_SECRET_SIZE]u8
	defer erase(passphrase_key[:])
	defer erase(tpm_secret[:])
	if !derive(typed[:typed_count], principal_tpm_file.salt[:], &passphrase_key) {
		return .Derivation_Failed
	}
	authorization := principals.principal_authorization_value(&passphrase_key)
	defer erase(authorization[:])
	unsealed, refusal, answered := tpm_unseal(&principal_tpm_file.object, authorization[:], &tpm_secret)
	switch {
	case answered && unsealed == .Succeeded:
	case answered && tpm_service.unseal_authorization_wrong(unsealed, refusal):
		return .Wrong
	case answered && unsealed == .Callee_Busy:
		return .Locked_Out
	case:
		return .Tpm_Refused
	}
	seal_key := principals.principal_tpm_seal_key(&tpm_secret, &passphrase_key)
	defer erase(seal_key[:])
	error: errors.Error_Record
	key_text := string(seal_key[:])
	nonce_text := string(principal_tpm_file.nonce[:])
	additional := string(principals.principal_tpm_file_additional_data(&principal_tpm_file_bytes))
	sealed := string(principal_tpm_file.sealed[:])
	result := secrets^[:]
	if crypto_outcome, crypto_count := open_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &sealed, &result, &error); crypto_outcome != .Succeeded || crypto_count != principals.SECRET_KEYS_SIZE || !public_keys_match(secrets) {
		return .Not_Consistent
	}
	return .Opened
}

// change_proof_try opens the keys with the current passphrase typed, the
// proof of a change. In the form sealed by the TPM, the TPM counts a wrong
// one, as at an unlock. When the keys open, the change goes on: a new
// passphrase, or a new recovery key. A refusal changes nothing, and the
// window asks again.
change_proof_try :: proc "contextless" () {
	secrets: [principals.SECRET_KEYS_SIZE]u8
	defer erase(secrets[:])
	sealed_by_the_tpm := principal_form == .Sealed_By_The_Tpm
	switch principal_keys_open(&secrets) {
	case .Derivation_Failed:
		message, message_failed = "Nothing changed: cryptography refused key derivation.", true
	case .Wrong:
		refusals += 1
		if sealed_by_the_tpm {
			system.log_fact(.Info, Current_Passphrase_Wrong_Counted_By_Tpm{principal = number, refusals = refusals, principal_name = principal_name_field()})
			message, message_failed = "Wrong passphrase: the TPM counts each wrong try.", true
		} else {
			system.log_fact(.Info, Current_Passphrase_Wrong{principal = number, refusals = refusals, principal_name = principal_name_field()})
			message, message_failed = "Wrong passphrase: nothing changes.", true
		}
	case .Locked_Out:
		system.log_fact(.Info, Change_Locked_Out{principal = number, principal_name = principal_name_field()})
		message, message_failed = "The TPM refuses tries for now: nothing changes.", true
	case .Tpm_Refused:
		system.log_fact(.Info, Change_Tpm_Refused{principal = number, principal_name = principal_name_field()})
		message, message_failed = "The TPM refused: nothing changes.", true
	case .Not_Consistent:
		system.log_fact(.Info, Change_Keys_Not_Consistent{principal = number})
		message, message_failed = "The file is not consistent: nothing changes.", true
	case .Opened:
		system.log_fact(.Info, Current_Passphrase_Opened{principal = number, principal_name = principal_name_field()})
		if change_mode == .Prove_Wide_Grant {
			proof_given()
			return
		}
		if change_mode == .New_Recovery_Key {
			recovery_key_prepare(&secrets)
			return
		}
		if change_mode == .Remove_Principal {
			principal_remove_execute()
			return
		}
		if change_mode == .Remove_Principal_By_Grant {
			principal_remove_by_grant_execute()
			return
		}
		opened_secrets = secrets
		mode = .New_Passphrase_First
		message, message_failed = "Type the new passphrase.", false
	}
}

// principal_remove_record_write encodes and durably writes a Removal_Record.
@(private = "file")
principal_remove_record_write :: proc "contextless" (record: principals.Removal_Record) -> bool {
	encoded: [principals.REMOVAL_RECORD_SIZE]u8
	if principals.removal_record_encode(record, &encoded) != .None {
		return false
	}
	return object_write(principals.REMOVAL_OBJECT, encoded[:]) == .Kept
}

// principal_stores_reclaim asks the root service to durably mark every
// encrypted store belonging to the removed principal for keyless reclamation.
@(private = "file")
principal_stores_reclaim :: proc "contextless" (slot: u64, id: principals.Principal_Identifier) -> bool {
	words := transmute([4]u64)id
	cmd := [7]u64{words[0], words[1], words[2], words[3], slot, 0, 0}
	completion, answered := root_command(.Principal_Stores_Reclaim, &cmd)
	return answered && completion.kind == u32(call_outcome.Call_Outcome.Succeeded)
}

// principal_remove_run_steps drives a durable Removal_Record forward through
// every remaining idempotent step until the marker object is cleared.
@(private = "file")
principal_remove_run_steps :: proc "contextless" (start_record: principals.Removal_Record) -> bool {
	current := start_record
	// Rely strictly on the target's durable pin_generation so an actor's TPM
	// pin state loaded during Remove_Principal_By_Grant never leaks into
	// target removal.
	has_tpm_pin := tpm_granted && current.pin_generation != 0
	file_obj_buf, rec_obj_buf: [32]u8
	file_obj := principal_file_object(&file_obj_buf, u64(current.slot))
	rec_obj := principal_recovery_object(&rec_obj_buf, u64(current.slot))
	for {
		action := principals.removal_next_action(current, has_tpm_pin)
		switch action {
		case .Erase_Keys:
			object_versions_erase(file_obj)
			object_versions_erase(rec_obj)
			next, prob := principals.removal_step_advance(current, .Keys_Erased)
			if prob != .None || !principal_remove_record_write(next) {
				system.log_fact(.Info, Principal_Removal_Failed{principal = u64(current.slot), step = u64(current.step)})
				return false
			}
			current = next
		case .Delete_File:
			_, file_status := storage.remove(&client, storage.ROOT, file_obj)
			if file_status != .Ok && file_status != .Absent {
				system.log_fact(.Info, Principal_Removal_Failed{principal = u64(current.slot), step = u64(current.step)})
				return false
			}
			_, rec_status := storage.remove(&client, storage.ROOT, rec_obj)
			if rec_status != .Ok && rec_status != .Absent {
				system.log_fact(.Info, Principal_Removal_Failed{principal = u64(current.slot), step = u64(current.step)})
				return false
			}
			next, prob := principals.removal_step_advance(current, .File_Deleted)
			if prob != .None || !principal_remove_record_write(next) {
				system.log_fact(.Info, Principal_Removal_Failed{principal = u64(current.slot), step = u64(current.step)})
				return false
			}
			current = next
		case .Mark_Stores:
			if !principal_stores_reclaim(u64(current.slot), current.identifier) {
				system.log_fact(.Info, Principal_Removal_Failed{principal = u64(current.slot), step = u64(current.step)})
				return false
			}
			next, prob := principals.removal_step_advance(current, .Stores_Marked)
			if prob != .None || !principal_remove_record_write(next) {
				system.log_fact(.Info, Principal_Removal_Failed{principal = u64(current.slot), step = u64(current.step)})
				return false
			}
			current = next
		case .Free_Pin:
			if !principal_pin_free(u64(current.slot), current.identifier, has_tpm_pin) {
				system.log_fact(.Info, Principal_Removal_Failed{principal = u64(current.slot), step = u64(current.step)})
				return false
			}
			next, prob := principals.removal_step_advance(current, .Pin_Freed)
			if prob != .None || !principal_remove_record_write(next) {
				system.log_fact(.Info, Principal_Removal_Failed{principal = u64(current.slot), step = u64(current.step)})
				return false
			}
			current = next
		case .Clear_Marker:
			_, clear_status := storage.remove(&client, storage.ROOT, principals.REMOVAL_OBJECT)
			if clear_status != .Ok && clear_status != .Absent {
				system.log_fact(.Info, Principal_Removal_Failed{principal = u64(current.slot), step = u64(current.step)})
				return false
			}
			system.log_fact(.Info, Principal_Removed{principal = u64(current.slot)})
			return true
		}
	}
}

// principal_remove_execute writes the durable removal marker before the first
// destructive step, executes all removal steps, and reports Principal_Removed
// to the root service.
@(private = "file")
principal_remove_execute :: proc "contextless" () {
	record := principals.Removal_Record {
		slot           = u32(number),
		step           = .Marked,
		pin_generation = principal_pin.generation,
		identifier     = identifier,
	}
	if !principal_remove_record_write(record) {
		system.log_fact(.Info, Principal_Removal_Failed{principal = number, step = u64(record.step)})
		change_end(.Store_Failed)
		return
	}
	if !principal_remove_run_steps(record) {
		change_end(.Store_Failed)
		return
	}
	change_end(.Principal_Removed)
}

// principal_remove_by_grant_execute executes durable removal of
// `removal_target_slot` after the actor holding the Principals machine grant
// proved its own passphrase. Reads no secret of the target.
@(private = "file")
principal_remove_by_grant_execute :: proc "contextless" () {
	record := principals.Removal_Record {
		slot           = u32(removal_target_slot),
		step           = .Marked,
		pin_generation = removal_target_pin_generation,
		identifier     = removal_target_identifier,
	}
	if !principal_remove_record_write(record) {
		system.log_fact(.Info, Principal_Removal_Failed{principal = removal_target_slot, step = u64(record.step)})
		change_end(.Store_Failed)
		return
	}
	if !principal_remove_run_steps(record) {
		change_end(.Store_Failed)
		return
	}
	change_end(.Principal_Removed)
}

// principal_removal_resume checks for an interrupted durable removal record
// left by a crash or power loss and finishes it idempotently before unlock
// reads the principal file.
@(private = "file")
principal_removal_resume :: proc "contextless" () {
	buffer: [principals.REMOVAL_RECORD_SIZE + 1]u8
	bytes, present, read_status := storage.read(&client, storage.ROOT, principals.REMOVAL_OBJECT, buffer[:])
	if read_status != .Ok {
		system.log_fact(.Info, Principal_File_Not_Read{status_word = u64(read_status)})
		system.stop(.Failed)
	}
	if !present {
		return
	}
	record, problem := principals.removal_record_decode(bytes)
	if problem != .None {
		system.log_fact(.Info, Principal_Removal_Failed{principal = 0, step = u64(problem)})
		system.stop(.Refused)
	}
	system.log_fact(.Info, Principal_Removal_Resumed{principal = u64(record.slot), step = u64(record.step)})
	if !principal_remove_run_steps(record) {
		system.stop(.Failed)
	}
}

// The principal whose passphrase proves a wide grant, and whether it is the
// machine passphrase of principal 0 (src/md/features/wide_grants.md, "The
// path of a grant, end to end").
proof_principal: u64
proof_by_machine_passphrase: bool

// prove_start reads the record of the principal that the root service
// names, and asks for its passphrase. A principal with no passphrase that
// proves it here (no record, or a machine key that the TPM alone seals)
// ends the run with Refused: no grant.
prove_start :: proc "contextless" (requested_principal: u64) {
	change_mode = .Prove_Wide_Grant
	proof_principal = requested_principal
	present := false
	if requested_principal == principals.MACHINE {
		present = machine_record_read() == .Present
	} else if requested_principal < principals.PRINCIPAL_CAPACITY {
		present = principal_file_read_slot(requested_principal)
	}
	if problem := principals.proof_problem(requested_principal, present, machine_form, has_tpm, number); problem != .None {
		system.log_fact(.Info, Wide_Grant_Proof_Not_Possible{principal = requested_principal, problem_code = u64(problem)})
		proof_end(.Refused)
		system.stop(.Refused)
	}
	proof_by_machine_passphrase = requested_principal == principals.MACHINE
	message = proof_by_machine_passphrase ? "type the machine passphrase to give the wide grant" : "type your passphrase to give the wide grant"
	mode = .Change_Current
	system.log_fact(.Info, Wide_Grant_Proof_Asked{principal = requested_principal})
}

// proof_try opens the keys of the principal, or the machine key, with the
// passphrase typed, and gives them to no one: the open is the proof. A
// wrong passphrase leaves the window open.
proof_try :: proc "contextless" () {
	if !proof_by_machine_passphrase {
		change_proof_try()
		return
	}
	machine_key: [principals.MACHINE_KEY_SIZE]u8
	defer erase(machine_key[:])
	opened := false
	switch machine_form {
	case .Passphrase:
		opened = machine_passphrase_alone_open(&machine_key)
	case .Sealed_By_The_Tpm_With_Passphrase:
		opened = machine_tpm_passphrase_open(&machine_key, recovery_offered = false)
	case .Unknown, .Sealed_By_The_Tpm:
		message, message_failed = "The machine key opens with no passphrase: no grant is given.", true
	}
	if opened {
		proof_given()
	}
}

// proof_given ends a proof that opened the keys.
proof_given :: proc "contextless" () {
	system.log_fact(.Info, Wide_Grant_Proof_Given{principal = proof_principal})
	proof_end(.Proved)
	mode = .Done
}

// proof_end tells the root service how the proof ended. The root service
// binds it to the terms of the screen; this process sees no terms.
proof_end :: proc "contextless" (outcome: root_ring.Wide_Grant_Proof_Outcome) {
	proof_values := [7]u64{4 = proof_principal, 5 = u64(outcome)}
	completion, answered := root_command(.Wide_Grant_Proof, &proof_values)
	if !answered || call_outcome.Call_Outcome(completion.kind) != .Succeeded {
		system.log_fact(.Info, Wide_Grant_Proof_Not_Taken{status = status_field(completion.kind)})
	}
}

// recovery_key_prepare makes a new recovery key after the proof of a
// change: a new key and a new nonce from the generator of this process, and
// the copy of the keys under it, in a file that waits in memory. The
// passphrase and the seal by the TPM stay: the additional data of the copy
// stops before the salt, and the seal under the seal key stops before the
// copy. The window shows the new key first; the file is written only after
// Enter (recovery_key_commit), so a key that the principal never saw never
// becomes the key of the file. A failure here keeps the file as it was.
recovery_key_prepare :: proc "contextless" (secrets: ^[principals.SECRET_KEYS_SIZE]u8) {
	recovery_key: [principals.RECOVERY_KEY_SIZE]u8
	defer erase(recovery_key[:])
	error: errors.Error_Record
	if principal_form == .Passphrase {
		nonce: [principals.NONCE_SIZE]u8
		if !random.fill_for_a_key(&generator, recovery_key[:], .Processor, &error) || !random.fill_for_a_key(&generator, nonce[:], .Processor, &error) {
			system.log_fact(.Info, Recovery_Key_Kept_Seed_Too_Weak{principal = number})
			change_end(.Seed_Too_Weak)
			return
		}
		if principals.non_tpm_recovery_seal(number, the_name(), secrets, &recovery_key, &nonce, &renewed_non_tpm_recovery_bytes) != .None {
			system.log_fact(.Info, Recovery_Key_Kept_Seal_Failed{principal = number})
			change_end(.Seal_Failed)
			return
		}
		// Verify the newly built recovery record opens back to the exact keys
		// before showing the recovery key or writing to storage.
		reopened: [principals.SECRET_KEYS_SIZE]u8
		defer erase(reopened[:])
		if _, open_problem := principals.non_tpm_recovery_open(renewed_non_tpm_recovery_bytes[:], &recovery_key, number, &reopened); open_problem != .None || reopened != secrets^ {
			system.log_fact(.Info, Recovery_Key_Kept_Seal_Failed{principal = number})
			change_end(.Seal_Failed)
			return
		}
		recovery_text = principals.recovery_key_text(&recovery_key)
		system.log_fact(.Info, Recovery_Key_Renewed{principal = number, principal_name = principal_name_field()})
		mode = .Principal_Recovery_Shown
		message, message_failed = "Write it down, then press Enter to write the file.", false
		return
	}
	renewed_recovery_file = principal_tpm_file
	if !random.fill_for_a_key(&generator, recovery_key[:], .Processor, &error) || !random.fill_for_a_key(&generator, renewed_recovery_file.recovery_nonce[:], .Processor, &error) {
		system.log_fact(.Info, Recovery_Key_Kept_Seed_Too_Weak{principal = number})
		change_end(.Seed_Too_Weak)
		return
	}
	recovery_seal_key := principals.principal_recovery_seal_key(&recovery_key)
	defer erase(recovery_seal_key[:])
	principals.principal_tpm_file_encode(&renewed_recovery_file, &renewed_recovery_bytes)
	key_text := string(recovery_seal_key[:])
	nonce_text := string(renewed_recovery_file.recovery_nonce[:])
	additional := string(principals.principal_tpm_file_recovery_additional_data(&renewed_recovery_bytes))
	text := string(secrets^[:])
	recovery_sealed := renewed_recovery_file.recovery_sealed[:]
	if crypto_outcome, crypto_count := seal_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &text, &recovery_sealed, &error); crypto_outcome != .Succeeded || crypto_count != principals.SEALED_SIZE {
		system.log_fact(.Info, Recovery_Key_Kept_Seal_Failed{principal = number})
		change_end(.Seal_Failed)
		return
	}
	principals.principal_tpm_file_encode(&renewed_recovery_file, &renewed_recovery_bytes)
	// The file goes to the disk only when it decodes: the next start reads
	// it with the same checks.
	if _, _, problem := principals.principal_tpm_file_decode(renewed_recovery_bytes[:]); problem != .None {
		system.log_fact(.Info, Renewed_Recovery_File_Not_Decoded{problem = problem_field(principals.principal_tpm_file_problem_sentences[problem])})
		change_end(.Seal_Failed)
		return
	}
	recovery_text = principals.recovery_key_text(&recovery_key)
	system.log_fact(.Info, Recovery_Key_Renewed{principal = number, principal_name = principal_name_field()})
	mode = .Principal_Recovery_Shown
	message, message_failed = "Write it down, then press Enter to write the file.", false
}

// recovery_key_commit writes the file with the copy under the new recovery
// key, after Enter: its principal wrote the key down. If the store does
// not keep the file, the recovery key before it stays the key of the file.
recovery_key_commit :: proc "contextless" () {
	erase(recovery_text[:])
	if principal_form == .Passphrase {
		rec_obj_buf: [32]u8
		rec_obj := principal_recovery_object(&rec_obj_buf, number)
		switch object_write(rec_obj, renewed_non_tpm_recovery_bytes[:]) {
		case .Kept:
			principal_non_tpm_recovery_bytes = renewed_non_tpm_recovery_bytes
			principal_non_tpm_recovery_present = true
			system.log_fact(.Info, Recovery_Key_Renewal_Kept{principal = number, principal_name = principal_name_field()})
			object_versions_erase(rec_obj)
			change_end(.Recovery_Key_Changed)
		case .Not_Kept:
			system.log_fact(.Info, Recovery_Key_Renewal_Not_Kept{principal = number})
			change_end(.Store_Failed)
		case .Unknown:
			system.log_fact(.Info, Recovery_Key_Renewal_Unknown{principal = number})
			change_end(.Store_Unknown)
		}
		return
	}
	switch principal_file_write(renewed_recovery_bytes[:]) {
	case .Kept:
		principal_tpm_file, principal_tpm_file_bytes = renewed_recovery_file, renewed_recovery_bytes
		system.log_fact(.Info, Recovery_Key_Renewal_Kept{principal = number, principal_name = principal_name_field()})
		file_obj_buf: [32]u8
		object_versions_erase(principal_file_object(&file_obj_buf, number))
		change_end(.Recovery_Key_Changed)
	case .Not_Kept:
		system.log_fact(.Info, Recovery_Key_Renewal_Not_Kept{principal = number})
		change_end(.Store_Failed)
	case .Unknown:
		system.log_fact(.Info, Recovery_Key_Renewal_Unknown{principal = number})
		change_end(.Store_Unknown)
	}
}

// passphrase_change_seal seals the keys that the current passphrase opened
// under the new passphrase typed, in the form of the file, and writes the
// file. The session goes on: the keys and the tag of the disk grant table
// do not change. A failure keeps the file as it was. In each case the keys
// are erased, and the window shows the end until Enter.
passphrase_change_seal :: proc "contextless" () {
	defer erase(opened_secrets[:])
	switch principal_form {
	case .Sealed_By_The_Tpm:
		renewed := principal_tpm_file
		renewed.hints = unlock_hints_capture()
		renewed_bytes: [principals.PRINCIPAL_TPM_FILE_SIZE]u8
		if !principal_tpm_seal(&opened_secrets, &renewed, &renewed_bytes) {
			system.log_fact(.Info, Passphrase_Not_Changed_Tpm_Seal_Failed{principal = number})
			change_end(.Seal_Failed)
			return
		}
		outcome := principal_file_write(renewed_bytes[:])
		if outcome == .Kept {
			principal_tpm_file, principal_tpm_file_bytes = renewed, renewed_bytes
		}
		// The new file keeps the copy under the recovery key: a fault of the
		// new seal leaves that way back, so the versions can go.
		passphrase_change_report(outcome, "the TPM seals its keys to PCR 7 and PCR 11 and to the new passphrase", true)
	case .Passphrase:
		renewed := file
		renewed.hints = unlock_hints_capture()
		renewed_bytes: [principals.FILE_SIZE]u8
		if _, sealed := passphrase_file_seal(&opened_secrets, &renewed, &renewed_bytes); !sealed {
			system.log_fact(.Info, Passphrase_Not_Changed_Seal_Failed{principal = number})
			change_end(.Seal_Failed)
			return
		}
		// The file goes to the disk only when it decodes and reopens under
		// the new passphrase to the exact keys being sealed: a fault of the
		// seal then never replaces the old file.
		if _, _, problem := principals.file_decode(renewed_bytes[:]); problem != .None {
			system.log_fact(.Info, Changed_File_Not_Decoded{problem = problem_field(principals.file_problem_sentences[problem])})
			change_end(.Seal_Failed)
			return
		}
		verify_key: [principals.KEY_SIZE]u8
		defer erase(verify_key[:])
		if !derive(typed[:typed_count], renewed.salt[:], &verify_key) || principals.record_open_verify(renewed_bytes[:], &verify_key, &opened_secrets) != .None {
			system.log_fact(.Info, Changed_File_Does_Not_Open{principal = number})
			change_end(.Seal_Failed)
			return
		}
		outcome := principal_file_write(renewed_bytes[:])
		if outcome == .Kept {
			file, file_bytes = renewed, renewed_bytes
		}
		passphrase_change_report(outcome, "its keys are sealed under the new passphrase alone", true)
	case .Unknown:
		change_end(.Seal_Failed)
	}
}

// passphrase_change_report writes the end of a change of the passphrase on
// the log, and shows it in the window. how says how the keys are sealed.
// erases: the new file has a way back to the keys besides its versions, or
// it opened with the new passphrase, so its versions can go.
passphrase_change_report :: proc "contextless" (outcome: Write_Outcome, how: string, erases: bool) {
	switch outcome {
	case .Kept:
		system.log_fact(.Info, Passphrase_Changed{principal = number, principal_name = principal_name_field(), how = how_field(how)})
		if erases {
			file_obj_buf: [32]u8
			object_versions_erase(principal_file_object(&file_obj_buf, number))
		}
		change_end(.Passphrase_Changed)
	case .Not_Kept:
		system.log_fact(.Info, Passphrase_Not_Changed_Not_Kept{principal = number})
		change_end(.Store_Failed)
	case .Unknown:
		system.log_fact(.Info, Passphrase_Change_Unknown{principal = number})
		change_end(.Store_Unknown)
	}
}

// change_end gives the end of a change to the root service, which gives it
// to the console that asked, and shows it in the window until Enter: a
// change never ends with a silent close.
change_end :: proc "contextless" (end: principals.Change_End, problem: principals.Change_Problem = .None) {
	end_values := [7]u64{4 = u64(end), 5 = u64(problem)}
	completion, answered := root_command(.Principal_Change_End, &end_values)
	if !answered || completion.kind != u32(call_outcome.Call_Outcome.Succeeded) {
		system.log_fact(.Info, Change_End_Not_Taken{outcome = outcome_field(completion.kind)})
	}
	mode = .Change_Result
	message = principals.change_end_sentences[end]
	message_failed = end != .Passphrase_Changed && end != .Recovery_Key_Changed && end != .Principal_Removed
}

// What a write of the file of the principal, or of the record of the
// machine key, gave.
Write_Outcome :: enum u8 {
	Kept, // The store holds the new object.
	Not_Kept, // The store holds the object from before, or none.
	Unknown, // The store did not answer, and the object could not be read back.
}

// principal_file_write writes a new file of the principal (object_write),
// with its pin around the write (pin_announce, pin_settle). A pin that
// refuses the file writes nothing: the store keeps the file of before.
principal_file_write :: proc "contextless" (bytes: []u8) -> Write_Outcome {
	if !pin_announce(.Principal_File, bytes) {
		return .Not_Kept
	}
	target := number != principals.MACHINE ? number : creation_slot
	file_obj_buf: [32]u8
	outcome := object_write(principal_file_object(&file_obj_buf, target), bytes)
	if outcome == .Kept {
		pin_settle(.Principal_File, bytes)
	}
	return outcome
}

// object_write writes an object of the store of unlock: the file of the
// principal or the record of the machine key. A write whose answer failed
// can still be on the disk (a storage service that stops after its commit
// and before its answer): the object is read back and compared, so the
// window never says that a secret is not kept when the disk holds it.
object_write :: proc "contextless" (object: string, bytes: []u8) -> Write_Outcome {
	_, status := storage.write(&client, storage.ROOT, object, bytes)
	if status == .Ok {
		return .Kept
	}
	system.log_fact(.Info, Object_Write_Not_Answered{status_word = u64(status), object = object_field(object)})
	buffer: [max(principals.PRINCIPAL_FILE_LIMIT, principals.MACHINE_RECORD_LIMIT) + 1]u8
	read, found, read_status := storage.read(&client, storage.ROOT, object, buffer[:])
	if read_status != .Ok {
		return .Unknown
	}
	if found && string(read) == string(bytes) {
		return .Kept
	}
	return .Not_Kept
}

// principal_recovery_try opens the copy of the keys of the named principal
// with the recovery key typed. With the TPM service and Secure Boot on, the
// window then asks for a passphrase, and the TPM seals the keys again to it
// and to the system that runs; else the session starts at once.
principal_recovery_try :: proc "contextless" () {
	recovery_key, problem := principals.recovery_key_parse(typed[:typed_count])
	defer erase(recovery_key[:])
	if problem != .None {
		message, message_failed = principals.recovery_problem_sentences[problem], true
		return
	}
	secrets: [principals.SECRET_KEYS_SIZE]u8
	defer erase(secrets[:])
	if principal_form == .Passphrase {
		if !principal_non_tpm_recovery_present {
			message, message_failed = "No recovery copy exists for your account.", true
			return
		}
		if _, open_problem := principals.non_tpm_recovery_open(principal_non_tpm_recovery_bytes[:], &recovery_key, number, &secrets); open_problem != .None || !public_keys_match(&secrets) {
			refusals += 1
			system.log_fact(.Info, Principal_Recovery_Key_Wrong{principal = number, refusals = refusals, principal_name = principal_name_field()})
			message, message_failed = "Wrong recovery key: nothing is unlocked.", true
			return
		}
		system.log_fact(.Info, Principal_Recovery_Key_Opened{principal = number, principal_name = principal_name_field()})
		opened_secrets = secrets
		mode = .New_Passphrase_First
		message, message_failed = "Type a new passphrase.", false
		system.log_fact(.Info, Principal_Reseal_Awaited{principal = number, principal_name = principal_name_field()})
		return
	}
	seal_key := principals.principal_recovery_seal_key(&recovery_key)
	defer erase(seal_key[:])
	error: errors.Error_Record
	key_text := string(seal_key[:])
	nonce_text := string(principal_tpm_file.recovery_nonce[:])
	additional := string(principals.principal_tpm_file_recovery_additional_data(&principal_tpm_file_bytes))
	sealed := string(principal_tpm_file.recovery_sealed[:])
	result := secrets[:]
	if crypto_outcome, crypto_count := open_with_chacha20_poly1305(&key_text, &nonce_text, &additional, &sealed, &result, &error); crypto_outcome != .Succeeded || crypto_count != principals.SECRET_KEYS_SIZE || !public_keys_match(&secrets) {
		refusals += 1
		system.log_fact(.Info, Principal_Recovery_Key_Wrong{principal = number, refusals = refusals, principal_name = principal_name_field()})
		message, message_failed = "Wrong recovery key: nothing is unlocked.", true
		return
	}
	system.log_fact(.Info, Principal_Recovery_Key_Opened{principal = number, principal_name = principal_name_field()})
	switch {
	case !has_tpm:
		system.log_fact(.Info, Principal_Not_Resealed_Without_Tpm{principal = number})
	case !seal_allowed:
		system.log_fact(.Info, Principal_Not_Resealed_Without_Secure_Boot{principal = number})
	case:
		opened_secrets = secrets
		mode = .New_Passphrase_First
		message, message_failed = "Type a passphrase: the TPM seals the keys to it again.", false
		system.log_fact(.Info, Principal_Reseal_Awaited{principal = number, principal_name = principal_name_field()})
		return
	}
	session_start(&secrets, root_ring.Principal_Key_Origin.Opened)
}

// principal_reseal seals the keys that the recovery key opened again under
// the new passphrase typed (by the TPM for PRINCIPT, or under the passphrase
// alone after reopen verification for PRINCIPL), writes the file, and starts
// the session. The copy under the recovery key stays. A seal that fails keeps
// the file as it was, and the session starts anyway: the recovery key opens
// the keys at the next start too.
principal_reseal :: proc "contextless" () {
	defer erase(opened_secrets[:])
	if principal_form == .Passphrase {
		renewed := file
		renewed.hints = unlock_hints_capture()
		renewed_bytes: [principals.FILE_SIZE]u8
		defer erase(renewed_bytes[:])
		verify_key: [principals.KEY_SIZE]u8
		defer erase(verify_key[:])
		file_obj_buf: [32]u8
		file_obj := principal_file_object(&file_obj_buf, number)
		if _, sealed := passphrase_file_seal(&opened_secrets, &renewed, &renewed_bytes); !sealed || !derive(typed[:typed_count], renewed.salt[:], &verify_key) || principals.record_open_verify(renewed_bytes[:], &verify_key, &opened_secrets) != .None {
			system.log_fact(.Info, Principal_Not_Resealed{principal = number})
		} else if !pin_announce(.Principal_File, renewed_bytes[:]) {
			system.log_fact(.Info, Principal_Not_Resealed{principal = number})
		} else if _, status := storage.write(&client, storage.ROOT, file_obj, renewed_bytes[:]); status != .Ok {
			system.log_fact(.Info, Principal_Reseal_Not_Kept{principal = number, status_word = u64(status)})
		} else {
			pin_settle(.Principal_File, renewed_bytes[:])
			file, file_bytes = renewed, renewed_bytes
			system.log_fact(.Info, Principal_Resealed{principal = number, principal_name = principal_name_field()})
			object_versions_erase(file_obj)
		}
		session_start(&opened_secrets, root_ring.Principal_Key_Origin.Opened)
		if mode != .Done {
			system.log_fact(.Info, Session_Not_Started_After_Recovery{principal = number})
			mode = .Done
		}
		return
	}
	renewed := principal_tpm_file
	renewed.hints = unlock_hints_capture()
	renewed_bytes: [principals.PRINCIPAL_TPM_FILE_SIZE]u8
	defer erase(renewed_bytes[:])
	switch {
	case !principal_tpm_seal(&opened_secrets, &renewed, &renewed_bytes):
		system.log_fact(.Info, Principal_Not_Resealed{principal = number})
	case !pin_announce(.Principal_File, renewed_bytes[:]):
		system.log_fact(.Info, Principal_Not_Resealed{principal = number})
	case:
		file_obj_buf: [32]u8
		file_obj := principal_file_object(&file_obj_buf, number)
		if _, status := storage.write(&client, storage.ROOT, file_obj, renewed_bytes[:]); status != .Ok {
			system.log_fact(.Info, Principal_Reseal_Not_Kept{principal = number, status_word = u64(status)})
		} else {
			pin_settle(.Principal_File, renewed_bytes[:])
			principal_tpm_file, principal_tpm_file_bytes = renewed, renewed_bytes
			system.log_fact(.Info, Principal_Resealed{principal = number, principal_name = principal_name_field()})
			object_versions_erase(file_obj)
		}
	}
	session_start(&opened_secrets, root_ring.Principal_Key_Origin.Opened)
	// The keys are erased now: the window cannot ask for a passphrase to
	// seal them again, so it ends even when the session did not start.
	if mode != .Done {
		system.log_fact(.Info, Session_Not_Started_After_Recovery{principal = number})
		mode = .Done
	}
}

// What the store holds for the record of the machine key.
Record_State :: enum u8 {
	Absent, // No record: the machine has no passphrase, and one can be set.
	Present, // A record that decodes: its passphrase opens it.
	Unreadable, // The store failed to give it, or it does not decode: it can hold a good key, so no new record is written over it.
}

// machine_record_read reads the record of the machine key from the store,
// in its form: under the machine passphrase alone, sealed by the TPM with
// the machine passphrase, or sealed by the TPM with no passphrase. Only a
// store that answers "no object" gives Absent: a read error or a changed
// byte must never let a new key replace a good key.
machine_record_read :: proc "contextless" () -> Record_State {
	buffer: [principals.MACHINE_RECORD_LIMIT + 1]u8
	bytes, found, read_status := storage.read(&client, storage.ROOT, principals.MACHINE_OBJECT, buffer[:])
	if read_status != .Ok {
		system.log_fact(.Info, Machine_Record_Not_Read{status_word = u64(read_status)})
		return .Unreadable
	}
	if !found {
		// A pin that names a record that the store does not hold: a writer
		// of the disk removed it. No new record is written over it.
		if machine_record_pin_check(nil, false) {
			return .Unreadable
		}
		return .Absent
	}
	machine_form = principals.machine_record_form(bytes)
	problem: principals.File_Problem
	switch machine_form {
	case .Passphrase:
		machine_file, machine_file_bytes, problem = principals.machine_file_decode(bytes)
		if problem != .None {
			system.log_fact(.Info, Machine_Record_Refused{problem = problem_field(principals.machine_file_problem_sentences[problem])})
			return .Unreadable
		}
	case .Sealed_By_The_Tpm:
		machine_tpm_file, machine_tpm_file_bytes, problem = principals.machine_tpm_file_decode(bytes)
		if problem != .None {
			system.log_fact(.Info, Machine_Tpm_Record_Refused{problem = problem_field(principals.machine_tpm_file_problem_sentences[problem])})
			return .Unreadable
		}
	case .Sealed_By_The_Tpm_With_Passphrase:
		machine_tpm_passphrase_file, machine_tpm_passphrase_file_bytes, problem = principals.machine_tpm_passphrase_file_decode(bytes)
		if problem != .None {
			system.log_fact(.Info, Machine_Tpm_Passphrase_Record_Refused{problem = problem_field(principals.machine_tpm_passphrase_file_problem_sentences[problem])})
			return .Unreadable
		}
	case .Unknown:
		system.log_fact(.Info, Machine_Record_Form_Unknown{})
		return .Unreadable
	}
	// The record decodes: it must also be the record that the TPM pins. A
	// record of another form, an older record or a changed one is refused,
	// and the key stays closed: no other record is tried in its place.
	if machine_record_pin_check(bytes, true) {
		return .Unreadable
	}
	return .Present
}

// session_start asks the root service to start the session of the
// principal, and gives it the key of the tag of the disk grant table of the
// principal, which the secret unlock key gives, and nothing else: the root
// service needs no key that opens the file or signs a grant. origin
// .New lets the root service write over a table that does not verify:
// only the key of a new principal does.
session_start :: proc "contextless" (secrets: ^[principals.SECRET_KEYS_SIZE]u8, origin: root_ring.Principal_Key_Origin) {
	// The current file opened the keys: a version of it is no longer the
	// only way back to keys that open, so an erase that a stop missed is
	// done now (src/md/features/version_erase.md). A new principal opened
	// nothing: its write can replace a file that never decoded, whose
	// version is then the one way back to its keys.
	if origin == .Opened {
		file_obj_buf: [32]u8
		object_versions_erase(principal_file_object(&file_obj_buf, number))
		if principal_form == .Passphrase && principal_non_tpm_recovery_present {
			rec_obj_buf: [32]u8
			object_versions_erase(principal_recovery_object(&rec_obj_buf, number))
		}
	}
	unlock_key: [disk_process.KEY_SIZE]u8
	copy(unlock_key[:], secrets^[principals.SECRET_KEYS_SIZE - disk_process.KEY_SIZE:])
	table_key := disk_process.table_key_of_principal_key(&unlock_key)
	values := transmute([4]u64)table_key
	defer erase(unlock_key[:])
	defer erase(table_key[:])
	defer erase(([^]u8)(rawptr(&values))[:size_of(values)])
	// The storage key first: the stores of the session open with it
	// (src/md/features/store_encryption.md, "The keys").
	storage_key := principals.principal_storage_key(&unlock_key)
	storage_words := transmute([4]u64)storage_key
	defer erase(storage_key[:])
	defer erase(([^]u8)(rawptr(&storage_words))[:size_of(storage_words)])
	storage_cmd := [7]u64{storage_words[0], storage_words[1], storage_words[2], storage_words[3], number, 0, 0}
	defer erase(([^]u8)(&storage_cmd)[:size_of(storage_cmd)])
	stored, stored_answered := root_command(.Principal_Storage_Key, &storage_cmd)
	erase(([^]u8)(&storage_cmd)[:size_of(storage_cmd)])
	if !stored_answered || stored.kind != u32(call_outcome.Call_Outcome.Succeeded) {
		system.log_fact(.Info, Session_Not_Started{principal = number, outcome = outcome_field(stored.kind)})
		message, message_failed = "The root service did not start the session.", true
		return
	}
	unlock_cmd := [7]u64{values[0], values[1], values[2], values[3], number, u64(origin), 0}
	defer erase(([^]u8)(&unlock_cmd)[:size_of(unlock_cmd)])
	completion, answered := root_command(.Principal_Unlock, &unlock_cmd)
	erase(([^]u8)(&unlock_cmd)[:size_of(unlock_cmd)])
	if !answered || completion.kind != u32(call_outcome.Call_Outcome.Succeeded) {
		system.log_fact(.Info, Session_Not_Started{principal = number, outcome = outcome_field(completion.kind)})
		message, message_failed = "The root service did not start the session.", true
		return
	}
	mode = .Done
}

// machine_seal_sentence says how the machine key is sealed, for the line of
// the window under a mode of the machine: in the form of its record, or in
// the form that a new machine passphrase will give it. The longest one has
// 63 cells of 8 pixels after a margin of 12: 516 pixels, in a window of 520.
machine_seal_sentence :: proc "contextless" () -> string {
	form := machine_form
	if mode == .Machine_Create_First || mode == .Machine_Create_Again {
		form = .Passphrase
		if has_tpm && seal_allowed {
			form = .Sealed_By_The_Tpm_With_Passphrase
		}
	}
	// A new record waits for Enter: the store holds no record yet, and the
	// window says the form of the one that it shows the recovery key of.
	switch pending_write {
	case .None, .Principal_Created:
		// No record of the machine waits: the form is the one of the store.
	case .Machine_Passphrase_Set:
		form = .Sealed_By_The_Tpm_With_Passphrase
	case .Machine_Key_Sealed:
		form = .Sealed_By_The_Tpm
	}
	switch form {
	case .Sealed_By_The_Tpm:
		return "Sealed by the TPM to PCR 7 and 11, with a copy for recovery."
	case .Sealed_By_The_Tpm_With_Passphrase:
		return "Sealed by the TPM with the passphrase and a recovery copy."
	case .Passphrase, .Unknown:
	}
	return "No TPM seal: the passphrase alone protects the key."
}

// machine_recovery_offered says if the window offers the recovery key of
// the machine key with Ctrl+R: the machine passphrase is asked, and the TPM
// seals the key with it.
machine_recovery_offered :: proc "contextless" () -> bool {
	return mode == .Machine_Unlock && machine_form == .Sealed_By_The_Tpm_With_Passphrase && has_tpm
}

// principal_recovery_offered says if the window offers the recovery key of
// the named principal with Ctrl+R: its passphrase is asked for an unlock,
// and the TPM seals the keys with it. A change does not offer it: the
// recovery key is no proof of a change.
principal_recovery_offered :: proc "contextless" () -> bool {
	return mode == .Unlock && (principals.recovery_key_offered_at_unlock(principal_form, has_tpm) || (principal_form == .Passphrase && principal_non_tpm_recovery_present))
}

// machine_passphrase_back says if Enter with nothing at the recovery key of
// the machine key goes back to the machine passphrase, as for a named
// principal: the TPM seals the key with the passphrase and runs, so after a
// lockout the owner can wait for the TPM.
machine_passphrase_back :: proc "contextless" () -> bool {
	return machine_form == .Sealed_By_The_Tpm_With_Passphrase && has_tpm
}

draw :: proc "contextless" (window: ^display.Window) -> interface.Action_Bar_Result {
	if drawing.now.records == nil {
		text_now := ([^]u8)(&text_words_now[0])[:len(text_words_now) * 4]
		text_before := ([^]u8)(&text_words_before[0])[:len(text_words_before) * 4]
		drawing = interface.window_drawing_of(records_now[:], records_before[:], text_now, text_before)
	}
	frame := interface.window_frame_begin(&drawing, window)
	interface.action_bar_input_take(&frame, &bar)
	table := frame.table
	interface.draw_rectangle(table, 0, 0, WIDTH, HEIGHT, graphics.colors.background)
	// What the window asks for: the passphrase of a named principal, the
	// machine passphrase or the recovery key of principal 0, or what it
	// shows: a new recovery key. The widest line, the message after a new
	// seal, has 60 cells of 8 pixels after a margin of 12 pixels: it fits in
	// the window of 520 pixels.
	label := "Unlock  "
	subject := the_name()
	prompt := "Passphrase  "
	// The keys of the mode, in the action bar (docs/INTERFACE.md, "4.4 The
	// action bar"): Enter, and Escape that clears what is typed. A mode
	// whose Enter does another thing with nothing typed says it in the
	// name of the item.
	enter_name := "Unlock"
	clears := true
	note := "" // A fact at the left of the bar.
	switch mode {
	case .Unlock, .Done:
		if mode == .Unlock && discovered_count > 1 {
			note = "Tab: switch account"
		}
	case .Create_First:
		label = "New account  "
		enter_name = "Create"
	case .Create_Again:
		label = "New account  "
		prompt = "Again  "
		enter_name = "Create"
	case .Machine_Unlock:
		label, subject = "Machine passphrase", ""
		enter_name = "Unlock; empty: skip"
	case .Machine_Create_First:
		label, subject = "New machine passphrase", ""
		enter_name = "Set"
	case .Machine_Create_Again:
		label, subject = "New machine passphrase", ""
		prompt = "Again  "
		enter_name = "Set"
	case .Machine_Recovery:
		label, subject = "Machine key", ""
		prompt = "Recovery key  "
		enter_name = "Open; empty: skip"
		if machine_passphrase_back() {
			enter_name, clears = "Open; empty: passphrase", false
		}
	case .Machine_Reseal_Result:
		label, subject = "Machine key", ""
		prompt = "New seal  "
		enter_name, clears = "Done", false
	case .Machine_Reseal_First:
		label, subject = "New machine passphrase", ""
		enter_name = "Seal; empty: skip"
	case .Machine_Reseal_Again:
		label, subject = "New machine passphrase", ""
		prompt = "Again  "
		enter_name = "Seal"
	case .Recovery_Shown:
		label, subject = "Machine key sealed by the TPM", ""
		prompt = "Recovery key  "
		enter_name, clears, note = "Done", false, "Shown one time"
	case .Principal_Recovery:
		label = "Recover  "
		prompt = "Recovery key  "
		enter_name = "Open"
		if has_tpm || principal_form == .Passphrase {
			enter_name, clears = "Open; empty: passphrase", false
		}
	case .Principal_Recovery_Shown:
		label = principal_form == .Passphrase ? "Recovery copy  " : "Keys sealed by the TPM  "
		prompt = "Recovery key  "
		enter_name, clears, note = "Done", false, "Shown one time"
	case .New_Passphrase_First:
		label = "Passphrase  "
		prompt = "New passphrase  "
		enter_name = change_mode == .Change_Passphrase ? "Seal; empty: cancel" : "Seal"
	case .New_Passphrase_Again:
		label = "Passphrase  "
		prompt = "Again  "
		enter_name = "Seal"
	case .Change_Current:
		// 54 cells of 8 pixels after a margin of 12: it fits in 520 pixels.
		label = "Passphrase  "
		prompt = "Current passphrase  "
		enter_name = "Check; empty: cancel"
		if change_mode == .Prove_Wide_Grant {
			prompt = proof_by_machine_passphrase ? "Machine passphrase  " : "Passphrase  "
			enter_name = "Give; empty: cancel"
		} else if change_mode == .Remove_Principal || change_mode == .Remove_Principal_By_Grant {
			label = "Remove account  "
			if change_mode == .Remove_Principal_By_Grant && removal_target_name_length > 0 {
				subject = string(removal_target_name[:removal_target_name_length])
			}
			enter_name = "Remove; empty: cancel"
		}
	case .Change_Result:
		label = "Passphrase  "
		prompt = "Change  "
		enter_name, clears = "Done", false
	case .Write_Result:
		if pending_write != .Principal_Created {
			label, subject = "Machine key", ""
		} else {
			label = "Account  "
		}
		prompt = "Write  "
		enter_name, clears = "Done", false
	case .Write_Unknown:
		label = "Keys sealed by the TPM  "
		if pending_write != .Principal_Created {
			label, subject = "Machine key", ""
		}
		prompt = "Recovery key  "
		enter_name, clears = "Done", false
	}
	x := interface.draw_text(table, 12, 12, label, graphics.colors.dim)
	interface.draw_text(table, x, 12, subject, graphics.colors.text)
	x = interface.draw_text(table, 12, 48, prompt, graphics.colors.dim)
	of_the_machine: bool
	switch mode {
	case .Machine_Unlock, .Machine_Create_First, .Machine_Create_Again, .Machine_Recovery, .Recovery_Shown, .Machine_Reseal_First, .Machine_Reseal_Again, .Machine_Reseal_Result:
		of_the_machine = true
	case .Unlock, .Create_First, .Create_Again, .Principal_Recovery, .Principal_Recovery_Shown, .New_Passphrase_First, .New_Passphrase_Again, .Change_Current, .Change_Result, .Write_Result, .Write_Unknown, .Done:
		// A mode of a named principal.
	}
	// The keys of the named principal are sealed by the TPM when its file
	// has that form, or when a creation will give it that form.
	creating := mode == .Create_First || mode == .Create_Again
	of_the_principal_tpm := principal_form == .Sealed_By_The_Tpm
	if creating {
		of_the_principal_tpm = has_tpm && seal_allowed
	}
	switch mode {
	case .Recovery_Shown, .Principal_Recovery_Shown, .Write_Unknown:
		// The recovery key, in the font of the cells: 39 cells of 8 pixels
		// after a prompt of 14 cells fit in the window. Its element name
		// gives a machine test its place.
		shown := string(recovery_text[:])
		interface.draw_text(table, x, 48, shown, graphics.colors.text)
		interface.element_name(&frame, {x, 48, len(shown) * graphics.CELL_WIDTH, graphics.CELL_HEIGHT}, "recovery_key")
	case .Change_Result, .Machine_Reseal_Result, .Write_Result:
		// Nothing is typed: the sentence of the end is the message below.
	case .Machine_Recovery, .Principal_Recovery:
		// The recovery key typed is drawn: it is copied from paper, and its
		// user checks it. At most RECOVERY_TYPED_LIMIT cells: it fits.
		end := interface.draw_text(table, x, 48, string(typed[:typed_count]), graphics.colors.text)
		interface.draw_rectangle(table, end + 2, 48, 2, 16, graphics.colors.text)
	case .Unlock, .Create_First, .Create_Again, .Machine_Unlock, .Machine_Create_First, .Machine_Create_Again, .Machine_Reseal_First, .Machine_Reseal_Again, .New_Passphrase_First, .New_Passphrase_Again, .Change_Current, .Done:
		// One dot for each character typed: the passphrase itself is never
		// drawn.
		dots := text_encoding.character_count(typed[:typed_count])
		for index in 0 ..< dots {
			interface.draw_rectangle(table, x + 2 + index * 10, 54, 6, 6, graphics.colors.text)
		}
		interface.draw_rectangle(table, x + 2 + dots * 10, 48, 2, 16, graphics.colors.text)
	}
	if message != "" {
		interface.draw_text(table, 12, 84, message, message_failed ? graphics.colors.failed : graphics.colors.process)
	}
	switch {
	case mode == .Write_Result || mode == .Write_Unknown:
		// The store holds no seal, or one that is not known: a sentence on
		// a seal would say what the disk may not hold.
	case of_the_machine:
		interface.draw_text(table, 12, 116, machine_seal_sentence(), graphics.colors.dim)
	case of_the_principal_tpm:
		// 58 cells of 8 pixels after a margin of 12: it fits in 520 pixels.
		interface.draw_text(table, 12, 116, "Sealed by the TPM with the passphrase and a recovery copy.", graphics.colors.dim)
	case:
		interface.draw_text(table, 12, 116, "No TPM seal: the passphrase alone protects the keys.", graphics.colors.dim)
	}
	bar_y := HEIGHT - interface.ACTION_BAR_ROW_HEIGHT
	interface.draw_rectangle(table, 0, bar_y, WIDTH, interface.ACTION_BAR_ROW_HEIGHT, graphics.colors.card_bottom)
	interface.draw_rectangle(table, 0, bar_y, WIDTH, 1, graphics.colors.track)
	bar_left := 0
	if note != "" {
		bar_left = interface.draw_text(table, 12, bar_y + (interface.ACTION_BAR_ROW_HEIGHT - graphics.CELL_HEIGHT) / 2, note, graphics.colors.dim) + 16
	}
	items: [3]interface.Action_Bar_Item
	item_count := 0
	items[item_count] = interface.action_bar_item(enter_name, 2, "Enter")
	item_count += 1
	// A lost passphrase reaches its recovery key with no wrong try: each
	// wrong try counts in the TPM, against the machine passphrase and each
	// named principal together.
	if machine_recovery_offered() || principal_recovery_offered() {
		items[item_count] = interface.action_bar_item("Recovery key", 1, "Ctrl", "r")
		item_count += 1
	}
	if clears {
		items[item_count] = interface.action_bar_item("Clear", 1, "Esc")
		item_count += 1
	}
	// The items stand from the right edge: the fact at the left changes
	// with the mode, and the items keep their places.
	bar_result := interface.action_bar(&frame, {bar_left, bar_y, WIDTH - bar_left, interface.ACTION_BAR_ROW_HEIGHT}, items[:item_count], &bar, {alignment = .Right})
	interface.window_frame_end(&drawing, &frame, window)
	return bar_result
}

// enter acts on the passphrase typed.
enter :: proc "contextless" (window: ^display.Window) {
	switch mode {
	case .Unlock:
		message, message_failed = "Deriving the key.", false
		draw(window)
		passphrase_try()
	case .Machine_Unlock:
		// Enter with nothing skips the machine passphrase: the machine runs,
		// and the disk grants of principal 0 stay absent.
		if typed_count == 0 {
			system.log_fact(.Info, Machine_Passphrase_Not_Typed{})
			after_machine()
			return
		}
		message, message_failed = "Deriving the key.", false
		draw(window)
		machine_try()
	case .Machine_Recovery:
		// Enter with nothing skips the recovery key, as the machine
		// passphrase: the machine runs, and the disk grants of principal 0
		// stay absent.
		if typed_count == 0 {
			if machine_passphrase_back() {
				system.log_fact(.Info, Machine_Recovery_Key_Not_Typed_Passphrase_Asked{})
				mode = .Machine_Unlock
				message, message_failed = "The disk grants of the machine wait for it.", false
				return
			}
			system.log_fact(.Info, Machine_Recovery_Key_Not_Typed{})
			after_machine()
			return
		}
		message, message_failed = "Opening the copy of the machine key.", false
		draw(window)
		recovery_try()
	case .Principal_Recovery:
		// Enter with nothing goes back to the passphrase while the TPM
		// service runs, or for a non-TPM principal using its recovery copy.
		if typed_count == 0 {
			if has_tpm || principal_form == .Passphrase {
				system.log_fact(.Info, Principal_Recovery_Key_Not_Typed{principal = number})
				mode = .Unlock
				message, message_failed = "", false
			}
			return
		}
		message, message_failed = "Opening the copy of the keys.", false
		draw(window)
		principal_recovery_try()
	case .Recovery_Shown, .Principal_Recovery_Shown:
		// Its user wrote the recovery key down. The file or the record that
		// holds the copy under it is written only now. The key is erased
		// unless the write is not known: then it stays on the screen.
		message, message_failed = "Writing.", false
		draw(window)
		if mode == .Principal_Recovery_Shown && change_mode == .New_Recovery_Key {
			erase(recovery_text[:])
			recovery_key_commit()
		} else {
			// The line that a machine test waits for in order: nothing is
			// written, and nothing reaches the root service, before it.
			if pending_write != .None {
				system.log_fact(.Info, Recovery_Key_Written_Down{})
			}
			// pending_write stays: the screen of a failed write names what
			// was not written.
			switch pending_write {
			case .Principal_Created:
				principal_created_commit()
			case .Machine_Passphrase_Set:
				machine_passphrase_commit()
			case .Machine_Key_Sealed:
				machine_key_sealed_commit()
			case .None:
				erase(recovery_text[:])
				mode = .Done
			}
		}
	case .Change_Result, .Write_Result:
		mode = .Done
	case .Write_Unknown:
		// The owner read that the record may be on the disk, and kept the
		// recovery key: it is erased now, and the next start of unlock
		// reads what the disk holds.
		erase(recovery_text[:])
		mode = .Done
	case .Machine_Reseal_Result:
		// The owner read why the key is not sealed again: the window goes
		// on to the named principal, or ends.
		after_machine()
	case .Change_Current:
		// Enter with nothing ends the change: nothing changes, and the
		// session goes on.
		if typed_count == 0 {
			system.log_fact(.Info, Current_Passphrase_Not_Typed{principal = number})
			if change_mode == .Prove_Wide_Grant {
				proof_end(.Cancelled)
			} else {
				change_end(.Cancelled)
			}
			mode = .Done
			return
		}
		message, message_failed = "Deriving the key.", false
		draw(window)
		if change_mode == .Prove_Wide_Grant {
			proof_try()
		} else {
			change_proof_try()
		}
	case .Create_First, .Machine_Create_First, .New_Passphrase_First, .Machine_Reseal_First:
		// In a change, Enter with nothing ends it: the keys that the proof
		// opened must not wait for anyone at the keyboard.
		if mode == .New_Passphrase_First && typed_count == 0 && change_mode == .Change_Passphrase {
			erase(opened_secrets[:])
			system.log_fact(.Info, New_Passphrase_Not_Typed{principal = number})
			change_end(.Cancelled)
			mode = .Done
			return
		}
		// After a recovery of the machine key, Enter with nothing skips the
		// new seal: the root service has the key of the table already.
		if mode == .Machine_Reseal_First && typed_count == 0 {
			erase(opened_machine_key[:])
			system.log_fact(.Info, Machine_Reseal_Passphrase_Not_Typed{})
			after_machine()
			return
		}
		if problem := principals.passphrase_problem(typed[:typed_count]); problem != .None {
			message, message_failed = principals.passphrase_problem_sentences[problem], true
		} else {
			first_count = copy(first[:], typed[:typed_count])
			switch mode {
			case .Create_First:
				mode = .Create_Again
			case .Machine_Create_First:
				mode = .Machine_Create_Again
			case .Machine_Reseal_First:
				mode = .Machine_Reseal_Again
			case .Unlock, .Create_Again, .Machine_Unlock, .Machine_Create_Again, .Machine_Recovery, .Machine_Reseal_Again, .Machine_Reseal_Result, .Recovery_Shown, .Principal_Recovery, .Principal_Recovery_Shown, .New_Passphrase_First, .New_Passphrase_Again, .Change_Current, .Change_Result, .Write_Result, .Write_Unknown, .Done:
				// A new passphrase after a recovery or in a change: the
				// other first modes are above.
				mode = .New_Passphrase_Again
			}
			message, message_failed = "Type it again.", false
		}
	case .Create_Again, .Machine_Create_Again, .New_Passphrase_Again, .Machine_Reseal_Again:
		// The mode of the first passphrase, for a second one that differs
		// and for a creation that failed before it wrote a file.
		first_mode := Mode.Create_First
		switch mode {
		case .Machine_Create_Again:
			first_mode = .Machine_Create_First
		case .New_Passphrase_Again:
			first_mode = .New_Passphrase_First
		case .Machine_Reseal_Again:
			first_mode = .Machine_Reseal_First
		case .Unlock, .Create_First, .Create_Again, .Machine_Unlock, .Machine_Create_First, .Machine_Recovery, .Machine_Reseal_First, .Machine_Reseal_Result, .Recovery_Shown, .Principal_Recovery, .Principal_Recovery_Shown, .New_Passphrase_First, .Change_Current, .Change_Result, .Write_Result, .Write_Unknown, .Done:
			// The creation of a named principal starts again at its first mode.
		}
		if string(first[:first_count]) != string(typed[:typed_count]) {
			message, message_failed = "The two passphrases differ: type a new one.", true
			mode = first_mode
		} else {
			again_mode := mode
			message, message_failed = "Deriving the key.", false
			draw(window)
			switch again_mode {
			case .Machine_Create_Again:
				machine_create()
			case .Machine_Reseal_Again:
				// The key is erased at the end of the seal, whatever its
				// result: the window goes on to the named principal.
				machine_passphrase_reseal()
			case .New_Passphrase_Again:
				// The same two modes after a recovery and in a change: a
				// recovery starts the session, a change keeps it.
				if change_mode == .Change_Passphrase {
					passphrase_change_seal()
				} else {
					principal_reseal()
				}
			case .Unlock, .Create_First, .Create_Again, .Machine_Unlock, .Machine_Create_First, .Machine_Recovery, .Machine_Reseal_First, .Machine_Reseal_Result, .Recovery_Shown, .Principal_Recovery, .Principal_Recovery_Shown, .New_Passphrase_First, .Change_Current, .Change_Result, .Write_Result, .Write_Unknown, .Done:
				// The second passphrase of the creation of a named principal.
				create()
			}
			// A procedure that wrote a record or started a session changed
			// the mode; one that failed before left it.
			if mode == again_mode {
				mode = first_mode
			}
		}
		erase(first[:])
		first_count = 0
	case .Done:
	}
	erase(typed[:])
	typed_count = 0
}

// principal_header_read_slot reads only the public header (identifier, name,
// form) of `slot`'s file without decrypting any secret key or touching the
// active actor state. Used by Remove_Principal_By_Grant so removing a
// principal never reads or opens any secret of that principal.
principal_header_read_slot :: proc "contextless" (slot: u64) -> (target_id: principals.Principal_Identifier, target_name: [principals.NAME_LIMIT]u8, target_name_len: int, form: principals.Principal_Record_Form, found: bool) {
	file_obj_buf: [32]u8
	file_obj, obj_ok := principals.principal_file_object_name(&file_obj_buf, slot)
	if !obj_ok {
		return {}, {}, 0, .Unknown, false
	}
	buffer: [principals.PRINCIPAL_FILE_LIMIT + 1]u8
	bytes, present, read_status := storage.read(&client, storage.ROOT, file_obj, buffer[:])
	if read_status != .Ok || !present {
		return {}, {}, 0, .Unknown, false
	}
	form = principals.principal_record_form(bytes)
	switch form {
	case .Passphrase:
		decoded, _, problem := principals.file_decode(bytes)
		if problem != .None {
			return {}, {}, 0, .Unknown, false
		}
		return decoded.identifier, decoded.name, decoded.name_length, .Passphrase, true
	case .Sealed_By_The_Tpm:
		decoded, _, problem := principals.principal_tpm_file_decode(bytes)
		if problem != .None {
			return {}, {}, 0, .Unknown, false
		}
		return decoded.identifier, decoded.name, decoded.name_length, .Sealed_By_The_Tpm, true
	case .Unknown:
		return {}, {}, 0, .Unknown, false
	}
	return {}, {}, 0, .Unknown, false
}

// principal_file_read_slot reads the file of the named principal in `slot`
// from the store, in its form, and gives its public part to the root service.
// It gives false when the store holds no file for `slot` or its pin refuses.
principal_file_read_slot :: proc "contextless" (slot: u64) -> (found: bool) {
	file_obj_buf: [32]u8
	file_obj, obj_ok := principals.principal_file_object_name(&file_obj_buf, slot)
	if !obj_ok {
		return false
	}
	buffer: [principals.PRINCIPAL_FILE_LIMIT + 1]u8
	bytes, present, read_status := storage.read(&client, storage.ROOT, file_obj, buffer[:])
	if read_status != .Ok {
		system.log_fact(.Info, Principal_File_Not_Read{status_word = u64(read_status)})
		system.stop(.Failed)
	}
	if !present {
		return false
	}
	problem: principals.File_Problem
	principal_form = principals.principal_record_form(bytes)
	switch principal_form {
	case .Passphrase:
		file, file_bytes, problem = principals.file_decode(bytes)
		if problem != .None {
			system.log_fact(.Info, Principal_File_Refused{problem = problem_field(principals.file_problem_sentences[problem])})
			system.stop(.Refused)
		}
		name, name_length = file.name, file.name_length
		identifier = file.identifier
		unlock_hints = file.hints
		unlock_hints_loaded = true
		unlock_dead_key = {}
		signing_public_key, unlock_public_key = file.signing_public_key, file.unlock_public_key
	case .Sealed_By_The_Tpm:
		principal_tpm_file, principal_tpm_file_bytes, problem = principals.principal_tpm_file_decode(bytes)
		if problem != .None {
			system.log_fact(.Info, Principal_Tpm_File_Refused{problem = problem_field(principals.principal_tpm_file_problem_sentences[problem])})
			system.stop(.Refused)
		}
		name, name_length = principal_tpm_file.name, principal_tpm_file.name_length
		identifier = principal_tpm_file.identifier
		unlock_hints = principal_tpm_file.hints
		unlock_hints_loaded = true
		unlock_dead_key = {}
		signing_public_key, unlock_public_key = principal_tpm_file.signing_public_key, principal_tpm_file.unlock_public_key
	case .Unknown:
		system.log_fact(.Info, Principal_File_Form_Unknown{})
		system.stop(.Refused)
	}
	if !record_give(slot) {
		system.stop(.Failed)
	}
	// The file decodes: it must also be the file that the TPM pins. An
	// older file, whose older passphrase a writer of the disk kept, is
	// refused: no session of the principal starts from it.
	if principal_file_pin_check(number, bytes) {
		return false
	}
	principal_non_tpm_recovery_present = false
	if principal_form == .Passphrase {
		rec_obj_buf: [32]u8
		rec_obj := principal_recovery_object(&rec_obj_buf, slot)
		recovery_buffer: [principals.NON_TPM_RECOVERY_SIZE + 1]u8
		recovery_bytes, recovery_present, recovery_status := storage.read(&client, storage.ROOT, rec_obj, recovery_buffer[:])
		if recovery_status == .Ok && recovery_present {
			if decoded, kept, decode_problem := principals.non_tpm_recovery_decode(recovery_bytes); decode_problem == .None && decoded.principal_number == number && decoded.signing_public_key == signing_public_key && decoded.unlock_public_key == unlock_public_key {
				principal_non_tpm_recovery_bytes = kept
				principal_non_tpm_recovery_present = true
			}
		}
	}
	return true
}

// principals_scan_all scans all named principal slots (1 ..< PRINCIPAL_CAPACITY)
// on unlock start, records every valid principal with root, and selects the
// first valid principal for unlock.
principals_scan_all :: proc "contextless" () -> (found: bool) {
	discovered_count = 0
	discovered_selected = 0
	for slot in u64(1) ..< principals.PRINCIPAL_CAPACITY {
		if principal_file_read_slot(slot) {
			discovered_principals[discovered_count] = {
				slot        = slot,
				name        = name,
				name_length = name_length,
			}
			discovered_count += 1
		}
	}
	if discovered_count == 0 {
		_ = principal_file_removed_check()
		return false
	}
	if discovered_count > 1 {
		// Reload slot 0 of the chooser so active file, pin, and hints match it.
		_ = principal_file_read_slot(discovered_principals[0].slot)
	}
	return true
}

// machine_key_without_window runs the mode Machine_Key_Without_Window: the
// root service reads the choice of a start policy of principal 0 before
// any window can open (src/md/features/start_policy.md, "What the root
// service keeps in code"). It reports the record of the machine key as an
// unlock does, has the TPM release a key sealed with no passphrase, and
// stops. It asks for no passphrase and no recovery key: the run of unlock
// of the start list does, in its window.
machine_key_without_window :: proc "contextless" () -> ! {
	switch machine_record_read() {
	case .Absent:
		system.log_fact(.Info, No_Machine_Record{})
		system.stop(.Done)
	case .Unreadable:
		unreadable_cmd := [7]u64{4 = u64(root_ring.Machine_Key_State.Unreadable)}
		completion, answered := root_command(.Machine_Key, &unreadable_cmd)
		taken := answered && completion.kind == u32(call_outcome.Call_Outcome.Succeeded)
		if !taken {
			system.log_fact(.Info, Machine_State_Not_Taken{outcome = outcome_field(completion.kind)})
		}
		system.log_fact(.Info, Machine_Record_Unreadable_Before_Start_Policy{})
		// The work of this mode is the report to the root service: a report
		// that it did not take is a failure.
		if !taken {
			system.stop(.Failed)
		}
		system.stop(.Done)
	case .Present:
	}
	sealed_by_the_tpm := machine_form == .Sealed_By_The_Tpm
	key_form := sealed_by_the_tpm ? root_ring.Machine_Key_Form.Sealed_By_The_Tpm : root_ring.Machine_Key_Form.Passphrase
	awaited_cmd := [7]u64{4 = u64(root_ring.Machine_Key_State.Awaited), 5 = u64(key_form)}
	completion, answered := root_command(.Machine_Key, &awaited_cmd)
	if !answered || completion.kind != u32(call_outcome.Call_Outcome.Succeeded) {
		system.log_fact(.Info, Machine_State_Not_Taken{outcome = outcome_field(completion.kind)})
		system.stop(.Failed)
	}
	if !sealed_by_the_tpm {
		system.log_fact(.Info, Machine_Key_Opens_With_Passphrase{})
		system.stop(.Done)
	}
	if machine_tpm_unseal() != .Opened {
		system.log_fact(.Info, Machine_Key_Not_Released_Before_Start_Policy{})
	}
	system.stop(.Done)
}

// The entry of unlock: it reads or creates the record of a named principal,
// asks for the passphrase, and stops when the session starts.
//
// The entry takes its random generator, opens the ring to the root service
// and its private store; with no ring it stops with `Refused`, with no
// store with `Failed`. A mode word that names no mode, and a request that
// the machine cannot take (a record that exists already or cannot be read,
// no TPM service, Secure Boot off, a refused name), stop it with `Refused`.
// Then:
//
// - **Create** (the context value `VALUE_MODE` is `Unlock_Mode.Create_Principal`):
//   it checks the name of the new principal and asks for a passphrase of 8
//   bytes at least.
// - **Set the machine passphrase** (`Unlock_Mode.Set_Machine_Passphrase`): with
//   no record "machine", it asks for a passphrase two times, makes the
//   machine key, seals it, and gives the root service the key of the tag.
//   With the TPM service and Secure Boot on, the TPM seals the key with the
//   passphrase, and the window shows a recovery key until Enter, before the
//   record is written.
// - **Seal the machine key** (`Unlock_Mode.Seal_Machine_Key`): with the TPM
//   service and no record "machine", it makes the machine key and a
//   recovery key, has the TPM service seal the key, and shows the recovery
//   key until Enter; then it writes the record and gives the root service
//   the key of the tag. Each window that shows a new recovery key writes
//   its record or its file only after Enter: a stop before it (a lock, a
//   close) leaves the disk as it was.
// - **Change the passphrase** (`Unlock_Mode.Change_Passphrase`) or **make a new
//   recovery key** (`Unlock_Mode.New_Recovery_Key`) of the principal whose
//   session runs: it reads the file, asks for the current passphrase,
//   which opens the keys as an unlock does, then for the new passphrase two
//   times, or shows the new recovery key until Enter. Enter with nothing
//   ends the change. A file that cannot take the change (a new recovery key
//   for the form under the passphrase alone, no TPM service for the form
//   sealed by the TPM, a new seal with Secure Boot off) stops it with
//   `Refused` before its window opens.
// - **Unlock**: it reads the file "principal", and the record "machine"
//   unless the mode is `Unlock_Mode.Unlock_Machine_Key_Held`. With a record under
//   a machine passphrase it asks for the machine passphrase first; when
//   the TPM seals the key with it and refuses for another cause than a
//   wrong passphrase, it asks for the recovery key, then for a new machine
//   passphrase that the TPM seals the key again with. With a
//   record sealed by the TPM it asks the TPM service for the key, and asks
//   for the recovery key only when the TPM refuses; after a recovery it
//   seals the key again to the system that runs. When the file or the
//   record opened, and after each write of a new secret, it asks the
//   store to erase their versions, so an old secret opens no version of
//   them (src/md/features/version_erase.md). Enter with nothing skips
//   either. With no record to ask for and no file it writes "unlock: no
//   named principal: the machine runs as principal 0, with no unlock" and
//   stops with `Done`.
//   A file that does not decode stops it with `Refused`; a record that
//   the root service refuses, with `Failed`.
//
// It reserves the memory of Argon2id (about 19 MiB), opens its window, and
// reads keys until the passphrase opens the seal and the root service
// starts the session. It then stops with `Done`. A wrong passphrase
// keeps the window open.
@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	// With no seed, each key is refused (create).
	if !random.generator_from_context(&generator, ctx) {
		system.log_fact(.Info, No_Random_Seed{})
	}
	status: call_outcome.Call_Outcome
	if requests, status = system.ring_open(ctx.handles[system.GRANT_ROOT], receive_handles = true); status != .Succeeded {
		system.log_fact(.Info, No_Root_Ring{})
		system.stop(.Refused)
	}
	ok: bool
	if client, ok = storage.open(ctx); !ok {
		system.log_fact(.Info, No_Store{})
		system.stop(.Failed)
	}
	// The TPM service, when the system is measured into a TPM.
	tpm_open(ctx)
	// A word that names no mode is refused: an unlock in its place would do
	// what the starter did not ask for.
	start_mode, start_mode_ok := principals.unlock_mode_of_word(ctx.values[principals.VALUE_MODE])
	if !start_mode_ok {
		system.log_fact(.Info, Mode_Unknown{mode_word = ctx.values[principals.VALUE_MODE]})
		system.stop(.Refused)
	}
	switch start_mode {
	case .Machine_Key_Without_Window:
		machine_key_without_window()
	case .Seal_Machine_Key:
		principal_removal_resume()
		// The root service refuses this mode with no TPM service, or with a
		// record of the machine key; the store is read again here, as the
		// store is the truth.
		if !has_tpm {
			system.log_fact(.Info, Machine_Key_Seal_Without_Tpm{})
			system.stop(.Refused)
		}
		if !seal_allowed {
			system.log_fact(.Info, Machine_Key_Seal_Without_Secure_Boot{})
			system.stop(.Refused)
		}
		switch machine_record_read() {
		case .Absent:
		case .Present:
			system.log_fact(.Info, Machine_Key_Record_Exists{})
			system.stop(.Refused)
		case .Unreadable:
			system.log_fact(.Info, Machine_Key_Record_Unreadable{})
			system.stop(.Refused)
		}
		if !machine_seal_create() {
			system.stop(.Failed)
		}
		mode = .Recovery_Shown
		message = "Write it down, then press Enter to write the record."
	case .Create_Principal:
		principal_removal_resume()
		name, name_length = principals.name_unpack({ctx.values[principals.VALUE_NAME], ctx.values[principals.VALUE_NAME + 1], ctx.values[principals.VALUE_NAME + 2]})
		if principals.name_problem(the_name()) != .None {
			system.log_fact(.Info, New_Principal_Name_Refused{})
			system.stop(.Refused)
		}
		target_slot := ctx.values[principals.VALUE_TARGET_PRINCIPAL]
		creation_slot = target_slot != principals.MACHINE && target_slot < principals.PRINCIPAL_CAPACITY ? target_slot : 1
		if !principal_creation_allowed_for(creation_slot) {
			system.stop(.Refused)
		}
		mode = .Create_First
		message = "Type a passphrase of 8 bytes at least."
	case .Set_Machine_Passphrase:
		// The root service refuses a second machine passphrase; the record
		// is read again here, as the store is the truth. Only a store that
		// holds no record lets a new one be written.
		switch machine_record_read() {
		case .Absent:
		case .Present:
			system.log_fact(.Info, Machine_Passphrase_Exists{})
			system.stop(.Refused)
		case .Unreadable:
			system.log_fact(.Info, Machine_Passphrase_Record_Unreadable{})
			system.stop(.Refused)
		}
		mode = .Machine_Create_First
		message = "Type a passphrase of 8 bytes at least."
	case .Change_Passphrase, .New_Recovery_Key, .Remove_Principal:
		principal_removal_resume()
		// The root service starts these modes only for a principal whose
		// session runs, passing that principal's number in VALUE_PRINCIPAL.
		// The file is read again here, as the store is the truth, and its
		// principal number must match the requesting principal.
		change_mode = start_mode
		requested_principal := ctx.values[principals.VALUE_PRINCIPAL]
		if !principals.change_principal_valid(requested_principal) {
			change_refusal_log(.Wrong_Principal)
			change_end(.Refused, .Wrong_Principal)
			system.stop(.Refused)
		}
		if !principal_file_read_slot(requested_principal) {
			system.log_fact(.Info, No_Principal_To_Change{})
			change_end(.Refused, .Unknown_Form)
			system.stop(.Refused)
		}
		if !principals.change_principal_matches(requested_principal, number) {
			change_refusal_log(.Wrong_Principal)
			change_end(.Refused, .Wrong_Principal)
			system.stop(.Refused)
		}
		if problem := principals.change_problem(principal_form, change_mode, has_tpm, seal_allowed); problem != .None {
			change_refusal_log(problem)
			// The console that asked gives the cause: the sentence does not
			// fit on one line of the window.
			change_end(.Refused, problem)
			system.stop(.Refused)
		}
		mode = .Change_Current
		if change_mode == .Remove_Principal {
			message = "Type your current passphrase to remove this account."
		} else if principal_form == .Sealed_By_The_Tpm {
			message = "Type your current passphrase: the TPM counts wrong tries."
		} else {
			message = "Type your current passphrase."
		}
		system.log_fact(.Info, Change_Asked{principal = number, principal_name = principal_name_field()})
	case .Remove_Principal_By_Grant:
		principal_removal_resume()
		// Actor at VALUE_PRINCIPAL removes target at VALUE_TARGET_PRINCIPAL
		// under the Principals machine grant: read only target's public header
		// (never its secrets), then prove only the actor's passphrase.
		change_mode = start_mode
		actor_slot := ctx.values[principals.VALUE_PRINCIPAL]
		target_slot := ctx.values[principals.VALUE_TARGET_PRINCIPAL]
		if !principals.change_principal_valid(actor_slot) || !principals.change_principal_valid(target_slot) {
			change_refusal_log(.Wrong_Principal)
			change_end(.Refused, .Wrong_Principal)
			system.stop(.Refused)
		}
		target_id, target_nm, target_nm_len, target_form, target_found := principal_header_read_slot(target_slot)
		if !target_found {
			system.log_fact(.Info, No_Principal_To_Change{})
			change_end(.Refused, .Unknown_Form)
			system.stop(.Refused)
		}
		if problem := principals.change_problem(target_form, change_mode, has_tpm, seal_allowed); problem != .None {
			change_refusal_log(problem)
			change_end(.Refused, problem)
			system.stop(.Refused)
		}
		target_pin_gen, pin_gen_ok := principal_pin_generation_of(target_slot)
		if !pin_gen_ok {
			change_refusal_log(.No_Tpm_Service)
			change_end(.Refused, .No_Tpm_Service)
			system.stop(.Refused)
		}
		removal_target_slot = target_slot
		removal_target_identifier = target_id
		removal_target_pin_generation = target_pin_gen
		removal_target_name = target_nm
		removal_target_name_length = target_nm_len
		if !principal_file_read_slot(actor_slot) || !principals.change_principal_matches(actor_slot, number) {
			change_refusal_log(.Wrong_Principal)
			change_end(.Refused, .Wrong_Principal)
			system.stop(.Refused)
		}
		mode = .Change_Current
		message = "Type your passphrase to remove the selected account."
		system.log_fact(.Info, Change_Asked{principal = target_slot, principal_name = principal_name_field()})
	case .Prove_Wide_Grant:
		principal_removal_resume()
		prove_start(ctx.values[principals.VALUE_PRINCIPAL])
	case .Unlock, .Unlock_Machine_Key_Held:
		principal_removal_resume()
		principal_found = principals_scan_all()
		// After a lock the root service holds the key of the table of
		// principal 0 already: the machine passphrase is not asked again.
		record_state := Record_State.Absent
		if start_mode != .Unlock_Machine_Key_Held {
			record_state = machine_record_read()
		}
		machine_asked := false
		machine_recovery := false // The TPM did not release the machine key: the window asks for the recovery key.
		switch record_state {
		case .Absent:
		case .Present:
			sealed_by_the_tpm := machine_form == .Sealed_By_The_Tpm
			key_form := sealed_by_the_tpm ? root_ring.Machine_Key_Form.Sealed_By_The_Tpm : root_ring.Machine_Key_Form.Passphrase
			awaited_cmd := [7]u64{4 = u64(root_ring.Machine_Key_State.Awaited), 5 = u64(key_form)}
			completion, answered := root_command(.Machine_Key, &awaited_cmd)
			switch {
			case !answered || completion.kind != u32(call_outcome.Call_Outcome.Succeeded):
				system.log_fact(.Info, Machine_State_Not_Taken{outcome = outcome_field(completion.kind)})
			case machine_form == .Sealed_By_The_Tpm_With_Passphrase && !has_tpm:
				// The passphrase opens nothing without the TPM.
				system.log_fact(.Info, Machine_Key_With_Passphrase_Needs_Tpm{})
				machine_asked, machine_recovery = true, true
			case !sealed_by_the_tpm:
				machine_asked = true
			case machine_tpm_unseal() == .Refused:
				// No typing when the TPM releases the key: the window asks
				// only when it does not.
				machine_asked, machine_recovery = true, true
			}
		case .Unreadable:
			// No key comes from a record that cannot be read. The root
			// service refuses each change of the table of principal 0, and
			// a new machine passphrase, so nothing is written over a table
			// or a record that can be good.
			unreadable_cmd := [7]u64{4 = u64(root_ring.Machine_Key_State.Unreadable)}
			completion, answered := root_command(.Machine_Key, &unreadable_cmd)
			if !answered || completion.kind != u32(call_outcome.Call_Outcome.Succeeded) {
				system.log_fact(.Info, Machine_State_Not_Taken{outcome = outcome_field(completion.kind)})
			}
			system.log_fact(.Info, Machine_Record_Unreadable{})
		}
		switch {
		case machine_recovery:
			mode = .Machine_Recovery
			message = "The TPM refused: type the machine recovery key."
			system.log_fact(.Info, Machine_Recovery_Awaited{})
		case machine_asked:
			mode = .Machine_Unlock
			message = "The disk grants of the machine wait for it."
			system.log_fact(.Info, Machine_Passphrase_Awaited{})
		case principal_found:
			principal_ask()
		case:
			system.log_fact(.Info, No_Named_Principal{})
			system.stop(.Done)
		}
	}
	// From here a key must be typed. On a machine with no screen the root
	// service gives no window: one line names what cannot be typed, and the
	// process stops before it pays the blocks of Argon2id.
	if ctx.handles[system.GRANT_DISPLAY] == 0 {
		no_screen_stop()
	}
	// The blocks of Argon2id.
	memory, memory_status := system.memory_create(principals.DERIVATION_MEMORY_PAGES)
	address: rawptr
	if memory_status == .Succeeded {
		address, memory_status = system.memory_map(memory)
	}
	if memory_status != .Succeeded {
		system.log_fact(.Info, Derivation_Memory_Refused{status = status_field(u32(memory_status))})
		system.stop(.Failed)
	}
	work = {bytes = ([^]u8)(address), count = 0, capacity = principals.DERIVATION_MEMORY_KIBIBYTES * 1024}
	display.fonts_map_from_storage(&client)
	window, opened := display.open(ctx, WIDTH, HEIGHT, "unlock")
	if !opened {
		system.stop(.Failed)
	}
	for mode != .Done {
		// A press on an item of the action bar runs its key, as the key
		// does; the next turn draws what it changed.
		if bar_result := draw(&window); bar_result.ran {
			key_run(&window, bar_result.run)
			continue
		}
		wait: system.Wait
		display.wait_events(&wait, &window)
		system.wait_end(&wait)
		for event in interface.window_next_event(&drawing, &window, .Every_Event) {
			switch event.kind {
			case .Pointer:
				// The pointer reaches the action bar only: the window layer
				// gave it to the input of the next frame, and the next turn
				// draws a frame with it.
			case .Key:
				alt_graph_key := event.code == (0x38 | display.KEY_EXTENDED)
				if alt_graph_key {
					unlock_alt_graph_held = event.pressed
				}
				if !event.pressed {
					continue
				}
				// The open list of the action bar takes its keys first.
				press := interface.Key_Press{code = event.code, character = event.character, modifiers = event.modifiers}
				accent_alone: rune
				// When the principal's saved unlock keyboard layout differs from
				// the machine's active layout, translate local scan codes through
				// the principal's layout so passphrases type in the expected layout.
				if unlock_hints_loaded && event.code != 0 && (event.modifiers & display.MODIFIER_CONTROL) == 0 && unlock_hints.keyboard_layout != active_settings_layout() {
					held: keyboard_layout.Level_Keys
					if (event.modifiers & display.MODIFIER_SHIFT) != 0 {
						held += {.Shift}
					}
					if unlock_alt_graph_held {
						held += {.Alt_Graph}
					}
					modifier_key := alt_graph_key || event.code == 0x2A || event.code == 0x36 || event.code == 0x1D || event.code == (0x1D | display.KEY_EXTENDED) || event.code == 0x38
					accent_alone, press.character = keyboard_layout.key_press(&unlock_dead_key, unlock_hints.keyboard_layout, held, event.code, modifier_key)
				}
				outcome := interface.action_bar_key(&bar, press)
				if outcome.ran {
					key_run(&window, outcome.run)
				}
				if !outcome.taken {
					if accent_alone != 0 {
						key_run(&window, interface.Key_Press{character = accent_alone, modifiers = event.modifiers})
					}
					key_run(&window, press)
				}
			case .None, .Presentation, .Go_To, .Resized, .Copy_Asked, .Pasted, .Capture_Size, .Capture_Frame, .Capture_Disconnect, .Capture_Opened, .Surface_Answer, .Work_Area, .Pointer_Delta, .Pointer_Lock_Changed, .Close_Asked:
				// next_event never gives None, and this window does nothing for the other events.
			}
			if mode == .Done {
				break
			}
		}
	}
	system.stop(.Done)
}

// key_run runs one key: a typed key, or the key of an item of the action
// bar that a press ran.
key_run :: proc "contextless" (window: ^display.Window, press: interface.Key_Press) {
	switch {
	case mode == .Unlock && discovered_count > 1 && (press.character == '\t' || press.code == display.KEY_UP || press.code == display.KEY_DOWN):
		// Cycle between discovered named principals on the chooser, clearing
		// any typed bytes and loading the newly selected principal's file and
		// unlock keyboard layout hints.
		erase(typed[:])
		typed_count = 0
		unlock_dead_key = {}
		if press.code == display.KEY_UP {
			discovered_selected = (discovered_selected + discovered_count - 1) % discovered_count
		} else {
			discovered_selected = (discovered_selected + 1) % discovered_count
		}
		if principal_file_read_slot(discovered_principals[discovered_selected].slot) {
			principal_ask()
		}
	case press.code == display.KEY_ESCAPE:
		erase(typed[:])
		typed_count = 0
		unlock_dead_key = {}
	case press.character == '\n':
		unlock_dead_key = {}
		enter(window)
	case press.character == 8:
		// The passphrase is UTF-8: Backspace removes its last
		// whole character, and erases its bytes.
		if typed_count > 0 {
			kept := text_encoding.complete_characters(typed[:typed_count - 1])
			erase(typed[kept:typed_count])
			typed_count = kept
		}
	case (press.modifiers & display.MODIFIER_CONTROL) != 0 && (press.character == 'r' || press.character == 'R'):
		// Ctrl+R asks for a recovery key with no try of the passphrase,
		// which the TPM would count. It types nothing in any mode.
		switch {
		case machine_recovery_offered():
			erase(typed[:])
			typed_count = 0
			system.log_fact(.Info, Machine_Recovery_Asked{})
			machine_recovery_ask("Type the machine recovery key.")
		case principal_recovery_offered():
			erase(typed[:])
			typed_count = 0
			// Not principal_recovery_ask: its line says that the TPM refused,
			// and here the TPM was not asked.
			mode = .Principal_Recovery
			message, message_failed = "Type your recovery key.", false
			system.log_fact(.Info, Principal_Recovery_Asked{principal = number, principal_name = principal_name_field()})
		}
	case text_encoding.character_in_text(press.character):
		// A character whose bytes do not fit is not typed.
		recovery := mode == .Machine_Recovery || mode == .Principal_Recovery
		limit := recovery ? RECOVERY_TYPED_LIMIT : len(typed)
		if typed_count < limit {
			typed_count += text_encoding.character_encode(press.character, typed[typed_count:limit])
		}
	}
}

// The state of the action bar of the window.
bar: interface.Action_Bar_State
