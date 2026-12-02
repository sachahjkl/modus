package terminal_records

// Terminal-side color mapping and ring transmission for syntax-highlighted
// code runs (modus:contract/code_runs).

import "modus:contract/code_runs"
import "modus:contract/ring"
import "modus:graphics"

#assert(code_runs.CODE_RUN_LIMIT == RUN_LIMIT / size_of(code_runs.Code_Run))
#assert(EDIT_TEXT_LIMIT <= int(max(u16)))

// The class of the colors of code of each kind. Parameter, Module and
// Variable have the color of the text around them, as the names of the
// parameters on the site; an unfinished text has the color of a text, so
// that a text does not change its color at each key; an unknown name is
// quiet, not red: the error comes when the line runs.
@(rodata)
code_kind_classes := [code_runs.Code_Kind]graphics.Code_Class {
	.None            = .None,
	.Function        = .Name,
	.Module          = .None,
	.Type            = .Type,
	.Parameter       = .None,
	.Variable        = .None,
	.Number          = .Literal,
	.Text            = .Literal,
	.Text_Unfinished = .Literal,
	.Operator        = .Punctuation,
	.Arrow           = .Punctuation,
	.Words           = .Comment,
	.Unknown         = .Comment,
}

// code_kind_color gives the color of a kind on a dark surface, or plain
// when the kind has no class of its own.
code_kind_color :: proc "contextless" (kind: code_runs.Code_Kind, plain: graphics.Color) -> graphics.Color {
	class := code_kind_classes[kind]
	return class == .None ? plain : graphics.code_class_color(class, graphics.appearance)
}

// code_runs_send gives the runs of the next record of a target: Kind.Edit,
// or Kind.List_Row with the number of its row. The process sends it just
// before that record. No runs: nothing is sent, and the record is plain.
// The runs of an edit line go in as many records as they need, up to
// EDIT_CODE_RUN_LIMIT; a row of the list takes CODE_RUN_LIMIT runs.
code_runs_send :: proc "contextless" (terminal: ^Terminal, target: Kind, row: int, runs: []code_runs.Code_Run) {
	rest := runs[:min(len(runs), target == .Edit ? code_runs.EDIT_CODE_RUN_LIMIT : code_runs.CODE_RUN_LIMIT)]
	for len(rest) > 0 {
		count := min(len(rest), code_runs.CODE_RUN_LIMIT)
		append(terminal, string(([^]u8)(raw_data(rest))[:count * size_of(code_runs.Code_Run)]))
		push(terminal, ring.Record{kind = u32(Kind.Code_Runs), tag = u32(count * size_of(code_runs.Code_Run)), values = {0 = u64(target), 1 = u64(max(row, 0))}})
		rest = rest[count:]
	}
}
