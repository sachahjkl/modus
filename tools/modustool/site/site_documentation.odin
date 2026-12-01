// The layout of a documentation page (docs/SITE.md, "The two layouts"): the
// tree of the documentation at the left, the text in the middle, and the
// list "On this page" at the right. Also the documented symbols of the
// reference pages, the versions of the files that change between builds,
// and the check of the layout of a page.
package site

import "modus:contract/value_kinds"
import "core:fmt"
import "core:strings"
import "modus:contract/blake3"
import "modustool:foundation"

// The starts of the tree and of the list "On this page": the check of a
// page counts them, so each one is written by this file only.
SITE_TREE_OPEN :: "<nav class=\"tree\" aria-label=\"Documentation\">"
SITE_OUTLINE_OPEN :: "<details class=\"outline\">"
SITE_OUTLINE_LIST_OPEN :: "<nav class=\"outline-list\" aria-label=\"On this page\">"
// The start of each list of a navigation tree that is under an item of
// another list: the style sheet draws the tree lines of its items
// (docs/SITE.md, "The tree lines"). The check of a page refuses a nested
// list of a navigation with no such class, so a new tree cannot forget
// its lines.
SITE_TREE_LINES_CLASS :: "tree-lines"
SITE_TREE_LINES_LIST_OPEN :: "<ul class=\"" + SITE_TREE_LINES_CLASS + "\">"

// The files of the site whose bytes change between builds. A proxy keeps a
// file for hours, so each link to one of them carries a version of its
// bytes: the same bytes give the same address, new bytes a new address.
SITE_VERSIONED_FILES :: [?]string{SITE_STYLE_SHEET, SITE_SEARCH_SCRIPT, SITE_MARK_ANIMATION_SCRIPT, SITE_MODULE_GRAPH_SCRIPT, SITE_GLOSSARY_SCRIPT, SITE_CAROUSEL_SCRIPT, SITE_GUIDE_CONSOLE_SCRIPT, SITE_SEARCH_INDEX}
// The bytes of the hash in a version: 8 bytes, 16 hexadecimal digits.
SITE_VERSION_BYTES :: 8

// The two layouts of a page. The writer of a page states its layout.
Site_Layout :: enum {
	Presentation, // The home, the news, the releases: one centred column.
	Documentation, // A guide, a reference page, a module page, the status and their index pages: the tree, the text, "On this page".
}

// The groups of the modules, in the tree and on the index of the modules.
Site_Module_Group :: enum {
	Kernel,
	Entry,
	Module,
}

site_module_group_titles := [Site_Module_Group]string {
	.Kernel  = "Kernel",
	.Entry   = "Modules with an entry",
	.Module  = "Modules with no entry",
}

site_module_group_ids := [Site_Module_Group]string {
	.Kernel  = "kernel",
	.Entry   = "entry",
	.Module  = "modules",
}

// site_module_group gives the group of a module: a kernel runs in kernel
// mode, a module with an entry is a module description of the form Process, each
// other one is a module.
site_module_group :: proc(item: Site_Module) -> Site_Module_Group {
	if item.build.form == .Kernel {
		return .Kernel
	}
	if item.kind == "entry" {
		return .Entry
	}
	return .Module
}

// site_bytes_version gives the version of the bytes of a file: the first
// bytes of their BLAKE3 hash, in hexadecimal.
site_bytes_version :: proc(data: []u8) -> string {
	hash := blake3.hash(data)
	builder := strings.builder_make(context.temp_allocator)
	for index in 0 ..< SITE_VERSION_BYTES {
		fmt.sbprintf(&builder, "%02x", hash[index])
	}
	return strings.to_string(builder)
}

// site_file_link gives the link from a page to a file of the site that is
// not a page, with the version of its bytes when it is a versioned file.
// The check of the links ignores the query.
site_file_link :: proc(site: ^Site, from_page, file: string) -> string {
	link := site_relative(from_page, file)
	if version, found := site.file_versions[file]; found {
		return strings.concatenate({link, "?v=", version}, context.temp_allocator)
	}
	return link
}

// site_tree_link writes one link of the tree, marked when it names the
// page that holds the tree.
site_tree_link :: proc(site: ^Site, b: ^strings.Builder, from_page, target, title: string, is_code: bool) {
	strings.write_string(b, "<a href=\"")
	strings.write_string(b, site_page_link(site, from_page, target))
	strings.write_byte(b, '"')
	if from_page == target {
		strings.write_string(b, " aria-current=\"page\"")
	}
	strings.write_byte(b, '>')
	if is_code {
		strings.write_string(b, "<code>")
		foundation.html_escape(b, title)
		strings.write_string(b, "</code>")
	} else {
		site_plain(b, title)
	}
	strings.write_string(b, "</a>")
}

