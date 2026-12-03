#+build !freestanding
package interface

import "core:strings"
import "core:testing"

@(test)
protected_text_input_hides_text_and_refuses_clipboard_copy :: proc(t: ^testing.T) {
	records: [256]Draw_Record
	text_buf: [2048]u8
	table := Draw_Table{records = records[:], text = text_buf[:]}
	state: Interface_State
	id := identity("passphrase_field")
	state.focus = id
	state.text_caret = 0
	state.text_anchor = 0

	// Multi-byte UTF-8 secret ("séc!9" = 5 characters, 6 bytes).
	secret_str :: "séc!9"
	secret: [32]u8
	secret_count := copy(secret[:], secret_str)
	state.text_caret = secret_count
	state.text_anchor = 0 // Active selection covering the entire secret.

	input := Input{copy_asked = true}
	frame := frame_begin(&table, &state, &input)
	res := text_input(&frame, {16, 16, 200, 28}, id, secret[:], &secret_count, "Passphrase", "Passphrase", protected = true)
	testing.expect(t, res.focused)
	// Protected field must never copy its secret to the clipboard, with or without selection.
	testing.expect(t, !frame.copy_given)
	testing.expect_value(t, len(frame.copied), 0)

	drawn := string(table.text[:table.text_count])
	testing.expect(t, !strings.contains(drawn, "séc"), "protected text_input must never write plaintext into draw table")
	testing.expect(t, !strings.contains(drawn, "!9"), "protected text_input must never write plaintext into draw table")
	testing.expect(t, strings.contains(drawn, "*****"), "protected text_input must draw one mask glyph per character")
	testing.expect(t, !strings.contains(drawn, "******"), "multi-byte UTF-8 character must draw one mask glyph, not one per byte")
}

@(test)
protected_text_input_line_hides_text_and_respects_long_chunks :: proc(t: ^testing.T) {
	records: [256]Draw_Record
	text_buf: [2048]u8
	table := Draw_Table{records = records[:], text = text_buf[:]}
	frame := Frame{table = &table}

	secret :: "x9Kq!mZ7vR2#wL8nP4b"
	text_input_line(&frame, {10, 10, 260, 28}, secret, len(secret), 0, "Enter value", element = identity("secret_line"), name = "Passphrase", protected = true)
	testing.expect(t, !table.refused && !table.full)
	drawn := string(table.text[:table.text_count])
	testing.expect(t, !strings.contains(drawn, "x9Kq"), "protected text_input_line must never leak plaintext")
	testing.expect(t, !strings.contains(drawn, "wL8n"), "protected text_input_line must never leak plaintext")
	testing.expect(t, strings.contains(drawn, "*******************"), "protected text_input_line must mask every visible character")
}
