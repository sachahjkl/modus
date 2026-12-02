// The pages of the site (docs/SITE.md, "The pages"). Each page is generated
// from files of the repository or from the logs of the last machine tests.
// The home is the front door and shows the system; every other page is
// documentation: a guide (a document of docs/) or a reference table.
package site

import "modus:contract/value_kinds"
import "core:fmt"
import "core:slice"
import "core:strings"
import "modustool:foundation"
import "modustool:resources"
import "modustool:build"
import "modustool:checks"

// The file of the table of the commands of the tool.
SITE_TOOL_MAIN_FILE :: "tools/modustool/main.odin"

// A table that the reference shows: its file and its title, for its
// line in the index of the reference.
Site_Reference_Entry :: struct {
	path:   string,
	title:  string,
	what:   string,
	source: string,
	count:  int, // The rows of its tables: the docs home shows it.
	kind:   value_kinds.Value_Kind, // The kind of what its rows name: the docs home shows its icon.
}

// The kind of a column of a table (docs/SITE.md, "The tables"): it gives the
// least width of the column, and whether its cells may wrap. The writer of
// each table knows what each column holds, so it states the kind.
Site_Column_Kind :: enum {
	Name, // An identifier, a path, a signature: one line.
	Short, // A few words: a kind, a status, a version.
	Prose, // Sentences: at least about 28 characters wide.
	Line, // A quoted line of a log or of code: at least about 60 characters of the monospace font.
	Date, // A date and a time: never broken.
	Number, // A number: never broken, aligned right.
	List, // Several names, one value each (site_value_list): broken between the names, never inside one.
	Hash, // A hash or a key in hexadecimal: one line, as wide as the room that the other columns leave, cut by the browser.
	Any, // A column of a table of a document, whose kind the tool does not know.
}

site_column_classes := [Site_Column_Kind]string {
	.Name   = "column-name",
	.Short  = "column-short",
	.Prose  = "column-prose",
	.Line   = "column-line",
	.Date   = "column-date",
	.Number = "column-number",
	.List   = "column-list",
	.Hash   = "column-hash",
	.Any    = "column-any",
}

Site_Column :: struct {
	header: string,
	kind:   Site_Column_Kind,
}

// The columns of the table of the measured numbers: the sentence, the line
// of the log as it is quoted, where it comes from, and when the log was
// written.
site_numbers_columns := [?]Site_Column {
	{"What", .Prose},
	{"The line of the log", .Line},
	{"Log, line, machine", .Prose},
	{"Written", .Date},
}

// A table that is being written: where it starts in the builder, and the
// kind of each column.
Site_Table :: struct {
	start:   int,
	kinds:   []Site_Column_Kind,
	classes: []string, // The class of the cells of each column: its kind, and the kind of its values.
	headers: []string, // The head of each column: on a narrow screen a row is a block, and each cell says its column.
}

// site_column_value_kind gives the kind of the values of a column: the one
// that its writer states, else the number kind for a column of numbers and
// the time kind for a column of dates. A column of names or of prose holds
// no value of one kind.
site_column_value_kind :: proc(column_kind: Site_Column_Kind, stated: value_kinds.Value_Kind) -> value_kinds.Value_Kind {
	if stated != .None {
		return stated
	}
	#partial switch column_kind {
	case .Number:
		return .Number
	case .Date:
		return .Time
	}
	return .None
}

// site_table_start writes the start of a table: its box, which scrolls
// sideways when the table is wider than the page and which the keyboard
// reaches (a region named by the name of the table), and its header cells,
// each with the class of the kind of its column. A column whose values
// are all of one kind (values, by the place of the column; .None for a
// column of another sort) shows the icon of that kind once, in its head,
// and its cells keep the font and the color of the kind: no row repeats
// the icon (docs/SITE.md, "The kinds of values"). A table with a column
// of hashes takes the whole width of its box: a hash shows more of its
// digits in the room that a table of its natural width leaves empty
// (docs/SITE.md, "The tables").
site_table_start :: proc(b: ^strings.Builder, name: string, columns: []Site_Column, values: []value_kinds.Value_Kind = nil) -> Site_Table {
	table := Site_Table{start = strings.builder_len(b^), kinds = make([]Site_Column_Kind, len(columns), context.temp_allocator), classes = make([]string, len(columns), context.temp_allocator), headers = make([]string, len(columns), context.temp_allocator)}
	whole_width := false
	for column in columns {
		if column.kind == .Hash {
			whole_width = true
		}
	}
	strings.write_string(b, whole_width ? "<div class=\"table table-whole-width\" role=\"region\" tabindex=\"0\" aria-label=\"" : "<div class=\"table\" role=\"region\" tabindex=\"0\" aria-label=\"")
	foundation.html_escape(b, name)
	strings.write_string(b, "\"><table>\n<thead><tr>")
	for column, index in columns {
		table.kinds[index] = column.kind
		table.headers[index] = column.header
		stated: value_kinds.Value_Kind = index < len(values) ? values[index] : .None
		value_kind := site_column_value_kind(column.kind, stated)
		table.classes[index] = site_column_classes[column.kind]
		head_class := site_column_classes[column.kind]
		if value_kind != .None {
			value_name := value_kinds.VALUE_KIND_NAMES[value_kind]
			table.classes[index] = strings.concatenate({site_column_classes[column.kind], " value value-", value_name}, context.temp_allocator)
			head_class = strings.concatenate({site_column_classes[column.kind], " value-head value-icon value-", value_name}, context.temp_allocator)
		}
		fmt.sbprintf(b, "<th scope=\"col\" class=\"%s\">", head_class)
		foundation.html_escape(b, column.header)
		strings.write_string(b, "</th>")
	}
	strings.write_string(b, "</tr></thead>\n<tbody>\n")
	return table
}

// site_table_end ends a table, and gives each cell of its body the class
// of the kind of its column: the writers of the rows need not repeat it.
site_table_end :: proc(b: ^strings.Builder, table: Site_Table) {
	strings.write_string(b, "</tbody></table></div>\n")
	written := strings.to_string(b^)
	body_start := strings.index(written[table.start:], "<tbody>")
	if body_start < 0 {
		return
	}
	body_start += table.start
	body := strings.clone(written[body_start:], context.temp_allocator)
	resize(&b.buf, body_start)
	strings.write_string(b, site_table_cells_with_classes(body, table.classes, table.headers))
}