// site_tree_html writes the tree of a documentation page. The guides and
// the reference are two bodies of text that a reader uses apart, so each has
// its own tree: a guide shows the guides in their reading order; a page of
// the reference, of a module or of the status shows the reference pages,
// every module under the heading of its group, and the status. The tree is
// whole: nothing is folded, so a reader sees every page of the part at once.
// Each tree starts with a link to the home of the docs. Each list under an
// item is a list of tree lines.
site_tree_html :: proc(site: ^Site, page: Site_Page) -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, SITE_TREE_OPEN)
	strings.write_string(&b, "\n<ul class=\"tree-sections\">\n")
	// The way back to the home of the docs, at the top of each tree: the
	// guides and the reference are its two parts.
	docs_page := site_section_page(.Docs)
	if site_page_exists(site, docs_page) {
		strings.write_string(&b, "<li>")
		site_tree_link(site, &b, page.path, docs_page, site_section_titles[.Docs], false)
		strings.write_string(&b, "</li>\n")
	}

	guides_page := site_section_page(.Guides)
	if page.section == .Guides {
		if !site_page_exists(site, guides_page) {
			strings.write_string(&b, "</ul>\n</nav>\n")
			return strings.to_string(b)
		}
		strings.write_string(&b, "<li>")
		site_tree_link(site, &b, page.path, guides_page, site_section_titles[.Guides], false)
		strings.write_string(&b, "\n" + SITE_TREE_LINES_LIST_OPEN + "\n")
		for guide in site.guides {
			strings.write_string(&b, "<li>")
			site_tree_link(site, &b, page.path, guide.path, guide.title, false)
			strings.write_string(&b, "</li>\n")
		}
		strings.write_string(&b, "</ul>\n</li>\n</ul>\n</nav>\n")
		return strings.to_string(b)
	}

	modules_page := site_page_file(SITE_MODULES_FOLDER)
	reference_page := site_section_page(.Reference)
	if site_page_exists(site, reference_page) {
		strings.write_string(&b, "<li>")
		site_tree_link(site, &b, page.path, reference_page, site_section_titles[.Reference], false)
		strings.write_string(&b, "\n" + SITE_TREE_LINES_LIST_OPEN + "\n")
		for entry in site.reference_entries {
			if entry.path == modules_page {
				continue // The modules have their own part of the tree.
			}
			strings.write_string(&b, "<li>")
			site_tree_link(site, &b, page.path, entry.path, entry.title, false)
			// The glossary is one page for each group: the groups are
			// under it, each with the count of its terms.
			if entry.path == site_page_file(SITE_GLOSSARY_FOLDER) && len(site.glossary.groups) > 0 {
				strings.write_string(&b, "\n" + SITE_TREE_LINES_LIST_OPEN + "\n")
				for group in site.glossary.groups {
					group_page := site_glossary_group_page(group.id)
					if !site_page_exists(site, group_page) {
						continue
					}
					fmt.sbprintf(&b, "<li><a href=\"%s\"", site_page_link(site, page.path, group_page))
					if page.path == group_page {
						strings.write_string(&b, " aria-current=\"page\"")
					}
					strings.write_byte(&b, '>')
					foundation.html_escape(&b, group.name)
					fmt.sbprintf(&b, " <span class=\"tree-count\">%d</span></a></li>\n", len(group.terms))
				}
				strings.write_string(&b, "</ul>\n")
			}
			strings.write_string(&b, "</li>\n")
		}
		strings.write_string(&b, "</ul>\n</li>\n")
	}

	if len(site.reference.modules) > 0 && site_page_exists(site, modules_page) {
		strings.write_string(&b, "<li>")
		site_tree_link(site, &b, page.path, modules_page, "Modules", false)
		strings.write_string(&b, "\n" + SITE_TREE_LINES_LIST_OPEN + "\n")
		for group in Site_Module_Group {
			count := 0
			for item in site.reference.modules {
				if site_module_group(item) == group {
					count += 1
				}
			}
			if count == 0 {
				continue
			}
			fmt.sbprintf(&b, "<li><span class=\"tree-group\">%s <span class=\"tree-count\">%d</span></span>\n%s\n", site_module_group_titles[group], count, SITE_TREE_LINES_LIST_OPEN)
			for item in site.reference.modules {
				if site_module_group(item) != group {
					continue
				}
				strings.write_string(&b, "<li>")
				site_tree_link(site, &b, page.path, item.page, item.build.name, true)
				strings.write_string(&b, "</li>\n")
			}
			strings.write_string(&b, "</ul>\n</li>\n")
		}
		strings.write_string(&b, "</ul>\n</li>\n")
	}

	status_page := site_section_page(.Status)
	if site_page_exists(site, status_page) {
		strings.write_string(&b, "<li>")
		site_tree_link(site, &b, page.path, status_page, site_section_titles[.Status], false)
		strings.write_string(&b, "</li>\n")
	}
	strings.write_string(&b, "</ul>\n</nav>\n")
	return strings.to_string(b)
}

