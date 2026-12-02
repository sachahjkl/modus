// The evaluation of a Lex declaration file on the host, through the one
// evaluator, to its canonical output (src/md/features/lex_json_projection.md).
// The command lex and the reader of the module descriptions both use it.
package foundation

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/tree_hash"
import "modus:lex_evaluator"
import "modus:lex_parser"

// Plan value: the largest canonical output that the host keeps for one
// declaration. The largest declaration text is 16 MiB; its value written
// whole is a few times that. A GiB refuses no declaration of this
// repository and stops a value that only a runaway expansion can reach.
LEX_EVAL_OUTPUT_BYTES_MOST :: 1 << 30

// Plan value: the first output buffer. A pin file or a lexicon fits in it;
// a larger value doubles the buffer and evaluates again.
LEX_EVAL_OUTPUT_BYTES_FIRST :: 64 * 1024

// The folder whose .lex files an import reads, and the tree of the
// repository, which gives the trees that an evaluation reaches.
@(private = "file")
Import_Folder :: struct {
	folder: string,
	tree:   ^Source_Tree,
}

// lex_import_loader reads import("path.lex") from the folder of the file.
// The evaluator calls it with no context: it takes the default context of
// the host to read the file, and keeps the text in the temporary allocator
// for the life of the evaluation.
@(private = "file")
lex_import_loader :: proc(import_folder: ^Import_Folder) -> lex_evaluator.Declaration_Loader {
	return {
		data = import_folder,
		load_path = proc "contextless" (data: rawptr, path: string) -> (string, bool) {
			context = runtime.default_context()
			if !declaration_eval.declaration_path_valid(path) {
				return "", false
			}
			folder := (^Import_Folder)(data)
			full_path, _ := filepath.join({folder.folder, path}, context.temp_allocator)
			bytes, error := os.read_entire_file(full_path, context.temp_allocator)
			if error != nil {
				return "", false
			}
			return string(bytes), true
		},
		load_object = proc "contextless" (data: rawptr, kind: tree_hash.Tree_Entry_Kind, hash: blake3.Hash) -> ([]u8, bool) {
			context = runtime.default_context()
			// The host holds the tree of the repository only: a lexicon
			// that reaches another tree stops with Tree_Absent.
			import_folder := (^Import_Folder)(data)
			if import_folder.tree == nil {
				return nil, false
			}
			return source_tree_object(import_folder.tree, kind, hash)
		},
	}
}

// The pools of the evaluator, kept for the next evaluation of the same
// thread: the evaluator carves its pools again over the same memory at each
// evaluation, as the service declaration_eval does in its arena. The
// workspace itself starts at zero for each evaluation. Both come from the
// heap of the process, not from the allocator of the context: a caller
// that frees its own allocator, as the runner of the host tests does at the
// end of a test, must not free the memory that the next evaluation of the
// thread writes. A new
// allocation for each file costs a page fault and a fill of zero over
// megabytes, which a read of every module description pays one time for
// each file.
@(thread_local, private = "file")
lex_evaluation_pools_memory: []u8
@(thread_local, private = "file")
lex_evaluation_workspace: ^lex_evaluator.Declaration_Workspace

// lex_evaluation_pools_memory_of gives the kept memory of the pools, at
// least bytes long, and allocates a larger one when it is shorter.
@(private = "file")
lex_evaluation_pools_memory_of :: proc(bytes: int) -> (memory: []u8, problem: mem.Allocator_Error) {
	if len(lex_evaluation_pools_memory) < bytes {
		if lex_evaluation_pools_memory != nil {
			mem.free_bytes(lex_evaluation_pools_memory, runtime.heap_allocator())
		}
		lex_evaluation_pools_memory = nil
		lex_evaluation_pools_memory = mem.alloc_bytes(bytes, 64, runtime.heap_allocator()) or_return
	}
	return lex_evaluation_pools_memory[:bytes], nil
}

