#+build !freestanding
#+build !modus
package video_codec

import "core:testing"
import "modus:contract/format_header"

@(test)
video_codec_keyframe_and_sparse_delta_lossless_round_trip :: proc(t: ^testing.T) {
	_, bad := frame_kind_of_word(99)
	testing.expect(t, !bad)

	W :: u16(64)
	H :: u16(48)
	frame1: [int(W) * int(H) * 4]u8
	for i in 0 ..< len(frame1) {
		frame1[i] = u8((i / 4) % 17)
	}
	wire: [32768]u8
	key_n, key_tiles, r1 := encode_frame(W, H, frame1[:], nil, wire[:])
	testing.expect_value(t, r1, Codec_Refusal.None)
	testing.expect_value(t, key_tiles, 12) // 4x3 tiles
	testing.expect(t, key_n < len(frame1)) // LZ4 compresses desktop patterns significantly!

	recon: [len(frame1)]u8
	dec_tiles, r2 := decode_frame(wire[:key_n], W, H, recon[:])
	// Each case of the format header: the version 0, one before, one after,
	// the largest u32, another magic and 11 bytes are refused.
	for header_case in format_header.Header_Case {
		changed := make([]u8, len(wire[:key_n]), context.temp_allocator)
		copy(changed, wire[:key_n])
		changed = format_header.header_case_write(changed, .Video_Frame, header_case)
		case_recon: [len(frame1)]u8
		_, case_refusal := decode_frame(changed, W, H, case_recon[:])
		testing.expectf(t, case_refusal != .None, "Video_Frame, %v: taken", header_case)
	}
	testing.expect_value(t, r2, Codec_Refusal.None)
	testing.expect_value(t, dec_tiles, 12)
	testing.expect(t, recon == frame1)

	// Change a single pixel -> delta encodes ONLY 1 of 12 tiles!
	frame2 := frame1
	frame2[128] = 0xEE
	delta_n, delta_tiles, r3 := encode_frame(W, H, frame2[:], frame1[:], wire[:])
	testing.expect_value(t, r3, Codec_Refusal.None)
	testing.expect_value(t, delta_tiles, 1)
	testing.expect(t, delta_n < 128) // Tiny compressed single-tile delta!

	dec2, r4 := decode_frame(wire[:delta_n], W, H, recon[:])
	testing.expect_value(t, r4, Codec_Refusal.None)
	testing.expect_value(t, dec2, 1)
	testing.expect(t, recon == frame2)

	// Corrupt magic & trailing byte refused.
	bad_wire := wire[:delta_n]
	bad_wire[0] ~= 0x20
	_, rb := decode_frame(bad_wire, W, H, recon[:])
	testing.expect_value(t, rb, Codec_Refusal.Bad_Magic)
	bad_wire[0] ~= 0x20

	// Another version of the format: 0, the version before, the next one, the largest u32.
	expected := format_header.identity(.Video_Frame).version
	for version in ([]u32{0, expected - 1, expected + 1, max(u32)}) {
		bad_wire[8], bad_wire[9], bad_wire[10], bad_wire[11] = u8(version), u8(version >> 8), u8(version >> 16), u8(version >> 24)
		_, rv := decode_frame(bad_wire, W, H, recon[:])
		testing.expect_value(t, rv, Codec_Refusal.Other_Version)
	}
	_, rt := decode_frame(bad_wire[:format_header.HEADER_SIZE - 1], W, H, recon[:])
	testing.expect_value(t, rt, Codec_Refusal.Truncated)
}
