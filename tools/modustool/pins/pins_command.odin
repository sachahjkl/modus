// The command pins: the resolve of a declared input on the host (git for
// the commit, Nix for the tree and its Nix archive hash) and the check of
// the two files (src/md/infrastructure/host_pins.md).
package pins

import "core:encoding/hex"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "modus:contract/blake3"
import "modus:contract/lexicon_pins"
import "modustool:foundation"

// run_pins dispatches modustool pins update [name] and modustool pins check.
run_pins :: proc(args: []string) -> int {
	if len(args) == 0 {
		pins_print_usage()
		return foundation.EXIT_USAGE
	}
	switch args[0] {
	case "check":
		if len(args) != 1 {
			pins_print_usage()
			return foundation.EXIT_USAGE
		}
		return pins_check_command() ? 0 : foundation.EXIT_FAILURE
	case "update":
		if len(args) > 2 {
			pins_print_usage()
			return foundation.EXIT_USAGE
		}
		return pins_update_command(len(args) == 2 ? args[1] : "") ? 0 : foundation.EXIT_FAILURE
	}
	fmt.eprintfln("modustool: pins: %q is not a command of pins.", args[0])
	pins_print_usage()
	return foundation.EXIT_USAGE
}

@(private = "file")
pins_print_usage :: proc() {
	fmt.eprintln("usage: modustool pins update [<input>]")
	fmt.eprintln("       modustool pins check")
}

// pins_check_command is the check that modustool check static runs: no
// network, the two files of the root only.
pins_check_command :: proc() -> bool {
	lexicon_text, lexicon_read := foundation.read_text_file(LEXICON_FILE)
	pins_text, pins_text_read := foundation.read_text_file(PINS_FILE)
	if !lexicon_read || !pins_text_read {
		return false
	}
	inputs, _, problem := pins_check(lexicon_text, pins_text)
	if problem.refusal != .None {
		fmt.eprintfln("modustool: %s", problem_sentence(problem))
		return false
	}
	foundation.test_passed_print("pins: lexicon.lex and pins.lex agree, %d declared and pinned", len(inputs))
	return true
}

@(private = "file")
pins_update_command :: proc(only: string) -> bool {
	lexicon_text, lexicon_read := foundation.read_text_file(LEXICON_FILE)
	if !lexicon_read {
		return false
	}
	inputs, problem := declared_inputs_read(lexicon_text)
	if problem.refusal != .None {
		fmt.eprintfln("modustool: %s", problem_sentence(problem))
		return false
	}
	if only != "" {
		if _, declared := input_named(inputs, only); !declared {
			fmt.eprintfln("modustool: %s", problem_sentence({refusal = .Input_Unknown, subject = only}))
			return false
		}
	}
	// A lock that is absent starts empty; a lock that does not read stops
	// the update, so that a fault in it is seen and not written over.
	before: []Pin
	if pins_text, present := foundation.read_text_file_quiet(PINS_FILE); present {
		before, problem = pins_read(pins_text)
		if problem.refusal != .None {
			fmt.eprintfln("modustool: %s", problem_sentence(problem))
			return false
		}
	}
	after := make([dynamic]Pin, context.temp_allocator)
	for input in inputs {
		old, pinned := pin_named(before, input.name)
		if only != "" && input.name != only {
			if pinned {
				append(&after, old)
			}
			continue
		}
		pin, resolve_problem := pin_resolve(input)
		if resolve_problem.refusal != .None {
			fmt.eprintfln("modustool: %s", problem_sentence(resolve_problem))
			return false
		}
		pin_changes_print(old, pinned, pin)
		append(&after, pin)
	}
	for &old in before {
		if _, declared := input_named(inputs, lexicon_pins.pin_name(&old)); !declared {
			fmt.printfln("%s: removed, lexicon.lex declares it no more", lexicon_pins.pin_name(&old))
		}
	}
	for input in inputs {
		if _, pinned := pin_named(after[:], input.name); !pinned {
			fmt.printfln("%s: not pinned. Run modustool pins update %s.", input.name, input.name)
		}
	}
	return pins_file_write(pins_canonical_text(after[:], context.temp_allocator))
}

// The file that a write fills before it takes the place of pins.lex.
PINS_NEW_FILE :: PINS_FILE + ".new"

// pins_file_write writes the new text beside pins.lex, then renames it, so
// an interrupted write never leaves half a file in place of the pins.
@(private = "file")
pins_file_write :: proc(text: string) -> bool {
	if write_error := os.write_entire_file(PINS_NEW_FILE, transmute([]u8)text); write_error != nil {
		fmt.eprintfln("modustool: %s was not written: %v.", PINS_FILE, write_error)
		os.remove(PINS_NEW_FILE)
		return false
	}
	if rename_error := os.rename(PINS_NEW_FILE, PINS_FILE); rename_error != nil {
		fmt.eprintfln("modustool: %s was not written: %s was not renamed (%v).", PINS_FILE, PINS_NEW_FILE, rename_error)
		os.remove(PINS_NEW_FILE)
		return false
	}
	return true
}