// site_table_cells_with_classes gives the body of a table with the class
// of its column on each cell, by the place of the cell in its row, and
// with the head of its column as `data-label` on each cell after the
// first: on a narrow screen a row is a block, the first cell is its title,
// and each other cell says which column it is (the style sheet writes the
// label before the cell).
site_table_cells_with_classes :: proc(body: string, classes: []string, headers: []string = nil) -> string {
	out := strings.builder_make(context.temp_allocator)
	column := 0
	index := 0
	for index < len(body) {
		rest := body[index:]
		if strings.has_prefix(rest, "<tr") && len(rest) > 3 && (rest[3] == '>' || rest[3] == ' ') {
			column = 0
		} else if (strings.has_prefix(rest, "<td") || strings.has_prefix(rest, "<th")) && len(rest) > 3 && (rest[3] == '>' || rest[3] == ' ') {
			class := column < len(classes) ? classes[column] : ""
			label := column > 0 && column < len(headers) ? headers[column] : ""
			column += 1
			if class != "" || label != "" {
				strings.write_string(&out, rest[:3])
				if label != "" {
					strings.write_string(&out, " data-label=\"")
					foundation.html_escape(&out, label)
					strings.write_byte(&out, '"')
				}
				after := rest[3:]
				switch {
				case class == "":
					index += 3
				case strings.has_prefix(after, " class=\""):
					strings.write_string(&out, " class=\"")
					strings.write_string(&out, class)
					strings.write_byte(&out, ' ')
					index += 3 + len(" class=\"")
				case:
					strings.write_string(&out, " class=\"")
					strings.write_string(&out, class)
					strings.write_byte(&out, '"')
					index += 3
				}
				continue
			}
		}
		strings.write_byte(&out, body[index])
		index += 1
	}
	return strings.to_string(out)
}

// site_cell_kind gives the kind of a cell of a table of a document that
// holds only a number or a date ("2026-11-12", "2026-11-12 02:09 UTC"),
// else Any: such a cell is never broken.
site_cell_kind :: proc(text: string) -> Site_Column_Kind {
	trimmed := strings.trim_space(text)
	if trimmed == "" {
		return .Any
	}
	is_number := true
	for character in transmute([]u8)trimmed {
		if !((character >= '0' && character <= '9') || character == '.' || character == ',' || character == '_' || character == ' ' || character == '%') {
			is_number = false
		}
	}
	if is_number && trimmed[0] >= '0' && trimmed[0] <= '9' {
		return .Number
	}
	if len(trimmed) >= 10 && site_is_date(trimmed[:10]) {
		after := trimmed[10:]
		if after == "" || after == " UTC" || (len(after) == 10 && after[0] == ' ' && after[3] == ':' && strings.has_suffix(after, " UTC")) {
			return .Date
		}
	}
	return .Any
}

// site_is_date tells whether a text is a date "yyyy-mm-dd" by its form.
site_is_date :: proc(text: string) -> bool {
	if len(text) != 10 || text[4] != '-' || text[7] != '-' {
		return false
	}
	for character, index in transmute([]u8)text {
		if index != 4 && index != 7 && (character < '0' || character > '9') {
			return false
		}
	}
	return true
}

// site_time writes a date and a time of the form "2026-11-12 02:09 UTC" as
// a time element whose machine form is "2026-11-12T02:09Z"; another text is
// written as it is.
site_time :: proc(b: ^strings.Builder, text: string) {
	if site_cell_kind(text) != .Date || len(text) < 10 {
		foundation.html_escape(b, text)
		return
	}
	machine := text[:10]
	if len(text) == 20 {
		machine = strings.concatenate({text[:10], "T", text[11:16], "Z"}, context.temp_allocator)
	}
	fmt.sbprintf(b, "<time datetime=\"%s\">", machine)
	foundation.html_escape(b, text)
	strings.write_string(b, "</time>")
}

// site_cell writes one cell of inline Markdown.
site_cell :: proc(b: ^strings.Builder, text: string, class: string = "") {
	if class != "" {
		fmt.sbprintf(b, "<td class=\"%s\">", class)
	} else {
		strings.write_string(b, "<td>")
	}
	site_inline(b, text)
	strings.write_string(b, "</td>")
}

// site_source_line names the files that a table is read from, as links to
// the repository at the commit of the build.
site_source_line :: proc(site: ^Site, b: ^strings.Builder, sources: ..string) {
	strings.write_string(b, "<p class=\"source\">Read from ")
	for source, index in sources {
		if index > 0 {
			strings.write_string(b, index == len(sources) - 1 ? " and " : ", ")
		}
		strings.write_string(b, "<a href=\"")
		foundation.html_escape(b, site_repository_file(site, source))
		strings.write_string(b, "\"><code>")
		foundation.html_escape(b, source)
		strings.write_string(b, "</code></a>")
	}
	strings.write_string(b, ".</p>\n")
}

// site_document_title gives the text of the first heading "# " of a file.
site_document_title :: proc(content: string) -> string {
	for line in foundation.lines_of_text(content) {
		if strings.has_prefix(line, "# ") {
			return strings.trim_space(line[2:])
		}
	}
	return ""
}

// site_document_description gives the first sentence of the first
// paragraph of a document that is not its line "Status: ...".
site_document_description :: proc(content: string) -> string {
	for paragraph in site_paragraphs(foundation.lines_of_text(content)) {
		if !strings.has_prefix(paragraph, "Status:") {
			return site_description_cut(site_first_sentence(paragraph))
		}
	}
	return ""
}

// site_readme_documents reads the table of the section "## Documents" of
// README.md: "| `docs/<name>.md` | <what it holds> |".
site_readme_documents :: proc(content: string) -> map[string]string {
	about := make(map[string]string, context.temp_allocator)
	section, _ := site_section_lines(foundation.lines_of_text(content), "## Documents")
	for line in section {
		if !strings.has_prefix(line, "| `docs/") {
			continue
		}
		cells := build.table_row_cells(line)
		if len(cells) >= 2 {
			about[strings.trim(cells[0], "`")] = cells[1]
		}
	}
	return about
}

