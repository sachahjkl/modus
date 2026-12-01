// The pure rules of the workspaces of the desktop
// (src/md/features/workspaces.md). The compositor keeps the workspace of
// each window and the shown workspace, and calls these rules.
package bar

// A workspace of the desktop. Four is a plan value: the digits 1 to 4, which
// the left hand reaches with Control and Shift. A fifth workspace is one
// member more.
Workspace :: enum u8 {
	One,
	Two,
	Three,
	Four,
}

// workspace_number gives the number of a workspace as the principal reads it.
workspace_number :: proc "contextless" (workspace: Workspace) -> int {
	return int(workspace) + 1
}

// workspace_of_key gives the workspace of the character of a digit key: the
// digit, or the character that Shift gives the digit on the layout of the
// United States, since the keys of the workspaces hold Shift down. ok is
// false for each other character.
workspace_of_key :: proc "contextless" (character: rune) -> (workspace: Workspace, ok: bool) {
	switch character {
	case '1', '!':
		return .One, true
	case '2', '@':
		return .Two, true
	case '3', '#':
		return .Three, true
	case '4', '$':
		return .Four, true
	}
	return .One, false
}

// workspace_order writes in result the client indexes of order, from the
// back to the front, with the windows of the shown workspace in front of
// the others and each group in its own order. The last window of the shown
// workspace is then the last of result: the window that had the focus on
// that workspace has it again. workspace_of gives the workspace of each
// client index. A result shorter than order, or an index that workspace_of
// does not hold, is refused with nothing written.
workspace_order :: proc "contextless" (order: []int, workspace_of: []Workspace, shown: Workspace, result: []int) -> bool {
	if len(result) < len(order) {
		return false
	}
	for index in order {
		if index < 0 || index >= len(workspace_of) {
			return false
		}
	}
	count := 0
	for index in order {
		if workspace_of[index] != shown {
			result[count] = index
			count += 1
		}
	}
	for index in order {
		if workspace_of[index] == shown {
			result[count] = index
			count += 1
		}
	}
	return true
}