@(private = "file")
pin_changes_print :: proc(old: Pin, pinned: bool, new: Pin) {
	old, new := old, new
	name := lexicon_pins.pin_name(&new)
	if !pinned {
		fmt.printfln("%s: pinned at %s", name, lexicon_pins.pin_commit(&new))
		return
	}
	if lexicon_pins.pin_commit(&old) != lexicon_pins.pin_commit(&new) {
		fmt.printfln("%s.commit: %s -> %s", name, lexicon_pins.pin_commit(&old), lexicon_pins.pin_commit(&new))
	}
	if lexicon_pins.pin_address(&old) != lexicon_pins.pin_address(&new) {
		fmt.printfln("%s.address: %s -> %s", name, lexicon_pins.pin_address(&old), lexicon_pins.pin_address(&new))
	}
	if old.tree != new.tree {
		// The format verb %x prints an array of bytes as a list of numbers, so each hash is encoded first.
		old_tree, new_tree := old.tree, new.tree
		old_text := string(hex.encode(old_tree[:], context.temp_allocator))
		new_text := string(hex.encode(new_tree[:], context.temp_allocator))
		fmt.printfln("%s.tree: blake3:%s -> blake3:%s", name, old_text, new_text)
	}
	if lexicon_pins.pin_nix_archive_hash(&old) != lexicon_pins.pin_nix_archive_hash(&new) {
		fmt.printfln("%s.nix_archive_hash: %s -> %s", name, lexicon_pins.pin_nix_archive_hash(&old), lexicon_pins.pin_nix_archive_hash(&new))
	}
	if old == new {
		fmt.printfln("%s: no change", name)
	}
}

// pin_resolve reaches the network: git for the commit of the reference,
// then nix flake prefetch for the tree of that commit in the store and
// its Nix archive hash, then the tree hash of that same folder.
pin_resolve :: proc(input: Declared_Input) -> (pin: Pin, problem: Pins_Problem) {
	commit := input.reference
	if input.reference_kind != .Commit {
		listing: string
		// No prompt for a name and a password: a repository that asks for
		// one fails with the sentence of git, and the tool never waits.
		environment, environment_error := os.environ(context.temp_allocator)
		if environment_error != nil {
			return {}, {refusal = .Process_Failed, subject = input.name, detail = "the environment of the tool was not read"}
		}
		git_environment := make([dynamic]string, 0, len(environment) + 1, context.temp_allocator)
		append(&git_environment, ..environment)
		append(&git_environment, "GIT_TERMINAL_PROMPT=0")
		listing, problem = process_output(input.name, {"git", "ls-remote", input.address}, git_environment[:])
		if problem.refusal != .None {
			return {}, problem
		}
		resolved, detail := commit_of_reference(listing, input.reference_kind, input.reference)
		if resolved == "" {
			return {}, {refusal = .Reference_Not_Found, subject = input.name, detail = fmt.tprintf("%s at %s", detail, input.address)}
		}
		commit = resolved
	}
	location := fmt.tprintf("git+%s?rev=%s&shallow=1", input.address, commit)
	answer: string
	answer, problem = process_output(input.name, {"nix", "flake", "prefetch", "--json", location}, nil)
	if problem.refusal != .None {
		return {}, problem
	}
	store_path, nix_archive_hash, read_detail := prefetch_answer_read(answer)
	if read_detail != "" {
		return {}, {refusal = .Prefetch_Not_Read, subject = input.name, detail = read_detail}
	}
	// Nix fetches with no submodule, so a submodule is an empty folder in
	// the store: the tree hash would name a tree that the repository does
	// not hold.
	if os.exists(strings.concatenate({store_path, "/.gitmodules"}, context.temp_allocator)) {
		return {}, {refusal = .Submodules_Not_Kept, subject = input.name}
	}
	tree: blake3.Hash
	tree, problem = folder_tree_hash(input.name, store_path)
	if problem.refusal != .None {
		return {}, problem
	}
	made, refusal, field := lexicon_pins.pin_make(input.name, input.address, commit, tree)
	if refusal != .None || !lexicon_pins.pin_nix_archive_hash_set(&made, nix_archive_hash) {
		return {}, {refusal = .Pin_Refused, subject = PINS_FILE, pin_problem = {refusal = refusal == .None ? .Nix_Archive_Hash_Not_Valid : refusal, pin = input.name, field = field, detail = nix_archive_hash}}
	}
	return made, {}
}

@(private = "file")
process_output :: proc(subject: string, command: []string, environment: []string) -> (output: string, problem: Pins_Problem) {
	state, standard_output, error_output, start_error := os.process_exec({command = command, env = environment}, context.temp_allocator)
	if start_error != nil {
		return "", {refusal = .Process_Failed, subject = subject, detail = fmt.tprintf("%s did not start (%v)", command[0], start_error)}
	}
	if !state.success {
		return "", {refusal = .Process_Failed, subject = subject, detail = fmt.tprintf("%s ended with the code %d: %s", strings.join(command, " ", context.temp_allocator), state.exit_code, strings.trim_space(string(error_output)))}
	}
	return string(standard_output), {}
}