site_guides_add :: proc(site: ^Site) -> bool {
	readme_text := foundation.read_text_file(SITE_README_FILE) or_return
	about := site_readme_documents(readme_text)
	sources := make([dynamic]string, context.temp_allocator)
	// First the documents in the order of the table of README.md, then the others.
	section, _ := site_section_lines(foundation.lines_of_text(readme_text), "## Documents")
	for line in section {
		cells := build.table_row_cells(line)
		if len(cells) >= 2 && strings.has_prefix(cells[0], "`docs/") {
			path := strings.trim(cells[0], "`")
			if _, found := site.documents[path]; found && !build.glossary_is_file(path) && strings.has_suffix(path, ".md") {
				append(&sources, path)
			}
		}
	}
	others := make([dynamic]string, context.temp_allocator)
	for path in site.documents {
		if !strings.has_prefix(path, "docs/") || build.glossary_is_file(path) || path == checks.CREDITS_FILE {
			continue
		}
		listed := false
		for source in sources {
			listed ||= source == path
		}
		if !listed {
			append(&others, path)
		}
	}
	// The order of a map is not stable: the order of the names is.
	slice.sort(others[:])
	append(&sources, ..others[:])
	for source in sources {
		content := foundation.read_text_file(source) or_return
		title := site_document_title(content)
		if title == "" {
			fmt.eprintfln("modustool: site: %s has no title \"# <title>\"", source)
			return false
		}
		// The docs home shows each guide with one line that says what it holds.
		if about[source] == "" {
			fmt.eprintfln("modustool: site: %s has no row in the table \"## Documents\" of %s: a guide needs its one line of description", source, SITE_README_FILE)
			return false
		}
		append(&site.guides, Site_Guide{source = source, path = site.documents[source], title = title, about = about[source]})
	}
	// The headings of every guide before any guide is written: a guide
	// refers to a heading of a guide that comes after it, and the id of a
	// heading is the one that the renderer gives. This first pass keeps the
	// headings only, and takes back what it recorded.
	not_rendered_count := len(site.not_rendered)
	names_without_card := site.type_names_without_card
	blocks_not_colored, first_block_not_colored := site.code_blocks_not_colored, site.first_code_block_not_colored
	declaration_spans := site.declaration_spans
	site.document_headings_pending = true
	for guide, index in site.guides {
		content := foundation.read_text_file(guide.source) or_return
		heading_renderer := site_renderer_make(site, guide.path, guide.source)
		site_render_markdown(&heading_renderer, content)
		site.guides[index].headings = heading_renderer.headings[:]
		site.guides[index].items = heading_renderer.items[:]
	}
	site.document_headings_pending = false
	for len(site.not_rendered) > not_rendered_count {
		pop(&site.not_rendered)
	}
	site.type_names_without_card = names_without_card
	site.code_blocks_not_colored, site.first_code_block_not_colored = blocks_not_colored, first_block_not_colored
	site.declaration_spans = declaration_spans
	for guide, index in site.guides {
		content := foundation.read_text_file(guide.source) or_return
		renderer := site_renderer_make(site, guide.path, guide.source)
		site_render_markdown(&renderer, content)
		site.guides[index].headings = renderer.headings[:]
		site.guides[index].items = renderer.items[:]
		b := strings.builder_make(context.temp_allocator)
		// The headings of the guide are in the list "On this page" of the frame.
		strings.write_string(&b, "<article class=\"prose\">\n")
		rendered_html := strings.to_string(renderer.builder)
		if guide.source == SITE_LEX_GUIDE_SOURCE {
			if h1_end := strings.index(rendered_html, "</h1>"); h1_end >= 0 {
				split := h1_end + len("</h1>")
				strings.write_string(&b, rendered_html[:split])
				strings.write_byte(&b, '\n')
				strings.write_string(&b, site_lex_agent_section_html(site, guide.path))
				strings.write_string(&b, rendered_html[split:])
			} else {
				strings.write_string(&b, site_lex_agent_section_html(site, guide.path))
				strings.write_string(&b, rendered_html)
			}
		} else {
			strings.write_string(&b, rendered_html)
		}
		strings.write_string(&b, "</article>\n<nav class=\"neighbours\" aria-label=\"Other guides\">\n")
		if index > 0 {
			previous := site.guides[index - 1]
			fmt.sbprintf(&b, "<a rel=\"prev\" href=\"%s\">Previous: ", site_page_link(site, guide.path, previous.path))
			foundation.html_escape(&b, previous.title)
			strings.write_string(&b, "</a>\n")
		}
		if index + 1 < len(site.guides) {
			next := site.guides[index + 1]
			fmt.sbprintf(&b, "<a rel=\"next\" href=\"%s\">Next: ", site_page_link(site, guide.path, next.path))
			foundation.html_escape(&b, next.title)
			strings.write_string(&b, "</a>\n")
		}
		strings.write_string(&b, "</nav>\n")
		description := site_document_description(content)
		if description == "" {
			description = site_description_cut(strings.concatenate({"The guide \"", guide.title, "\" of ", SITE_SYSTEM_NAME, "."}, context.temp_allocator))
		}
		guide_script: string = (renderer.has_guide_console || guide.source == SITE_LEX_GUIDE_SOURCE) ? SITE_GUIDE_CONSOLE_SCRIPT : ""
		site_page_add(site, Site_Page{path = guide.path, title = guide.title, description = description, section = .Guides, crumbs = site_crumbs(.Guides), body = strings.to_string(b), sources = site_sources(guide.source), layout = .Documentation, script = guide_script})
	}

	// The index of the guides.
	guides_page := site_section_page(.Guides)
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "<h1>Guides</h1>\n<p>The documents of the repository: how each part of the system is designed, and why. The tables of what exists are in the <a href=\"%s\">reference</a>.</p>\n<p>A guide states the rules of one part, the reasons for them, and what the code does not do yet. The guides are in their reading order: the first ones give the properties of the system and its architecture, which the others build on. A term in a guide links to its entry in the glossary at its first use on the page; a name of the code links to its row in the reference.</p>\n", site_page_link(site, guides_page, site_section_page(.Reference)))
	guides_table := site_table_start(&b, "Guides", {{"Guide", .Prose}, {"What it holds", .Prose}, {"File", .Name}}, {.None, .None, .File})
	for guide in site.guides {
		fmt.sbprintf(&b, "<tr><td><a href=\"%s\">", site_page_link(site, guides_page, guide.path))
		foundation.html_escape(&b, guide.title)
		strings.write_string(&b, "</a></td>")
		site_cell(&b, guide.about)
		site_cell(&b, strings.concatenate({"`", guide.source, "`"}, context.temp_allocator), "code")
		strings.write_string(&b, "</tr>\n")
	}
	site_table_end(&b, guides_table)
	site_source_line(site, &b, SITE_README_FILE)
	site_page_add(site, Site_Page{path = guides_page, is_index = true, title = "Guides", description = site_description_cut(fmt.tprintf("The %d documents of %s: how each part of the system is designed, and why.", len(site.guides), SITE_SYSTEM_NAME)), section = .Guides, crumbs = site_crumbs(.Docs), body = strings.to_string(b), sources = site_sources(SITE_README_FILE), layout = .Documentation})
	return true
}

// site_crumbs gives the breadcrumbs of a page below a section: the home,
// then each section above it down to the section itself (Home / Docs /
// Guides for a guide).
site_crumbs :: proc(section: Site_Section) -> []Site_Crumb {
	chain := make([dynamic]Site_Section, context.temp_allocator)
	for current := section; current != .Home; current = site_section_parents[current] {
		append(&chain, current)
	}
	crumbs := make([dynamic]Site_Crumb, context.temp_allocator)
	append(&crumbs, Site_Crumb{title = site_section_titles[.Home], path = site_section_page(.Home)})
	for index := len(chain) - 1; index >= 0; index -= 1 {
		append(&crumbs, Site_Crumb{title = site_section_titles[chain[index]], path = site_section_page(chain[index])})
	}
	return crumbs[:]
}