// One entry of the list "On this page".
Site_Outline_Entry :: struct {
	id:    string,
	text:  string, // HTML: the escaped text, with no tag.
	level: int, // 2 or 3 for a heading; 0 for a symbol.
}

// site_tag_attribute gives the value of an attribute of one tag, as the
// pages write it (` name="value"`), or "".
site_tag_attribute :: proc(tag, name: string) -> string {
	key := strings.concatenate({" ", name, "=\""}, context.temp_allocator)
	start := strings.index(tag, key)
	if start < 0 {
		return ""
	}
	rest := tag[start + len(key):]
	end := strings.index_byte(rest, '"')
	if end < 0 {
		return ""
	}
	return rest[:end]
}

// site_tags_removed gives an HTML text with no tag. The text of a page is
// escaped, so each "<" and ">" is a part of a tag.
site_tags_removed :: proc(html: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	inside := false
	for index in 0 ..< len(html) {
		character := html[index]
		switch {
		case character == '<':
			inside = true
		case character == '>':
			inside = false
		case !inside:
			strings.write_byte(&b, character)
		}
	}
	return strings.to_string(b)
}

// site_outline_entries reads the list "On this page" from the content of a
// page, in its order: each heading h2 and h3 with an id, and each element
// with an id and a data-outline attribute, a symbol: a documented operation,
// command or export, or a row of a reference table. The writer of a page
// states its symbols with that attribute; nothing is guessed.
site_outline_entries :: proc(body: string) -> []Site_Outline_Entry {
	entries := make([dynamic]Site_Outline_Entry, context.temp_allocator)
	position := 0
	for position < len(body) {
		start := strings.index_byte(body[position:], '<')
		if start < 0 {
			break
		}
		start += position
		end := strings.index_byte(body[start:], '>')
		if end < 0 {
			break
		}
		end += start
		tag := body[start:end + 1]
		position = end + 1
		id := site_tag_attribute(tag, "id")
		if id == "" {
			continue
		}
		if symbol := site_tag_attribute(tag, "data-outline"); symbol != "" {
			append(&entries, Site_Outline_Entry{id = id, text = symbol, level = 0})
			continue
		}
		level := 0
		if len(tag) > 3 && tag[0] == '<' && tag[1] == 'h' && (tag[2] == '2' || tag[2] == '3') && (tag[3] == ' ' || tag[3] == '>') {
			level = int(tag[2] - '0')
		}
		if level == 0 {
			continue
		}
		closing: string = level == 2 ? "</h2>" : "</h3>"
		closing_index := strings.index(body[position:], closing)
		if closing_index < 0 {
			continue
		}
		text := strings.trim_space(site_tags_removed(body[position:position + closing_index]))
		append(&entries, Site_Outline_Entry{id = id, text = text, level = level})
	}
	return entries[:]
}

// site_outline_html writes the list "On this page": the top of the text,
// then the headings and the symbols of the page. It is a tree of two
// levels: the title of the page and each heading of level 2 are the items
// of its first list; a heading of level 3 or a symbol is a branch of the
// item before it, in a list of tree lines, so a symbol with no heading of
// level 2 before it is a branch of the title. It is a details element:
// beside the text on a wide screen, where the style sheet and the script
// show it open, and closed above the text on a narrower screen. With no
// script it is a list of links that its summary opens.
site_outline_html :: proc(page: Site_Page) -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, SITE_OUTLINE_OPEN)
	strings.write_string(&b, "\n<summary>On this page</summary>\n")
	strings.write_string(&b, SITE_OUTLINE_LIST_OPEN)
	strings.write_string(&b, "\n<ul>\n<li class=\"outline-top\"><a href=\"#content\" aria-current=\"location\">")
	site_plain(&b, page.title)
	strings.write_string(&b, "</a>")
	// An item of the first list stays open until the next one, so that
	// its branches are inside it.
	branches_are_open := false
	for entry in site_outline_entries(page.body) {
		class: string
		switch entry.level {
		case 2:
			class = "outline-level-2"
		case 3:
			class = "outline-level-3"
		case:
			class = "outline-symbol"
		}
		is_branch := entry.level != 2
		if is_branch && !branches_are_open {
			strings.write_string(&b, "\n" + SITE_TREE_LINES_LIST_OPEN + "\n")
			branches_are_open = true
		}
		if !is_branch {
			if branches_are_open {
				strings.write_string(&b, "</ul>\n")
				branches_are_open = false
			}
			strings.write_string(&b, "</li>\n")
		}
		fmt.sbprintf(&b, "<li class=\"%s\"><a href=\"#%s\">", class, entry.id)
		if entry.level == 0 {
			strings.write_string(&b, "<code>")
			strings.write_string(&b, entry.text)
			strings.write_string(&b, "</code>")
		} else {
			strings.write_string(&b, entry.text)
		}
		strings.write_string(&b, "</a>")
		if is_branch {
			strings.write_string(&b, "</li>\n")
		}
	}
	if branches_are_open {
		strings.write_string(&b, "</ul>\n")
	}
	strings.write_string(&b, "</li>\n</ul>\n</nav>\n</details>\n")
	return strings.to_string(b)
}