// commit_of_reference reads the answer of git ls-remote: one line for each
// reference, a commit, a tab, then its full name. An annotated tag has a
// second line with ^{} for the commit that it names. It gives the commit,
// or an empty commit and the reason.
commit_of_reference :: proc(listing: string, kind: Reference_Kind, reference: string) -> (commit: string, detail: string) {
	switch kind {
	case .Commit:
		return reference, ""
	case .Branch:
		commit = listing_commit(listing, strings.concatenate({"refs/heads/", reference}, context.temp_allocator))
		if commit == "" {
			return "", fmt.tprintf("the branch %s is absent", reference)
		}
		return commit, ""
	case .Tag:
		commit = tag_commit(listing, reference)
		if commit == "" {
			return "", fmt.tprintf("the tag %s is absent", reference)
		}
		return commit, ""
	case .Newest_Tag:
		newest := ""
		newest_version: []string
		for line in strings.split_lines(listing, context.temp_allocator) {
			_, name, ok := listing_line(line)
			if !ok || !strings.has_prefix(name, "refs/tags/") || strings.has_suffix(name, "^{}") {
				continue
			}
			tag := strings.trim_prefix(name, "refs/tags/")
			version, matches := version_of_tag(reference, tag)
			if matches && (newest == "" || version_less(newest_version, version)) {
				newest, newest_version = tag, version
			}
		}
		if newest == "" {
			return "", fmt.tprintf("no tag matches the pattern %s", reference)
		}
		return tag_commit(listing, newest), ""
	}
	return "", "the kind of the reference is not known"
}

@(private = "file")
listing_line :: proc(line: string) -> (commit, name: string, ok: bool) {
	tab := strings.index_byte(line, '\t')
	if tab < 0 || !commit_valid(line[:tab]) {
		return "", "", false
	}
	return line[:tab], strings.trim_right(line[tab + 1:], "\r"), true
}

@(private = "file")
listing_commit :: proc(listing, full_name: string) -> string {
	for line in strings.split_lines(listing, context.temp_allocator) {
		commit, name, ok := listing_line(line)
		if ok && name == full_name {
			return commit
		}
	}
	return ""
}

// tag_commit gives the commit that a tag names: the peeled line of an
// annotated tag, else the line of a lightweight tag.
@(private = "file")
tag_commit :: proc(listing, tag: string) -> string {
	full_name := strings.concatenate({"refs/tags/", tag}, context.temp_allocator)
	if peeled := listing_commit(listing, strings.concatenate({full_name, "^{}"}, context.temp_allocator)); peeled != "" {
		return peeled
	}
	return listing_commit(listing, full_name)
}

// version_of_tag matches a tag to a pattern: the text around {version}
// as it is, and in its place one or more groups of decimal digits joined
// by '.'. It gives the groups.
version_of_tag :: proc(pattern, tag: string) -> (groups: []string, matches: bool) {
	place := strings.index(pattern, VERSION_PLACEHOLDER)
	if place < 0 {
		return nil, false
	}
	before, after := pattern[:place], pattern[place + len(VERSION_PLACEHOLDER):]
	if len(tag) <= len(before) + len(after) || !strings.has_prefix(tag, before) || !strings.has_suffix(tag, after) {
		return nil, false
	}
	version := tag[len(before):len(tag) - len(after)]
	groups = strings.split(version, ".", context.temp_allocator)
	for group in groups {
		if len(group) == 0 {
			return nil, false
		}
		for character in transmute([]u8)group {
			if character < '0' || character > '9' {
				return nil, false
			}
		}
	}
	return groups, true
}

// version_less compares two versions group by group as numbers of any
// length: leading zeros do not count, a longer number is larger, and a
// version that is a prefix of the other is the smaller.
version_less :: proc(left, right: []string) -> bool {
	for index in 0 ..< min(len(left), len(right)) {
		a := strings.trim_left(left[index], "0")
		b := strings.trim_left(right[index], "0")
		if len(a) != len(b) {
			return len(a) < len(b)
		}
		if a != b {
			return a < b
		}
	}
	return len(left) < len(right)
}

// prefetch_answer_read reads the JSON answer of nix flake prefetch: the
// folder of the store and its Nix archive hash. It gives a detail when a
// field is absent or not of its form.
prefetch_answer_read :: proc(answer: string) -> (store_path, nix_archive_hash, detail: string) {
	Prefetch_Answer :: struct {
		hash:      string,
		storePath: string,
	}
	parsed: Prefetch_Answer
	if error := json.unmarshal_string(answer, &parsed, allocator = context.temp_allocator); error != nil {
		return "", "", fmt.tprintf("%v", error)
	}
	if !nix_archive_hash_valid(parsed.hash) {
		return "", "", fmt.tprintf("the hash %q is not sha256- and 44 characters of base64", parsed.hash)
	}
	if !strings.has_prefix(parsed.storePath, "/nix/store/") {
		return "", "", fmt.tprintf("the folder %q is not in the store", parsed.storePath)
	}
	return parsed.storePath, parsed.hash, ""
}