site_sources :: proc(sources: ..string) -> []string {
	list := make([]string, len(sources), context.temp_allocator)
	copy(list, sources)
	return list
}

site_reference_add :: proc(site: ^Site) -> bool {
	entries := make([dynamic]Site_Reference_Entry, context.temp_allocator)

	// The glossary: its index, and the page of each group.
	append(&entries, site_glossary_pages_add(site))

	// The commands of the tool.
	{
		path := site_page_file(SITE_COMMANDS_FOLDER)
		b := strings.builder_make(context.temp_allocator)
		commands := site.commands
		main_text, _ := foundation.read_text_file_quiet(SITE_TOOL_MAIN_FILE)
		main_lines := foundation.lines_of_text(main_text)
		fmt.sbprintf(&b, "<h1>Commands of modustool</h1>\n<p>All the automation of the project is one program of the host, <code>modustool</code>. Run a command with <code>nix develop -c modustool &lt;command&gt;</code>. %d commands.</p>\n", len(commands))
		site_about_paragraph(site, &b, path, foundation.comment_above_declaration(main_text, "COMMANDS ::"), SITE_TOOL_MAIN_FILE, "COMMANDS")
		strings.write_string(&b, "<p>The table names each command; under it, each command has its documentation, the help that <code>modustool help</code> prints, and a link to its line.</p>\n")
		site_source_line(site, &b, SITE_TOOL_MAIN_FILE)
		// The line of each command in the table COMMANDS, and the comment
		// lines just above it: its documentation.
		lines := make([]int, len(commands), context.temp_allocator)
		documentation := make([]string, len(commands), context.temp_allocator)
		for command, number in commands {
			wanted := strings.concatenate({"{name = \"", command.name, "\","}, context.temp_allocator)
			for text, index in main_lines {
				if strings.has_prefix(strings.trim_space(text), wanted) {
					lines[number] = index + 1
					above := index
					for above > 0 && strings.has_prefix(strings.trim_space(main_lines[above - 1]), "//") {
						above -= 1
					}
					comment := ""
					for comment_line in main_lines[above:index] {
						_, comment_text, _ := foundation.markdown_comment_line(comment_line)
						comment = foundation.markdown_comment_add(comment, comment_text)
					}
					documentation[number] = foundation.markdown_comment_end(comment)
					break
				}
			}
		}
		commands_table := site_table_start(&b, "Commands of modustool", {{"Command", .Name}, {"What it does", .Prose}}, {.Command, .None})
		for command, number in commands {
			fmt.sbprintf(&b, "<tr><td class=\"code name\"><a href=\"#tool-command-%s\"><code>", foundation.text_slug(command.name))
			foundation.html_escape(&b, command.name)
			strings.write_string(&b, "</code></a></td>")
			// A summary: the first sentence of the documentation, or the help.
			// The first sentence keeps its code and its links: a name of a
			// document in it stays a reference.
			if documentation[number] != "" {
				site_comment_cell(site, &b, path, site_first_sentence(documentation[number]))
			} else {
				site_cell(&b, command.about)
			}
			strings.write_string(&b, "</tr>\n")
		}
		site_table_end(&b, commands_table)
		strings.write_string(&b, "<h2 id=\"each-command\">Each command</h2>\n")
		for command, number in commands {
			// The help is the line of `modustool help`; the documentation,
			// when the source has one, is the text of the symbol.
			help_html := strings.builder_make(context.temp_allocator)
			// The line is what the tool prints: code, as it is.
			strings.write_string(&help_html, "<code>")
			foundation.html_escape(&help_html, command.about)
			strings.write_string(&help_html, "</code>")
			facts := []Site_Symbol_Fact{{label = "What modustool help prints", kind = .None, html = strings.to_string(help_html)}}
			description := documentation[number] != "" ? documentation[number] : command.about
			site_symbol_write(site, &b, Site_Symbol{id = strings.concatenate({"tool-command-", foundation.text_slug(command.name)}, context.temp_allocator), name = command.name, signature = strings.concatenate({"nix develop -c modustool ", command.name}, context.temp_allocator), description = description, facts = facts, page = path, source = SITE_TOOL_MAIN_FILE, line = lines[number]})
		}
		site_page_add(site, Site_Page{path = path, title = "Commands of modustool", description = site_description_cut(fmt.tprintf("The %d commands of modustool, the one tool of the project: the build, the machine tests, the pictures, the changelog and the site.", len(commands))), section = .Reference, crumbs = site_crumbs(.Reference), body = strings.to_string(b), sources = site_sources(SITE_TOOL_MAIN_FILE), layout = .Documentation})
		append(&entries, Site_Reference_Entry{path = path, title = "Commands of modustool", what = "Each command of the tool of the project, with what it does.", source = SITE_TOOL_MAIN_FILE, count = len(commands), kind = .Command})
	}

	// The measured numbers.
	{
		path := site_page_file(SITE_NUMBERS_FOLDER)
		site_page_add(site, Site_Page{path = path, title = "Measured numbers", description = site_description_cut(fmt.tprintf("%d numbers that the machine tests of %s printed, each quoted whole from its log with its conditions.", len(site.measured), SITE_SYSTEM_NAME)), section = .Reference, crumbs = site_crumbs(.Reference), body = site_numbers_body(site), sources = site_sources("tools/modustool/site/site.odin"), layout = .Documentation})
		append(&entries, Site_Reference_Entry{path = path, title = "Measured numbers", what = "Each number that the machine tests print, with its log and its conditions.", source = checks.MEASURE_RECORD_FILE, count = len(site.measured), kind = .Number})
	}

	// Credits and licences.
	{
		path := site_page_file(SITE_LICENSES_FOLDER)
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, "<h1>Credits and licences</h1>\n<p>One checked source of truth for every work of others that the system ships, reimplements, or draws ideas from, with its licence and upstream funding link. A cell with no source in the repository says \"" + SITE_NOT_RECORDED + "\".</p>\n")
		if credits_text, ok := foundation.read_text_file_quiet(checks.CREDITS_FILE); ok {
			problems := make([dynamic]string, context.temp_allocator)
			credits := checks.credits_parse(credits_text, &problems)
			site_credits_tables(site, &b, credits)
		}
		strings.write_string(&b, "<h2 id=\"system\">What the system holds</h2>\n")
		system_ids, build_ids := site_license_row_ids(site.licenses)
		site_license_table(site, &b, "What the system holds", site.licenses.system_rows, system_ids)
		strings.write_string(&b, "<h2 id=\"build\">Used to build and test, not a part of the system</h2>\n")
		site_license_table(site, &b, "What builds and tests it", site.licenses.build_rows, build_ids)
		site_source_line(site, &b, checks.CREDITS_FILE, resources.REPOSITORY_LICENSE_FILE, checks.FONT_FOLDER, resources.SPLEEN_LICENSE_FILE, SITE_POSY_MANIFEST, SITE_SYSTEM_POINTER_MANIFEST, checks.ODIN_LICENSE_FILE, checks.FIAT_LICENSE_FILE, foundation.CRYPTOGRAPHY_MANIFEST, resources.HALL_OF_FAME_CREDITS_FILE, SITE_FLAKE_FILE, SITE_FLAKE_LOCK_FILE)
		site_page_add(site, Site_Page{path = path, title = "Credits and licences", description = site_description_cut(fmt.tprintf("Credits, licences, reimplemented algorithms, inspirations and upstream funding links for %s.", SITE_SYSTEM_NAME)), section = .Reference, crumbs = site_crumbs(.Reference), body = strings.to_string(b), sources = site_sources(checks.CREDITS_FILE, resources.REPOSITORY_LICENSE_FILE, SITE_FLAKE_FILE), layout = .Documentation})
		append(&entries, Site_Reference_Entry{path = path, title = "Credits and licences", what = "Reused code, reimplemented algorithms, design inspirations, licences and upstream funding links.", source = checks.CREDITS_FILE, count = len(site.licenses.system_rows) + len(site.licenses.build_rows), kind = .Grant})
	}

	// The tables generated from the code, and the pages of the modules.
	site_generated_tables_add(site, &entries)

	// The index of the reference.
	reference_page := site_section_page(.Reference)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "<h1>Reference</h1>\n<p>Tables that the tool generates from the code and the files that define each thing. The guides explain why; these tables say what exists in this build.</p>\n<p>Each table is read again at each build of the site, from the source of the thing: no row is typed for the site, so a table cannot say what the code no longer does. Each row links to its line in the source, at the commit of the build, and its text is the comment of that line. A name in a table links to its own row or card: a type to its card, a grant to its row, a module to its page.</p>\n")
	reference_table := site_table_start(&b, "Reference tables", {{"Table", .Prose}, {"What it holds", .Prose}, {"Generated from", .Name}}, {.None, .None, .File})
	for entry in entries {
		fmt.sbprintf(&b, "<tr><td><a href=\"%s\">", site_page_link(site, reference_page, entry.path))
		foundation.html_escape(&b, entry.title)
		strings.write_string(&b, "</a></td>")
		site_cell(&b, entry.what)
		site_cell(&b, strings.concatenate({"`", entry.source, "`"}, context.temp_allocator), "code")
		strings.write_string(&b, "</tr>\n")
	}
	site_table_end(&b, reference_table)
	// The legend of the kinds of values that the reference shows.
	site_value_legend(&b)
	site_page_add(site, Site_Page{path = reference_page, is_index = true, title = "Reference", description = site_description_cut(fmt.tprintf("The reference of %s: %d tables that the tool generates from the code and the files of the repository.", SITE_SYSTEM_NAME, len(entries))), section = .Reference, crumbs = site_crumbs(.Docs), body = strings.to_string(b), layout = .Documentation})
	// The tree of the documentation lists the reference pages in this order.
	site.reference_entries = entries[:]
	return true
}

