#+build !freestanding
#+build !modus
package ast_codebase

import "core:testing"
import "modus:contract/format_header"

// Each case of the format header goes through the border of the format:
// the version 0, one before, one after, the largest u32, another magic and
// a header of 11 bytes are each refused; the good bytes read last.
@(test)
the_codebase_syntax_tree_refuses_each_header_case :: proc(t: ^testing.T) {
	codebase := new(Codebase)
	defer free(codebase)
	decoded := new(Codebase)
	defer free(decoded)
	parameter, _ := param_make("x", .Int)
	variable, _ := ast_add_var(codebase, 0, "x")
	returned, _ := ast_add_return(codebase, variable)
	statements := [1]Node_Id{returned}
	block, _ := ast_add_block(codebase, statements[:])
	parameters := [1]Param{parameter}
	_, added := codebase_add_definition(codebase, "identity", parameters[:], .Int, block)
	testing.expect(t, added)
	wire: [8192]u8
	written, encoded := codebase_encode(codebase, wire[:])
	testing.expect_value(t, encoded, Codec_Error.Ok)
	good := wire[:written]
	for header_case in format_header.Header_Case {
		changed := make([]u8, len(good), context.temp_allocator)
		copy(changed, good)
		changed = format_header.header_case_write(changed, .Codebase_Syntax_Tree, header_case)
		testing.expectf(t, codebase_decode(changed, decoded) != .Ok, "Codebase_Syntax_Tree, %v: taken", header_case)
	}
	testing.expect_value(t, codebase_decode(good, decoded), Codec_Error.Ok)
}