// lex_evaluate_source evaluates source, whose imports come from folder,
// and gives its canonical output with the status Ok, checked whole by
// declaration_eval.output_validate. On a refusal it gives the sentence of
// the refusal, with the place in name. With a tree, here() is the tree of
// folder in it, and the evaluation reads the trees that it reaches from it.
// field_path forces that field only.
lex_evaluate_source :: proc(name, source, folder: string, allocator := context.allocator, tree: ^Source_Tree = nil, field_path := "") -> (output: []u8, refusal: string) {
	import_folder := Import_Folder{folder = folder, tree = tree}
	config := lex_evaluator.Declaration_Config{
		loader = lex_import_loader(&import_folder),
	}
	if tree != nil {
		config.here_hash, config.has_here = source_tree_folder_hash(tree, folder)
	}
	output_bytes := max(LEX_EVAL_OUTPUT_BYTES_FIRST, len(source) * 4)
	scale := lex_evaluator.declaration_scale_of_text(u64(len(source)))
	if lex_evaluation_workspace == nil {
		lex_evaluation_workspace = new(lex_evaluator.Declaration_Workspace, runtime.heap_allocator())
	}
	// The counters of the workspace start at zero for each evaluation, as a
	// new workspace of the service does: only the pool memory is kept.
	lex_evaluation_workspace^ = {}
	workspace := lex_evaluation_workspace
	for {
		pools := lex_evaluator.declaration_pools_of_scale(scale)
		memory, memory_problem := lex_evaluation_pools_memory_of(lex_evaluator.declaration_workspace_bytes(pools))
		if memory_problem != nil {
			return nil, fmt.tprintf("%s: the value of the declaration was not evaluated: the host gave no memory for the pools of the evaluator (%v)", name, memory_problem)
		}
		lex_evaluator.declaration_workspace_carve(workspace, memory, pools)
		buffer := make([]u8, output_bytes, allocator)
		written, fits := lex_evaluator.declaration_evaluate_to_buffer(workspace, source, field_path, config, buffer)
		if !fits {
			delete(buffer, allocator)
			if output_bytes >= LEX_EVAL_OUTPUT_BYTES_MOST {
				return nil, fmt.tprintf("%s: the value of the declaration was not written: it is larger than %d bytes", name, LEX_EVAL_OUTPUT_BYTES_MOST)
			}
			output_bytes = min(output_bytes * 2, LEX_EVAL_OUTPUT_BYTES_MOST)
			continue
		}
		header, validate_refusal := declaration_eval.output_validate(buffer[:written])
		if validate_refusal != .None {
			delete(buffer, allocator)
			return nil, fmt.tprintf("%s: the value of the declaration was not read: the evaluator wrote an output that its reader refuses (%v)", name, validate_refusal)
		}
		switch header.status {
		case .Ok:
			return buffer[:written], ""
		case .Refused:
			next_scale, can_grow := lex_evaluator.declaration_scale_after(workspace, scale)
			if header.failure_kind == .Pool_Exhausted && can_grow {
				delete(buffer, allocator)
				scale = next_scale
				continue
			}
			reader := declaration_eval.Output_Reader{bytes = buffer[:written], offset = declaration_eval.OUTPUT_HEADER_BYTES}
			detail, _ := declaration_eval.output_read_string(&reader)
			sentence := lex_refusal_sentence(name, header, detail)
			delete(buffer, allocator)
			return nil, sentence
		}
	}
}