// site_numbers_run writes the first paragraphs of the page of the numbers:
// the run of the measure record (its time, its commit, its host), a release
// of the site that is newer than the record, and the numbers that come
// from build/.
site_numbers_run :: proc(site: ^Site, b: ^strings.Builder) {
	from_build := 0
	for number in site.measured {
		from_build += number.source == .Build ? 1 : 0
	}
	if !site.measure_record.present {
		fmt.sbprintf(b, "<p class=\"missing\">The repository holds no measure record (<code>%s</code>): only the logs in <code>%s/</code> of this work tree give numbers.</p>\n", checks.MEASURE_RECORD_FILE, foundation.BUILD_FOLDER)
	} else {
		record := site.measure_record.record
		strings.write_string(b, "<p>The full check of ")
		site_time(b, record.time)
		strings.write_string(b, ", on the tree of ")
		if record.commit != "" {
			fmt.sbprintf(b, "<a href=\"%s/commit/%s\"><code>", checks.REPOSITORY_ADDRESS, record.commit)
			foundation.html_escape(b, site_short_commit(record.commit))
			strings.write_string(b, "</code></a>")
		} else {
			foundation.html_escape(b, site_short_commit(record.commit))
		}
		strings.write_string(b, " ")
		foundation.html_escape(b, site_tree_words(record.tree))
		strings.write_string(b, ", the release ")
		foundation.html_escape(b, record.release)
		strings.write_string(b, ". The host: ")
		foundation.html_escape(b, record.host)
		fmt.sbprintf(b, ". %d checks passed. The record is <code>%s</code>.</p>\n", record.checks_passed, checks.MEASURE_RECORD_FILE)
		if record.release != site.release {
			strings.write_string(b, "<p class=\"missing\">The measure record is of the release ")
			foundation.html_escape(b, record.release)
			strings.write_string(b, ". This site shows the release ")
			foundation.html_escape(b, site.release)
			strings.write_string(b, ": the numbers were measured before this release.</p>\n")
		}
	}
	if from_build > 0 {
		fmt.sbprintf(b, "<p>%d numbers come from the logs in <code>%s/</code> of this work tree, which are newer than the measure record.</p>\n", from_build, foundation.BUILD_FOLDER)
	}
}

