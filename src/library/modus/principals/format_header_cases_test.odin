#+build !freestanding
#+build !modus
package principals

import "core:testing"
import "modus:contract/format_header"

// header_cases_refused gives each case of format_header to a decoder, on a
// copy of good bytes: each one is refused, and the good bytes read last.
@(private = "file")
header_cases_refused :: proc(t: ^testing.T, good: []u8, format: format_header.Format, refused: proc(bytes: []u8) -> bool) {
	for header_case in format_header.Header_Case {
		changed := make([]u8, len(good), context.temp_allocator)
		copy(changed, good)
		testing.expectf(t, refused(format_header.header_case_write(changed, format, header_case)), "%v, %v: taken", format, header_case)
	}
	testing.expectf(t, !refused(good), "%v: the good bytes are refused", format)
}

// The records of the principals and of the machine key refuse the version
// 0, one before, one after, the largest u32, another magic and a header of
// 11 bytes at their decoders; their good bytes read last.
@(test)
the_records_of_the_principals_refuse_each_header_case :: proc(t: ^testing.T) {
	principal := test_file()
	principal_bytes: [FILE_SIZE]u8
	file_encode(&principal, &principal_bytes)
	header_cases_refused(t, principal_bytes[:], .Principal_File, proc(bytes: []u8) -> bool {
		_, _, problem := file_decode(bytes)
		return problem != .None
	})

	machine := test_machine_file()
	machine_bytes: [MACHINE_FILE_SIZE]u8
	machine_file_encode(&machine, &machine_bytes)
	header_cases_refused(t, machine_bytes[:], .Machine_Key_Record, proc(bytes: []u8) -> bool {
		_, _, problem := machine_file_decode(bytes)
		return problem != .None
	})

	machine_tpm := test_machine_tpm_file()
	machine_tpm_bytes: [MACHINE_TPM_FILE_SIZE]u8
	machine_tpm_file_encode(&machine_tpm, &machine_tpm_bytes)
	header_cases_refused(t, machine_tpm_bytes[:], .Machine_Tpm_Record, proc(bytes: []u8) -> bool {
		_, _, problem := machine_tpm_file_decode(bytes)
		return problem != .None
	})

	passphrase := test_machine_tpm_passphrase_file()
	passphrase_bytes: [MACHINE_TPM_PASSPHRASE_FILE_SIZE]u8
	machine_tpm_passphrase_file_encode(&passphrase, &passphrase_bytes)
	header_cases_refused(t, passphrase_bytes[:], .Machine_Tpm_Passphrase_Record, proc(bytes: []u8) -> bool {
		_, _, problem := machine_tpm_passphrase_file_decode(bytes)
		return problem != .None
	})

	principal_tpm := test_principal_tpm_file()
	principal_tpm_bytes: [PRINCIPAL_TPM_FILE_SIZE]u8
	principal_tpm_file_encode(&principal_tpm, &principal_tpm_bytes)
	header_cases_refused(t, principal_tpm_bytes[:], .Principal_Tpm_File, proc(bytes: []u8) -> bool {
		_, _, problem := principal_tpm_file_decode(bytes)
		return problem != .None
	})

	secrets: [SECRET_KEYS_SIZE]u8
	recovery_key: [RECOVERY_KEY_SIZE]u8
	nonce: [NONCE_SIZE]u8
	for index in 0 ..< SECRET_KEYS_SIZE {
		secrets[index] = u8(0x33 + index * 7)
	}
	for index in 0 ..< RECOVERY_KEY_SIZE {
		recovery_key[index] = u8(0xA1 + index * 3)
	}
	for index in 0 ..< NONCE_SIZE {
		nonce[index] = u8(0x55 + index)
	}
	recovery_bytes: [NON_TPM_RECOVERY_SIZE]u8
	testing.expect_value(t, non_tpm_recovery_seal(1, "alice", &secrets, &recovery_key, &nonce, &recovery_bytes), Non_Tpm_Recovery_Problem.None)
	header_cases_refused(t, recovery_bytes[:], .Non_Tpm_Recovery_Record, proc(bytes: []u8) -> bool {
		_, _, problem := non_tpm_recovery_decode(bytes)
		return problem != .None
	})

	removal_bytes: [REMOVAL_RECORD_SIZE]u8
	testing.expect_value(t, removal_record_encode({slot = 1, step = .Marked, pin_generation = 4, identifier = Principal_Identifier{0 = 0xAA, 31 = 0x55}}, &removal_bytes), Removal_Problem.None)
	header_cases_refused(t, removal_bytes[:], .Principal_Removal, proc(bytes: []u8) -> bool {
		_, problem := removal_record_decode(bytes)
		return problem != .None
	})
}