// site_tag_is tells whether a tag, from its "<" to its ">", opens the
// element of a name: "<li>" and "<li class=...>" open "li"; "<link ...>"
// and "</li>" do not.
site_tag_is :: proc(tag, name: string) -> bool {
	if len(tag) < len(name) + 2 || tag[0] != '<' || tag[1:1 + len(name)] != name {
		return false
	}
	after := tag[1 + len(name)]
	return after == ' ' || after == '>' || after == '\n'
}

// site_tree_lines_problem gives the fault of the navigation trees of a
// written page, or "": each list that is under an item of a list, inside a
// nav element, is a list of tree lines. So every tree of navigation of the
// site shows its levels by the same lines, and a new one cannot show them
// by its indentation alone.
site_tree_lines_problem :: proc(html: string) -> string {
	navigations_open := 0
	items_open := 0 // The items that are open inside a nav element.
	position := 0
	for position < len(html) {
		start := strings.index_byte(html[position:], '<')
		if start < 0 {
			break
		}
		start += position
		end := strings.index_byte(html[start:], '>')
		if end < 0 {
			break
		}
		end += start
		tag := html[start:end + 1]
		position = end + 1
		switch {
		case site_tag_is(tag, "nav"):
			navigations_open += 1
		case tag == "</nav>":
			navigations_open = max(navigations_open - 1, 0)
			if navigations_open == 0 {
				items_open = 0
			}
		case navigations_open == 0:
		case site_tag_is(tag, "li"):
			items_open += 1
		case tag == "</li>":
			items_open = max(items_open - 1, 0)
		case site_tag_is(tag, "ul"), site_tag_is(tag, "ol"):
			if items_open == 0 {
				continue
			}
			has_class := false
			for class in strings.fields(site_tag_attribute(tag, "class"), context.temp_allocator) {
				if class == SITE_TREE_LINES_CLASS {
					has_class = true
				}
			}
			if !has_class {
				return fmt.tprintf("a list under an item of a navigation has no class \"%s\": %s", SITE_TREE_LINES_CLASS, tag)
			}
		}
	}
	return ""
}

// site_layout_problem gives the fault of the layout of a written page, or
// "": a documentation page has one tree and one list "On this page", and
// each link of the list names an id of the page; a presentation page has
// neither.
site_layout_problem :: proc(page: Site_Page, html: string, page_ids: map[string]bool) -> string {
	trees := strings.count(html, SITE_TREE_OPEN)
	outlines := strings.count(html, SITE_OUTLINE_OPEN)
	if page.layout == .Presentation {
		if trees != 0 || outlines != 0 {
			return "a presentation page has the tree of the documentation or the list \"On this page\""
		}
		return ""
	}
	if trees != 1 {
		return fmt.tprintf("%d trees of the documentation; a documentation page has one", trees)
	}
	if outlines != 1 {
		return fmt.tprintf("%d lists \"On this page\"; a documentation page has one", outlines)
	}
	start := strings.index(html, SITE_OUTLINE_OPEN)
	end := strings.index(html[start:], "</details>")
	if end < 0 {
		return "the list \"On this page\" has no end"
	}
	links := site_attribute_values(html[start:start + end], "href=\"")
	if len(links) == 0 {
		return "the list \"On this page\" has no link"
	}
	for value in links {
		if len(value) < 2 || value[0] != '#' {
			return fmt.tprintf("the list \"On this page\" has the link \"%s\"; each of its links names an id of the page", value)
		}
		if value[1:] not_in page_ids {
			return fmt.tprintf("the list \"On this page\" names the id \"%s\", which the page does not have", value[1:])
		}
	}
	return ""
}

