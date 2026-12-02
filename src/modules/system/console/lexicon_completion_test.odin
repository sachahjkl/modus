#+build !freestanding
#+build !modus
package console

import "core:mem"
import "core:testing"
import "modus:contract/blake3"
import "modus:lex_evaluator"
import "modus:line_editor"
import "modus:system"

@(test)
lexicon_completion_shows_output_about_sentence :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	lexicon_completions = {}
	completion = {}

	src := `lexicon {
	  about   = "Computes the Collatz stopping time for positive integers.",
	  license = "MIT",
	  source  = here(),
	  outputs = {
	    default = described(1, { about = "Computes the Collatz sequence length for a given number." }),
	    cli     = described(2, { about = "Runs the Collatz counter from the console." }),
	  },
	}`

	ws := new(lex_evaluator.Declaration_Workspace, context.temp_allocator)
	pools := lex_evaluator.declaration_pools_of_scale(0)
	memory, _ := mem.alloc_bytes(lex_evaluator.declaration_workspace_bytes(pools), 64, context.temp_allocator)
	testing.expect(t, lex_evaluator.declaration_workspace_carve(ws, memory, pools))
	out_buf: [8192]u8
	here := blake3.hash(transmute([]u8)string("collatz-completion-tree"))
	written, ok := lex_evaluator.declaration_evaluate_to_buffer(ws, src, "", {has_here = true, here_hash = here, stack_bytes = 2 * 1024 * 1024}, out_buf[:])
	testing.expect(t, ok)

	testing.expect(t, lexicon_completion_register("collatz", out_buf[:written]))

	place := line_editor.Completion_Context{place = .Member, owner = "collatz"}
	names_collect(&completion.names, place)
	testing.expect_value(t, completion.names.count, 2)

	// Record fields are sorted alphabetically: cli, default.
	about_buf: [256]u8
	w0 := system.Writer{buffer = about_buf[:]}
	candidate_about(&w0, completion.names.items[0])
	testing.expect_value(t, completion.names.items[0].name, "cli")
	testing.expect_value(t, string(system.written(&w0)), "Runs the Collatz counter from the console.")

	w1 := system.Writer{buffer = about_buf[:]}
	candidate_about(&w1, completion.names.items[1])
	testing.expect_value(t, completion.names.items[1].name, "default")
	testing.expect_value(t, string(system.written(&w1)), "Computes the Collatz sequence length for a given number.")
}