// site_numbers_body writes the page of the measured numbers.
site_numbers_body :: proc(site: ^Site) -> string {
	b := strings.builder_make(context.temp_allocator)
	measured_count := 0
	for number in site.measured {
		measured_count += number.found ? 1 : 0
	}
	strings.write_string(&b, "<h1>Measured numbers</h1>\n")
	site_numbers_run(site, &b)
	fmt.sbprintf(&b, "<p>Each row is a line that a process of the system printed in the log of a machine test, quoted whole: the line gives its own conditions. A machine runs under QEMU on the host that ran the test: each number is one run on that host. %d of %d numbers are measured.</p>\n", measured_count, len(site.measured))
	numbers_table := site_table_start(&b, "Measured numbers", site_numbers_columns[:])
	number_ids := make(map[string]bool, context.temp_allocator)
	for number in site.measured {
		// Each row is a link target, and a symbol of "On this page".
		wanted := strings.concatenate({"number-", foundation.text_slug(number.measure.sentence)}, context.temp_allocator)
		id := wanted
		for suffix := 2; (id in number_ids); suffix += 1 {
			id = fmt.tprintf("%s-%d", wanted, suffix)
		}
		number_ids[id] = true
		fmt.sbprintf(&b, "<tr id=\"%s\" data-outline=\"", id)
		site_plain(&b, number.measure.sentence)
		strings.write_string(&b, "\">")
		site_cell(&b, number.measure.sentence)
		if !number.found {
			strings.write_string(&b, "<td class=\"missing\">" + SITE_NOT_MEASURED + "</td><td class=\"missing\">")
			foundation.html_escape(&b, number.missing)
			strings.write_string(&b, "</td><td></td></tr>\n")
			continue
		}
		strings.write_string(&b, "<td class=\"code\"><code>")
		foundation.html_escape(&b, number.text)
		strings.write_string(&b, "</code></td><td><code>")
		foundation.html_escape(&b, number.path)
		fmt.sbprintf(&b, "</code>, line %d", number.line_number)
		if number.matching_lines > 1 {
			which: string = number.measure.choice == .Last ? "last" : "first"
			fmt.sbprintf(&b, " (the %s of %d lines with this text)", which, number.matching_lines)
		}
		strings.write_string(&b, ". ")
		if number.conditions != "" {
			site_inline(&b, number.conditions)
			strings.write_string(&b, ". ")
		}
		site_inline(&b, site_origin_words(number.source, site.measure_record))
		strings.write_string(&b, ".</td><td class=\"code\">")
		site_time(&b, number.written)
		strings.write_string(&b, "</td></tr>\n")
	}
	site_table_end(&b, numbers_table)
	site_measure_history_write(site, &b)
	// How to read each number: the table quotes the line, this section
	// says what the line measures and what it does not say.
	strings.write_string(&b, "<h2 id=\"how-to-read\">How to read each number</h2>\n<p>A number is <strong>one run</strong> on the host of the record, under QEMU: it says what the system did there, not what it does on another machine. No test asserts a number: a test checks that a thing happens, and the number is printed for a reader. Compare two numbers only when the same host and the same build gave them.</p>\n")
	for number in site.measured {
		if number.measure.reading == "" {
			continue
		}
		fmt.sbprintf(&b, "<section class=\"symbol\">\n<h3 id=\"reading-%s\">", foundation.text_slug(number.measure.sentence))
		site_inline(&b, number.measure.sentence)
		strings.write_string(&b, "</h3>\n<p>")
		site_inline(&b, number.measure.reading)
		strings.write_string(&b, "</p>\n</section>\n")
	}
	fmt.sbprintf(&b, "<p class=\"source\">The lines come from the measure record <code>%s</code>, which <code>modustool screenshots</code> writes after a full check that passed, or from the logs in <code>%s/</code> that a later <code>modustool test</code> or <code>modustool measure</code> wrote; the list of the numbers is <code>measure_entries</code> in ", checks.MEASURE_RECORD_FILE, foundation.BUILD_FOLDER)
	strings.write_string(&b, "<a href=\"")
	foundation.html_escape(&b, site_repository_file(site, "tools/modustool/site/site.odin"))
	strings.write_string(&b, "\"><code>tools/modustool/site/site.odin</code></a>.</p>\n")
	return strings.to_string(b)
}

// site_license_row_ids gives the id of each row of the two tables of
// licenses: "license-" and the slug of what the row is, with "-2", "-3"
// for a slug that an earlier row has. The page and the search index take
// the ids from here.
site_license_row_ids :: proc(licenses: Site_Licenses) -> (system_ids: []string, build_ids: []string) {
	taken := make(map[string]bool, context.temp_allocator)
	ids_of :: proc(rows: []Site_License_Row, used: ^map[string]bool) -> []string {
		ids := make([]string, len(rows), context.temp_allocator)
		for row, index in rows {
			wanted := strings.concatenate({"license-", foundation.text_slug(row.what)}, context.temp_allocator)
			id := wanted
			for number := 2; (id in used^); number += 1 {
				id = fmt.tprintf("%s-%d", wanted, number)
			}
			used^[id] = true
			ids[index] = id
		}
		return ids
	}
	return ids_of(licenses.system_rows, &taken), ids_of(licenses.build_rows, &taken)
}

// site_license_table writes the rows of one table of licenses.
site_license_table :: proc(site: ^Site, b: ^strings.Builder, name: string, rows: []Site_License_Row, ids: []string) {
	licenses_table := site_table_start(b, name, {{"What", .Prose}, {"Where", .Name}, {"License", .Short}, {"Author or origin", .Prose}, {"Version or pin", .Short}, {"In the boot image", .Short}}, {.None, .File, .None, .None, .Version, .None})
	for row, index in rows {
		fmt.sbprintf(b, "<tr id=\"%s\" data-outline=\"", ids[index])
		site_plain(b, row.what)
		strings.write_string(b, "\">")
		site_cell(b, row.what)
		if row.place != "" {
			strings.write_string(b, "<td class=\"code name\"><a href=\"")
			foundation.html_escape(b, site_repository_file(site, row.place))
			strings.write_string(b, "\"><code>")
			foundation.html_escape(b, row.place)
			strings.write_string(b, "</code></a></td>")
		} else {
			strings.write_string(b, "<td></td>")
		}
		site_cell(b, row.license, row.license == SITE_NOT_RECORDED ? "missing" : "code")
		strings.write_string(b, "<td>")
		foundation.html_escape(b, row.author)
		if row.author_address != "" {
			strings.write_string(b, " <a href=\"")
			foundation.html_escape(b, row.author_address)
			strings.write_string(b, "\">")
			foundation.html_escape(b, row.author_address)
			strings.write_string(b, "</a>")
		}
		strings.write_string(b, "</td>")
		site_cell(b, row.version, row.version == SITE_NOT_RECORDED ? "missing" : "code")
		site_cell(b, row.in_boot_image, row.in_boot_image == SITE_NOT_RECORDED ? "missing" : "")
		strings.write_string(b, "</tr>\n")
	}
	site_table_end(b, licenses_table)
}

site_credits_place_cell :: proc(site: ^Site, b: ^strings.Builder, place: string) {
	if !strings.contains_rune(place, ':') {
		strings.write_string(b, "<td class=\"code name\"><a href=\"")
		foundation.html_escape(b, site_repository_file(site, place))
		strings.write_string(b, "\"><code>")
		foundation.html_escape(b, place)
		strings.write_string(b, "</code></a></td>")
	} else {
		strings.write_string(b, "<td class=\"code name\"><code>")
		foundation.html_escape(b, place)
		strings.write_string(b, "</code></td>")
	}
}

site_credits_link_cell :: proc(b: ^strings.Builder, value: string) {
	if strings.has_prefix(value, "https://") || strings.has_prefix(value, "http://") {
		strings.write_string(b, "<td><a href=\"")
		foundation.html_escape(b, value)
		strings.write_string(b, "\">")
		foundation.html_escape(b, value)
		strings.write_string(b, "</a></td>")
	} else {
		site_cell(b, value)
	}
}