// One fact of a documented symbol: a label and its HTML, which the writer
// of the fact escaped.
Site_Symbol_Fact :: struct {
	label: string,
	html:  string,
	kind:  value_kinds.Value_Kind, // The kind of its values: the icon of the kind is before the label, once.
}

// A documented symbol: an operation of the kernel, a command, or an export
// of a module, as a package page of a programming language shows one.
Site_Symbol :: struct {
	id:          string, // The id of its heading: the target of the links to it.
	name:        string,
	signature:   string, // "" when the source states none.
	// The signature as HTML, with each type as a reference to its card;
	// written in place of signature when it is not "".
	signature_html:   string,
	description:      string, // The text of its source comment, one paragraph a line; "" when the source has none.
	page:             string, // The page that shows it: the references of its text are relative to it.
	facts:            []Site_Symbol_Fact,
	after_facts_html: string, // A table of the symbol after its facts (the fields of a type), or "".
	source:           string, // Its file in the repository, or "".
	line:             int,
}

// site_symbol_write writes a documented symbol: its name as a heading that
// "On this page" lists, its signature, the text of its source comment, its
// facts and the link to its line in the source. A symbol whose source has
// no comment shows no text: the command counts it.
site_symbol_write :: proc(site: ^Site, b: ^strings.Builder, symbol: Site_Symbol) {
	site.symbol_count += 1
	fmt.sbprintf(b, "<section class=\"symbol\">\n<h3 id=\"%s\" data-outline=\"", symbol.id)
	foundation.html_escape(b, symbol.name)
	strings.write_string(b, "\"><code>")
	foundation.html_escape(b, symbol.name)
	strings.write_string(b, "</code></h3>\n")
	if symbol.signature_html != "" {
		strings.write_string(b, "<pre class=\"signature\"><code>")
		strings.write_string(b, symbol.signature_html)
		strings.write_string(b, "</code></pre>\n")
	} else if symbol.signature != "" {
		strings.write_string(b, "<pre class=\"signature\"><code>")
		foundation.html_escape(b, symbol.signature)
		strings.write_string(b, "</code></pre>\n")
	}
	if strings.trim_space(symbol.description) == "" {
		site.symbols_without_description += 1
	}
	site_source_comment(site, b, symbol.page, symbol.description, .Paragraphs)
	if len(symbol.facts) > 0 || symbol.source != "" {
		strings.write_string(b, "<dl class=\"symbol-facts\">\n")
		for fact in symbol.facts {
			if fact.kind != .None {
				fmt.sbprintf(b, "<dt class=\"value-head value-icon value-%s\">", value_kinds.VALUE_KIND_NAMES[fact.kind])
			} else {
				strings.write_string(b, "<dt>")
			}
			foundation.html_escape(b, fact.label)
			strings.write_string(b, "</dt><dd>")
			strings.write_string(b, fact.html)
			strings.write_string(b, "</dd>\n")
		}
		if symbol.source != "" {
			strings.write_string(b, "<dt class=\"value-head value-icon value-file\">Source</dt><dd>")
			if symbol.line > 0 {
				site_value_link(b, .File, site_line_address(site, symbol.source, symbol.line), fmt.tprintf("%s:%d", symbol.source, symbol.line), false)
			} else {
				site_value_link(b, .File, site_repository_file(site, symbol.source), symbol.source, false)
			}
			strings.write_string(b, "</dd>\n")
		}
		strings.write_string(b, "</dl>\n")
	}
	strings.write_string(b, symbol.after_facts_html)
	strings.write_string(b, "</section>\n")
}

// site_text_html gives a text as escaped HTML, for a fact of a symbol.
site_text_html :: proc(text: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	foundation.html_escape(&b, text)
	return strings.to_string(b)
}

// site_whole_word_at tells whether a name stands at an index of a text as
// a whole word of an identifier: no letter, digit or "_" on either side.
site_whole_word_at :: proc(text: string, index: int, name: string) -> bool {
	if index + len(name) > len(text) || text[index:index + len(name)] != name {
		return false
	}
	if index > 0 && foundation.is_word_byte(text[index - 1]) {
		return false
	}
	after := index + len(name)
	return after >= len(text) || !foundation.is_word_byte(text[after])
}

// site_names_in_text gives the names of a list that a text holds as whole
// words, in the order of the list.
site_names_in_text :: proc(text: string, names: []string) -> []string {
	found := make([dynamic]string, context.temp_allocator)
	for name in names {
		for index in 0 ..< len(text) {
			if site_whole_word_at(text, index, name) {
				append(&found, name)
				break
			}
		}
	}
	return found[:]
}