// lex_evaluate_file reads the file at path and evaluates it, with its
// imports from its own folder. A file of the repository has the tree of its
// folder as here(), and reads the trees of the repository.
lex_evaluate_file :: proc(path: string, allocator := context.allocator, field_path := "") -> (output: []u8, refusal: string) {
	bytes, error := os.read_entire_file(path, context.temp_allocator)
	if error != nil {
		return nil, fmt.tprintf("%s: the declaration was not read: %v", path, error)
	}
	if len(bytes) > lex_parser.DECLARATION_TEXT_BYTES_MOST {
		return nil, fmt.tprintf("%s: the declaration was not evaluated: its %d bytes are more than the %d bytes of a declaration text", path, len(bytes), lex_parser.DECLARATION_TEXT_BYTES_MOST)
	}
	tree, tree_problem := source_tree_read()
	if tree_problem != "" {
		return nil, fmt.tprintf("%s: the declaration was not evaluated: the tree of the repository was not read: %s", path, tree_problem)
	}
	return lex_evaluate_source(path, string(bytes), filepath.dir(path), allocator, tree, field_path)
}

// lex_refusal_sentence writes the refusal of an evaluation as an error
// sentence: the place, what did not happen, the cause, and the detail
// of the evaluator when it gives one.
lex_refusal_sentence :: proc(name: string, header: declaration_eval.Output_Header, detail: string) -> string {
	place := name
	if header.line != 0 {
		place = fmt.tprintf("%s:%d:%d", name, header.line, header.column)
	}
	cause := lex_failure_kind_words(header.failure_kind)
	if detail == "" {
		return fmt.tprintf("%s: the value of the declaration was not evaluated: %s", place, cause)
	}
	return fmt.tprintf("%s: the value of the declaration was not evaluated: %s (%s)", place, cause, detail)
}

// lex_failure_kind_words gives the cause that each failure kind states.
lex_failure_kind_words :: proc(kind: declaration_eval.Failure_Kind) -> string {
	switch kind {
	case .None:
		return "the evaluator gave no cause"
	case .Parse_Error:
		return "the text does not parse"
	case .Cycle_Detected:
		return "a value depends on itself"
	case .Step_Bound_Reached:
		return "the evaluation reached its budget of steps"
	case .Depth_Bound_Reached:
		return "the value nests deeper than the evaluation allows"
	case .Stack_Bound_Reached:
		return "the evaluation reached its stack bound"
	case .Effect_Refused:
		return "the declaration calls a command with an effect, and a declaration runs none"
	case .Unknown_Name:
		return "a name has no value here; here() has none outside the repository, and catalog none in a declaration"
	case .Unknown_Command:
		return "a command has no definition here"
	case .Type_Error:
		return "a value has a kind that its use refuses"
	case .Field_Unknown:
		return "a record has no field of that name"
	case .Division_By_Zero:
		return "a division by zero"
	case .Overflow:
		return "an integer is past the range of 64 bits"
	case .Import_Path_Refused:
		return "the path of an import is not a relative .lex path inside the folder"
	case .Import_Not_Found:
		return "the imported file is not in the folder or in the tree"
	case .Pool_Exhausted:
		return "the declaration is larger than the largest pools of the evaluator"
	case .Unserializable_Value:
		return "the value holds a function or another kind that has no written form"
	case .Recipe_Refused:
		return "the conversion of a recipe refused it"
	case .Assertion_Failed:
		return "an assert() found its condition false"
	case .No_Matching_Arm:
		return "a match has no arm for the value"
	case .Tree_Absent:
		return "the evaluation reached an object of a tree that its tree source does not hold: the host holds the tree of the repository only"
	case .Input_Not_Pinned:
		return "an input has no pin in pins.lex; run lexicons.update"
	case .Pin_Not_Declared:
		return "a pin of pins.lex names no input of the lexicon"
	case .Input_Name_Reserved:
		return "an input has the name of a name of the evaluation"
	case .Output_Name_Reserved:
		return "an output is named inputs, source or outputs, which a reference reads apart from the outputs"
	case .Outputs_Read:
		return "the value of a lexicon is its outputs: read x.<output>, not x.outputs"
	case .Input_Override_Not_Reference:
		return "an input override applies to a declaration reference, not a lexicon record made in the same evaluation"
	}
	return "the evaluator gave no cause"
}