// site_credits_tables writes the four tables of docs/CREDITS.md onto the
// "Credits and licences" page.
site_credits_tables :: proc(site: ^Site, b: ^strings.Builder, credits: checks.Credits_Document) {
	strings.write_string(b, "<h2 id=\"reused-code\">Reused code</h2>\n")
	reused_table := site_table_start(b, "Reused code", {{"Work", .Prose}, {"Place", .Name}, {"Upstream", .Short}, {"Authors", .Prose}, {"License", .Short}, {"License file", .Name}, {"Funding", .Short}}, {.None, .File, .None, .None, .None, .File, .None})
	for row in credits.reused {
		strings.write_string(b, "<tr>")
		site_cell(b, row.work)
		site_credits_place_cell(site, b, row.place)
		site_cell(b, row.upstream)
		site_cell(b, row.authors)
		site_cell(b, row.license, "code")
		site_credits_place_cell(site, b, row.license_file)
		site_credits_link_cell(b, row.funding)
		strings.write_string(b, "</tr>\n")
	}
	site_table_end(b, reused_table)

	strings.write_string(b, "<h2 id=\"build-inputs\">Build inputs</h2>\n")
	inputs_table := site_table_start(b, "Build inputs", {{"Input", .Name}, {"Upstream", .Short}, {"License", .Short}, {"Funding", .Short}}, {.None, .None, .None, .None})
	for row in credits.build_inputs {
		strings.write_string(b, "<tr>")
		site_cell(b, row.input, "code")
		site_cell(b, row.upstream)
		site_cell(b, row.license, "code")
		site_credits_link_cell(b, row.funding)
		strings.write_string(b, "</tr>\n")
	}
	site_table_end(b, inputs_table)

	strings.write_string(b, "<h2 id=\"reimplemented-algorithms\">Reimplemented algorithms</h2>\n")
	algo_table := site_table_start(b, "Reimplemented algorithms", {{"Algorithm", .Prose}, {"Authors", .Prose}, {"Upstream", .Short}, {"Reference license", .Short}, {"Place", .Name}, {"Funding", .Short}}, {.None, .None, .None, .None, .File, .None})
	for row in credits.algorithms {
		strings.write_string(b, "<tr>")
		site_cell(b, row.algorithm)
		site_cell(b, row.authors)
		site_cell(b, row.upstream)
		site_cell(b, row.reference_license, "code")
		site_credits_place_cell(site, b, row.place)
		site_credits_link_cell(b, row.funding)
		strings.write_string(b, "</tr>\n")
	}
	site_table_end(b, algo_table)

	strings.write_string(b, "<h2 id=\"inspirations\">Inspirations</h2>\n")
	insp_table := site_table_start(b, "Inspirations", {{"System or idea", .Short}, {"Authors", .Prose}, {"Took and left", .Prose}, {"Link", .Short}, {"Funding", .Short}}, {.None, .None, .None, .None, .None})
	for row in credits.inspirations {
		strings.write_string(b, "<tr>")
		site_cell(b, row.system)
		site_cell(b, row.authors)
		site_cell(b, row.took_and_left)
		site_credits_link_cell(b, row.link)
		site_credits_link_cell(b, row.funding)
		strings.write_string(b, "</tr>\n")
	}
	site_table_end(b, insp_table)
}

site_releases_add :: proc(site: ^Site) {
	path := site_section_page(.Releases)
	b := strings.builder_make(context.temp_allocator)
	types := checks.CHANGE_TYPES
	releases := site.changelog.releases
	oldest := checks.release_number_text(releases[len(releases) - 1].number)
	strings.write_string(&b, "<h1>Releases</h1>\n")
	site_subscribe_menu_html(&b, path, SITE_RELEASES_FEED)
	fmt.sbprintf(&b, "<p>Every release of the system, newest first: %d releases, from %s to %s. The merge of step N on <code>master</code> is the release 0.N.0.</p>\n<p>A release lists its changes by type, in the form of Keep a Changelog: Added, Changed, Deprecated, Removed, Fixed, Security. Each change is written once, in the commit that made it, as one fragment; <code>modustool changelog release</code> gathers the fragments into the release. Under a release, a line links to each news entry that names it: the news tell in prose what a reader can now see, and this page lists each change.</p>\n", len(releases), oldest, site.release)
	site_source_line(site, &b, checks.CHANGELOG_FILE)
	// This page lists the work that is done; the planned work has its page.
	site_roadmap_link_line(site, &b, path)
	// The files of the newest release, and how to verify them.
	site_download_write(site, &b, path)
	for changelog_release in releases {
		number := checks.release_number_text(changelog_release.number)
		fmt.sbprintf(&b, "<section class=\"release\">\n<h2 id=\"%s\">%s <time class=\"date\" datetime=\"%s\">%s</time></h2>\n", site_release_id(number), number, checks.release_moment_attribute(changelog_release), checks.release_moment_shown(changelog_release))
		site_news_of_release(site, &b, path, number)
		type_index := -1
		// Each change has an id: the band of the newest release of the
		// home links to a change by its place in its release.
		for entry, entry_index in changelog_release.entries {
			if entry.type_index != type_index {
				if type_index >= 0 {
					strings.write_string(&b, "</ul>\n")
				}
				type_index = entry.type_index
				fmt.sbprintf(&b, "<h3>%s</h3>\n<ul>\n", types[type_index])
			}
			fmt.sbprintf(&b, "<li id=\"%s\">", site_change_id(number, entry_index + 1))
			site_inline(&b, checks.entry_joined(entry.lines))
			strings.write_string(&b, "</li>\n")
		}
		if type_index >= 0 {
			strings.write_string(&b, "</ul>\n")
		}
		strings.write_string(&b, "</section>\n")
	}
	site_page_add(site, Site_Page{path = path, title = "Releases", description = site_description_cut(fmt.tprintf("Every release of %s, newest first: %d releases, from %s to %s, with what each one brings.", SITE_SYSTEM_NAME, len(releases), oldest, site.release)), section = .Releases, crumbs = site_crumbs(.Home), body = strings.to_string(b), sources = site_sources(checks.CHANGELOG_FILE)})
}

// One stage of the start of the machine, as the kernel logs it:
// "kernel: boot: <who>: <what>: <microseconds> us".
Site_Boot_Stage :: struct {
	who:          string,
	what:         string,
	microseconds: int,
}

// site_boot_stages reads the stages of the start from the log of the main
// machine test. The form: lines "kernel: boot: <who>: <what>: <n> us", or
// "kernel: boot: firmware: <n> us" for the firmware.
site_boot_stages :: proc(content: string) -> []Site_Boot_Stage {
	stages := make([dynamic]Site_Boot_Stage, context.temp_allocator)
	for line in foundation.lines_of_text(content) {
		if !strings.has_prefix(line, checks.BOOT_STAGE_PREFIX) || !strings.has_suffix(line, " us") {
			continue
		}
		rest := line[len(checks.BOOT_STAGE_PREFIX):len(line) - len(" us")]
		last := strings.last_index(rest, ": ")
		if last < 0 {
			continue
		}
		value := foundation.decimal_digits_value(rest[last + 2:])
		if value < 0 {
			continue
		}
		stage := Site_Boot_Stage{microseconds = value}
		head := rest[:last]
		if first := strings.index(head, ": "); first >= 0 {
			stage.who = head[:first]
			stage.what = head[first + 2:]
		} else {
			stage.who = head
		}
		append(&stages, stage)
	}
	return stages[:]
}

