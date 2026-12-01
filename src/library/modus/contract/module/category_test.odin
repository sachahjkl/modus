#+build !freestanding
#+build !modus
package module

import "core:testing"

// category_test_file gives the least valid module file, a header and an
// empty table directory, with a category word, a tag word and a processes
// word written as numbers: a value that names no member too.
@(private = "file")
category_test_file :: proc(category_word: u8, subject_word: u16, processes_word: u8) -> [size_of(Header) + TABLE_COUNT * size_of(Table_Entry)]u8 {
	file: [size_of(Header) + TABLE_COUNT * size_of(Table_Entry)]u8
	head := Header {
		magic       = MAGIC,
		version     = VERSION,
		header_size = size_of(Header),
		machine     = .X86_64,
		table_count = TABLE_COUNT,
	}
	(^Header)(&file[0])^ = head
	file[offset_of(Header, category)] = category_word
	file[offset_of(Header, processes)] = processes_word
	(^u16)(&file[offset_of(Header, subjects)])^ = subject_word
	return file
}

// The border of the category and of the subjects is the header: a word one past
// the last category, the largest byte, a tag bit one past the last tag, the
// highest bit and every bit are each refused by header alone, and so by
// validate and by the reader, which then gives no category. The last cases
// are taken: None, each category, each tag at once.
@(test)
a_category_or_a_subject_that_names_nothing_is_refused :: proc(t: ^testing.T) {
	Case :: struct {
		category: u8,
		subjects: u16,
	}
	refused := []Case {
		{category = u8(max(Module_Category)) + 1},
		{category = max(u8)},
		{subjects = 1 << len(Subject)},
		{subjects = 1 << 15},
		{subjects = max(u16)},
	}
	for item in refused {
		file := category_test_file(item.category, item.subjects, 0)
		_, header_error := header(file[:])
		testing.expectf(t, header_error == .Unknown_Category, "%v is not refused by the header: %v", item, header_error)
		testing.expectf(t, validate(file[:]) == .Unknown_Category, "%v is not refused: %v", item, validate(file[:]))
		category, subjects, ok := module_category_of(file[:])
		testing.expectf(t, !ok && category == .None && subjects == {}, "%v gives a category", item)
	}
	for category in Module_Category {
		file := category_test_file(u8(category), SUBJECT_BITS, 0)
		testing.expect_value(t, validate(file[:]), Error.None)
		read, subjects, ok := module_category_of(file[:])
		testing.expect(t, ok && read == category && card(subjects) == len(Subject))
	}
	// A file that the header refuses gives no category.
	_, _, ok := module_category_of(nil)
	testing.expect(t, !ok)
}

// The border of the processes byte is the header: the word one past the
// last member, the next one and the largest byte are refused by header
// alone, with an entry or with none, and so by validate and by the reader of
// the root service, which then gives Any and false, never a guess. A file
// with no entry, a library, that states One_On_The_Machine is refused too:
// it never runs as a process. Taken last: Any with no entry, and each
// member with an entry.
@(test)
a_processes_word_that_names_nothing_is_refused :: proc(t: ^testing.T) {
	with_entry :: proc(file: ^[size_of(Header) + TABLE_COUNT * size_of(Table_Entry)]u8) {
		(^u32)(&file[offset_of(Header, entry_export)])^ = 1
	}
	refused := []u8{u8(max(Module_Processes)) + 1, u8(max(Module_Processes)) + 2, max(u8)}
	for word in refused {
		for entry in ([2]bool{false, true}) {
			file := category_test_file(u8(Module_Category.Service), 0, word)
			if entry {
				with_entry(&file)
			}
			_, header_error := header(file[:])
			testing.expectf(t, header_error == .Unknown_Processes, "the word %d is not refused by the header: %v", word, header_error)
			testing.expectf(t, validate(file[:]) == .Unknown_Processes, "the word %d is not refused: %v", word, validate(file[:]))
			processes, ok := module_processes_of(file[:])
			testing.expectf(t, !ok && processes == .Any, "the word %d gives %v", word, processes)
		}
	}
	library := category_test_file(u8(Module_Category.Library), 0, u8(Module_Processes.One_On_The_Machine))
	testing.expect_value(t, validate(library[:]), Error.Unknown_Processes)
	_, library_ok := module_processes_of(library[:])
	testing.expect(t, !library_ok)
	_, ok := module_processes_of(nil)
	testing.expect(t, !ok)
	no_entry := category_test_file(u8(Module_Category.Library), 0, u8(Module_Processes.Any))
	testing.expect_value(t, validate(no_entry[:]), Error.None)
	for processes in Module_Processes {
		file := category_test_file(u8(Module_Category.Service), 0, u8(processes))
		with_entry(&file)
		_, header_error := header(file[:])
		testing.expect_value(t, header_error, Error.None)
		read, read_ok := module_processes_of(file[:])
		testing.expect(t, read_ok && read == processes)
	}
}
