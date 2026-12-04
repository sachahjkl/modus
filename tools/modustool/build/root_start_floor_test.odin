package build

import "core:odin/ast"
import "core:odin/parser"
import "core:os"
import "core:strings"
import "core:testing"
import "modustool:foundation"

// The root service reads one floor for a start: the budget of the start
// (budget_of), the reserve of a row of the start list
// (start_list_reserve) and the share that it keeps for the starts that are
// no row (start_list_kept_pages) each take it from start_floor_of, and
// none of them adds a part to it. The price of the objects that a starter
// gives (rd.given_table_pages) is counted in start_floor_of alone, so no
// start pays a part that the reserve and the kept share do not hold
// (src/md/features/module_budget_request.md, "The floor of a start").

@(private = "file")
ROOT_SOURCE_FOLDER :: "src/modules/system/root"

@(private = "file")
Floor_Walk :: struct {
	floor_calls:        int, // Calls of start_floor_of for a module of the image.
	floor_assignments:  [dynamic]string, // Assignments to a floor after the call.
	given_price_calls:  int, // Calls of rd.given_table_pages.
}

@(private = "file")
floor_walk_visit :: proc(visitor: ^ast.Visitor, node: ^ast.Node) -> ^ast.Visitor {
	walk := (^Floor_Walk)(visitor.data)
	if node == nil {
		return nil
	}
	#partial switch item in node.derived {
	case ^ast.Call_Expr:
		if ident, is_ident := item.expr.derived.(^ast.Ident); is_ident && ident.name == "start_floor_of" && len(item.args) == 4 {
			if last, last_is_ident := item.args[3].derived.(^ast.Ident); last_is_ident && last.name == "true" {
				walk.floor_calls += 1
			}
		}
		if selector, is_selector := item.expr.derived.(^ast.Selector_Expr); is_selector && selector.field != nil && selector.field.name == "given_table_pages" {
			walk.given_price_calls += 1
		}
	case ^ast.Assign_Stmt:
		for left in item.lhs {
			text := left_text(left)
			if text == "floor" || text == "floor.pages" {
				append(&walk.floor_assignments, text)
			}
		}
	}
	return visitor
}

@(private = "file")
left_text :: proc(expr: ^ast.Expr) -> string {
	#partial switch item in expr.derived {
	case ^ast.Ident:
		return item.name
	case ^ast.Selector_Expr:
		if base, is_ident := item.expr.derived.(^ast.Ident); is_ident && item.field != nil {
			return strings.concatenate({base.name, ".", item.field.name}, context.temp_allocator)
		}
	}
	return ""
}

@(private = "file")
root_procedures :: proc(t: ^testing.T) -> map[string]^ast.Proc_Lit {
	procedures := make(map[string]^ast.Proc_Lit, context.temp_allocator)
	matches, listed := foundation.source_files_in_folder(ROOT_SOURCE_FOLDER)
	testing.expect(t, listed && len(matches) > 0, "the sources of the root service are not found")
	for path in matches {
		if strings.has_suffix(path, "_test.odin") || strings.has_suffix(path, "_test.fm") {
			continue
		}
		source, read_error := os.read_entire_file(path, context.temp_allocator)
		testing.expectf(t, read_error == nil, "%s cannot be read", path)
		file := ast.new_from_positions(ast.File, {}, {})
		file.src = foundation.source_for_odin_parser(path, string(source))
		file.fullpath = path
		reader := parser.default_parser()
		reader.err = foundation.tokenizer_quiet_error
		reader.warn = foundation.tokenizer_quiet_error
		parsed := parser.parse_file(&reader, file)
		testing.expectf(t, parsed && file.syntax_error_count == 0, "%s does not parse", path)
		for declaration in file.decls {
			value, is_value := declaration.derived.(^ast.Value_Decl)
			if !is_value || len(value.names) != 1 || len(value.values) != 1 {
				continue
			}
			name, has_name := value.names[0].derived.(^ast.Ident)
			literal, is_proc := value.values[0].derived.(^ast.Proc_Lit)
			if has_name && is_proc {
				procedures[name.name] = literal
			}
		}
	}
	return procedures
}

@(private = "file")
floor_walk_of :: proc(literal: ^ast.Proc_Lit) -> Floor_Walk {
	walk := Floor_Walk{floor_assignments = make([dynamic]string, context.temp_allocator)}
	visitor := ast.Visitor{visit = floor_walk_visit, data = &walk}
	ast.walk(&visitor, literal.body)
	return walk
}

@(test)
test_root_reads_one_floor_for_a_start :: proc(t: ^testing.T) {
	procedures := root_procedures(t)
	for name in ([?]string{"budget_of", "start_list_reserve", "start_list_kept_pages"}) {
		literal, found := procedures[name]
		testing.expectf(t, found, "the root service has no procedure %s", name)
		if !found {
			continue
		}
		walk := floor_walk_of(literal)
		testing.expectf(t, walk.floor_calls >= 1, "%s does not take its floor from start_floor_of", name)
		testing.expectf(t, len(walk.floor_assignments) == 0, "%s changes the floor of start_floor_of: %v", name, walk.floor_assignments)
		testing.expectf(t, walk.given_price_calls == 0, "%s prices the given objects past start_floor_of", name)
	}
	// budget_of takes no part of a floor from its caller.
	if literal, found := procedures["budget_of"]; found {
		names := make([dynamic]string, context.temp_allocator)
		for field in literal.type.params.list {
			for name in field.names {
				if ident, is_ident := name.derived.(^ast.Ident); is_ident {
					append(&names, ident.name)
				}
			}
		}
		testing.expect_value(t, len(names), 3)
		if len(names) == 3 {
			testing.expect_value(t, names[0], "file")
			testing.expect_value(t, names[1], "name")
			testing.expect_value(t, names[2], "principal")
		}
	}
	// The given objects are priced at one place.
	pricing := 0
	for name, literal in procedures {
		walk := floor_walk_of(literal)
		if walk.given_price_calls != 0 {
			pricing += 1
			testing.expectf(t, name == "start_floor_of", "%s prices the given objects past start_floor_of", name)
		}
	}
	testing.expect_value(t, pricing, 1)
}