// site_who_class gives the class of the color of the concept of a stage:
// the colors of the boot display.
site_who_class :: proc(who: string) -> string {
	switch who {
	case "firmware":
		return "accent-firmware"
	case "boot program":
		return "accent-boot"
	}
	return "accent-kernel"
}

// site_home_head writes the head of the home: the heron alone as a picture,
// the name as the title, in the font of the name of the mark, the tagline
// (one line: the first sentence of the lead of README.md) and the links to
// the sections. The rest of the lead is not in the head.
site_home_head :: proc(site: ^Site, b: ^strings.Builder) {
	// The still picture of the home, as the table of the uses of the mark
	// gives it: the smooth variant, at its own size.
	home_picture, _ := resources.mark_use_picture(resources.SITE_MARK_HOME)
	width, height := resources.mark_picture_size(home_picture)
	// The box of the heron: the script of the mark makes it a control that
	// plays an animation. With no script it is the box of a picture.
	strings.write_string(b, "<header class=\"home-head\">\n<div class=\"" + SITE_MARK_BOX_CLASS + "\"><picture>")
	fmt.sbprintf(b, "<source media=\"(prefers-color-scheme: light)\" srcset=\"%s/%s\">", resources.SITE_PICTURE_FOLDER, resources.SITE_MARK_HOME_LIGHT)
	fmt.sbprintf(b, "<img class=\"mark\" src=\"%s/%s\" width=\"%d\" height=\"%d\" alt=\"", resources.SITE_PICTURE_FOLDER, resources.SITE_MARK_HOME, width, height)
	site_plain(b, site_heron_description(site.readme.mark_description))
	strings.write_string(b, "\"></picture></div>\n<div>\n<h1>" + SITE_MARK_NAME_HTML + "</h1>\n<p class=\"lead\">")
	site_inline(b, site.readme.tagline)
	strings.write_string(b, "</p>\n")
	// Primary actions: Try, Download v<release> (direct image when published,
	// else #download), and Docs. Keeping at most three primary buttons avoids
	// an overflowing horizontal ribbon on the hero.
	home := site_section_page(.Home)
	strings.write_string(b, "<ul class=\"doors home-actions\">\n")
	if site_page_exists(site, site_section_page(.Try)) {
		fmt.sbprintf(b, "<li><a class=\"door-primary\" href=\"%s\">Try in browser</a></li>\n", site_page_link(site, home, site_section_page(.Try)))
	}
	if site.release != "" {
		if site.release_public_key != "" {
			tag := strings.concatenate({"v", site.release}, context.temp_allocator)
			image_name := build.release_image_file_name(site.release)
			fmt.sbprintf(b, "<li><a class=\"door-download\" href=\"%s/releases/download/%s/%s\">Download v%s</a></li>\n", checks.REPOSITORY_ADDRESS, tag, image_name, site.release)
		} else {
			fmt.sbprintf(b, "<li><a class=\"door-download\" href=\"#download\">Download v%s</a></li>\n", site.release)
		}
	}
	if site_page_exists(site, site_section_page(.Docs)) {
		fmt.sbprintf(b, "<li><a href=\"%s\">Docs</a></li>\n", site_page_link(site, home, site_section_page(.Docs)))
	}
	strings.write_string(b, "</ul>\n")
	// Secondary sections in one quiet inline navigation row below the actions.
	strings.write_string(b, "<nav class=\"home-secondary\" aria-label=\"More sections\">\n<ul>\n")
	for section in Site_Section {
		if section == .Try || section == .Docs || !site_section_under_home(section) || !site_page_exists(site, site_section_page(section)) {
			continue
		}
		fmt.sbprintf(b, "<li><a href=\"%s\">%s</a></li>\n", site_page_link(site, home, site_section_page(section)), site_section_titles[section])
	}
	if site.release != "" && site.release_public_key != "" {
		strings.write_string(b, "<li><a href=\"#download\">Verify</a></li>\n")
	}
	fmt.sbprintf(b, "<li><a href=\"%s\">Repository</a></li>\n", checks.REPOSITORY_ADDRESS)
	strings.write_string(b, "</ul>\n</nav>\n</div>\n</header>\n")
}

// site_home_explanation writes the rest of the lead of README.md, after the
// tagline, as a short section of its own: lower than the head, so that the
// first screen of a phone holds the mark, the name, the tagline and the
// links only.
site_home_explanation :: proc(site: ^Site, b: ^strings.Builder) {
	if site.readme.explanation == "" {
		return
	}
	strings.write_string(b, "<section aria-labelledby=\"about\">\n<h2 id=\"about\">What it is</h2>\n<p>")
	site_inline(b, site.readme.explanation)
	strings.write_string(b, "</p>\n</section>\n")
}

site_home_add :: proc(site: ^Site) {
	home := site_section_page(.Home)
	b := strings.builder_make(context.temp_allocator)
	site_home_head(site, &b)

	// What runs: the newest news, the start, the tiles of the boot image and
	// the numbers. Each part comes from a file or a log; the home adds no
	// sentence of its own about the state of the system. The explanation of
	// the lead comes after the news.
	site_news_home(site, &b)
	site_home_explanation(site, &b)

	// The path from power to the first process: the stages that the
	// kernel logged, on a line of time.
	site_boot_timeline_write(site, &b, home)

	// The modules of the boot image, as tiles: each a link to its page.
	site_tiles_write(site, &b, home)

	// The measures that are a chart: bars of one unit. A measure that is
	// not a chart is a row of the page of the measured numbers.
	site_measure_charts_write(site, &b, home)

	// The pictures of the machine: a few of the table of the gallery, one
	// in view, and the link to the gallery, which shows them all.
	site_carousel_write(site, &b, home)

	// The newest release, and the line of the roadmap.
	site_release_band_write(site, &b, home)
	// The files of the newest release, and how to verify them.
	site_download_write(site, &b, home)
	site_page_add(site, Site_Page{path = home, is_index = true, title = SITE_SYSTEM_NAME, description = site_description_cut(site.readme.lead), section = .Home, body = strings.to_string(b), sources = site_sources(SITE_README_FILE, checks.CHANGELOG_FILE, SITE_GALLERY_SOURCE_FILE), script = SITE_CAROUSEL_SCRIPT})
}
