# Notes

`notes` (`src/modules/applications/notes`, module group `applications`, category `Application`) is the notes application of a principal: a list of notes, the text of one note, and the versions of that note, in one window, listed at the top of the start menu beside `assistant`. It is the desktop application of property 9: no file, no path, no save action, and a history of each note that the storage service keeps. The guide is [`docs/DESIGN.md`](../../../docs/DESIGN.md), "The notes".

## Purpose

A principal writes short texts: a list, a draft, a reminder. They expect the keys of a text editor, several notes, and no step to keep them. `notes` gives that with the persistence of the system and no code of its own for the history.

Before, the module `notes` was a proof of persistence with one line of text, a count and one commit for each key. That proof is now the test module `persistence_check`, which only the machine tests start: a test needs one commit for each key to know each generation, and a principal needs the opposite.

## Constraints

- [`docs/PROPERTIES.md`](../../../docs/PROPERTIES.md), "Persistence: no save action, and versions for all processes": the store holds each note, and the window has no save action.
- No work in a frame in proportion to the text: the rows of a note are computed after a change and after a resize, never in a frame.
- The text of a note is the text of the editor ([editor.md](editor.md)): UTF-8 with no control character but the line end and the tab, of the size that the budget of `notes` pays. A call region of the storage service holds 64 KiB, so a note larger than one call goes in ranges and one commit.
- [`docs/DESIGN.md`](../../../docs/DESIGN.md), "5. Text": no cut text and no text over another text.

## The chosen form

### Response under load

Use Notes to separate the cost of editing a wrapped document from the
cost of painting a tile. The opt-in sample starts with the event batch.
Count text layout inside that batch separately. Window construction,
damage comparison, painting and submission use the drawing service's
own boundaries. A resize sample starts when the new surface arrives.
Submission ends when the present command returns, before scanout.
Only a change of the first visible row counts as scrolling.

The machine sends 80 numbered lines in a burst, enough to scroll.
It checks the byte count before it starts seven samples per action.
A key must add text and a wheel event must move the viewport. The test
checks those changes and the sizes of the new frames, never their speed.

The long case doubles the same note through the clipboard until both
the text and its row table exceed inline storage. Wait for the copy
before changing the selection. Wait for the paste before copying again.
Measure individual keys separately from the work of growing the note.
After the first key at the start, expand and restore the long note.
Wait for the store thread's layout at each width before the next action.
This separates the edit after a long move from the edit after a resize.

An edit preserves the prefix before its first changed byte. Keep the
display rows of that prefix, except the row of the edit and the previous
row of the same line. Word wrap can pull the first word back to that
previous row. An explicit line break stops this dependency. The old
row index gives the restart point by binary search. A new text or width
has no reusable prefix.

The first line break in the unchanged suffix ends the dependency on
the edit. Keep the following rows at the end of the row buffer. Store
their byte and line positions relative to the document end. Moving the
edit across lines moves the row gap, like the text gap. More edits
on the same line leave both gaps in place. Resolve a suffix row only
when a reader needs it. Compare each edit with a fresh layout, including
edits that cross a former gap and a change of width.

- **One object for each note** in the private store. A new note gets the name `note_` and a serial of six digits, the next after the largest of the store, so the order of the names is the order of creation and the list needs no object of its own. The store holds a new note from its first commit: an empty new note that the principal leaves is not written. Each other object of the store is a note too, under its own name (a `storage.clone` from the console shows as a note).
- **The title is the first line.** The list shows each note by its first line, cut after a whole character in 255 bytes (matching the object name limit of the data disk); a change of the first line renames the note, with no rename of its object. The start reads the first 259 bytes of each object with `read_range`, not the whole note.
- **A commit after a pause, or after 5 seconds.** A change waits until the keys pause for one second, or until 5 seconds have passed since the first change that waits, or until another note is shown, the versions open or the note is deleted; then the whole text is one commit. A sentence typed in one go is one version, not one version for each key. A principal who types with no pause of a second gets a version each 5 seconds: without that bound, the change would wait as long as the keys go on. The loop of the window waits for its events with the nearer of the two ends as its deadline.
- **The text model of the editor.** The gap buffer, the caret, the selection and the moves are `modus:text_model`, which `edit` and `notes` share. Its layout takes the width of a row and the wrap: `notes` wraps by word at the width of the window, `edit` by character at 80 cells. A word that does not fit goes whole to the next row; a word longer than a row is cut by character; a space that does not fit starts the next row.
- **One pane at the left, for the notes or for the versions.** Ctrl+H puts the versions of the note shown in the place of the list, the newest first, each by the date of its commit; Down and Up choose a version, the text pane shows it and no key changes it, Enter restores it in a new commit and Escape goes back. The versions are about one note, so they take the place of the list of the notes, and the text keeps its width.
- **A deletion asks first.** Ctrl+D asks in the status band; Enter removes the object and its versions, Escape keeps it. A deletion is the one act that the versions do not undo.
- **The keys of an editor**, as in `edit`: no modes for the text; Shift selects; Ctrl+C, Ctrl+X and Ctrl+V go through the clipboard of the compositor ([clipboard.md](clipboard.md)) with text of several lines. Ctrl+N makes a note, Ctrl+Page Up and Ctrl+Page Down show the note before and after it, and a press on a line of the list shows that note. The action bar names the keys of the pane in force ([action_bar.md](action_bar.md)).
- **The pure parts** `internal:notes/note_list` (the list, the titles, the object names and the wait of a change) and `internal:notes/store_work` (the records and the queues of the store thread) have host tests at each edge.

### The store thread

The window thread makes no call of the storage service: no read, no write, no list. A second thread, the store thread, holds the connection to the store and does each call. The window thread puts a request (list, load, write, versions, version, restore, remove) in a queue of 4 and goes on drawing; the store thread runs the requests in their order, puts each result in a second queue of 4, and wakes the window thread, which waits for its events, for a result and for the end of the pause in one wait. A slow store never stops a frame.

- **The order of the requests is the order of the acts.** A write before a load before a remove: one queue, one thread, so the store sees what the principal did, in that order.
- **A result names its request.** The serial of the last load and of the last version read: a result of an older one is dropped, so a quick change of note shows the right text.
- **No key acts before the list.** Until the result of the list comes, no key makes, deletes or changes a note: the list from the store then replaces the list of the window, and a note made before it would be written over a stored one.
- **The text waits while it loads.** The status band says "loading", and no key changes a text that the store has not given yet. The keys also wait for the result of the versions and of a restore.
- **An act starts only when the queue takes it whole.** A change of note needs room for the commit and the load; a deletion for the removal and the load of the note shown after it; a restore for the restore and the load after it. Else the status band says that the store is busy, and nothing changed. A change keeps waiting one more pause when the queue is full. The window thread never waits for room.
- **A restore loads the note from the store.** Enter restores only a version whose bytes came, and the window then loads the note that the store made current, never its preview.
- **A note that could not be read is locked.** Its text is empty, no key changes it, and no commit writes it, until another note is shown.
- **Only a connection that ended stops the keeping.** A refusal, a damaged object or a buffer that is too small is the answer of one call: the refusal is tracked per note in `internal:notes/note_list`, so only the note whose write failed shows "not kept" until a write of that note succeeds, and the next change writes again. A version that cannot be read says so, is not restored, and clears when the pane of the versions closes (Escape) or another version is chosen.
- **A cut is a change.** It waits with the typed keys; a copy changes nothing and needs no gate.
- **The rules are pure** in `internal:notes/note_session`: the gates of the keys, the room of each act, and which result the window takes; a host test gives each order of the acts and the results.
- **The bytes of a note are never in a record.** A read result holds its memory until the window takes or drops it. The store thread waits for that release. A write transfers a pointer to the changes, never the editable text.
- **The store thread reads and writes a note in pieces.** It reads the size, then `read_range` in pieces of 32 KiB, into the read memory grown to that size; it writes a note larger than one call with `set_size`, `write_range` in pieces and one `commit`, so a note is one version whatever its size (`storage.read_whole`, `storage.write_whole`, which `edit` uses too). A version is read into the read memory sized by the bytes of its row.
- **The window thread still enters the kernel for the queues**: the wake of the store thread, and a lock that it takes only for the copy of one record. These are the hand over of the work, not a call of a service.

## Preparing a save

Keep four buffers: the last image on the store thread, the changes on
the window thread and one handoff each for saves and width changes. Each has the same
reservation as a note. Reserve space before an edit. A refusal leaves
the text, selection and pending changes intact.

The changes follow the gap of the editor. Keep the unchanged prefix
and suffix as counts. Copy only inserted bytes and bytes that cross
the gap. A deletion can shorten either side without copying it. This
bounds the space by the note size even with continuous edits. A log
of every key has no such bound.

At commit, exchange the changes with the handoff buffer. A full queue
reverses the exchange. The store thread fills the unchanged ends from
its last image and closes the gap. It retains this image even if the
store refuses the write: later edits refer to that image. The old image
returns as the next handoff buffer only through the write result.
The window can edit the next change immediately.

Only a note load seeds the image with cleaned bytes. A preview never
replaces it. A new or damaged note starts with no unchanged bytes.
Requests run in order, so a later load cannot replace the image before
an earlier write uses it.

## Preparing a load

The store thread owns one spare text and one spare layout. It cleans
the bytes directly into the spare text and wraps it at the width carried
by the request. The read hold protects both objects, even for an empty
file. Only an accepted serial can exchange the spare pointers with the
window's pointers. Each object keeps its own arena. A stale result releases
the hold without changing either visible pane.

If the width changed during the read, show the prepared rows while the
store thread wraps them again. If cleaning or wrapping a load runs out of space,
report the note as too large and keep it locked. An empty editable note
in place of unread bytes can overwrite the original.

## Returning from a preview

The note keeps its rows and the first visible row while a saved version
is open. The preview has its own layout. Escape restores the note by
exchanging the layouts. At the same width, even a long note needs no
new wrapping. At a different width, request new rows for the restored view.
A restore changes the note itself, so it still loads the committed text.

## Changing width

Keep the requested width separate from the width of the visible rows.
While a request runs, edit and hit-test at the visible width. Keep one
request in flight. After its result, request only the latest missing width.
An edit or a change of text invalidates the result, even at equal lengths.
Only exchange the spare layout under the read hold. Never exchange the
caret or selection. If the rows do not fit, retain the previous layout.

When the reader scrolls, keep the first visible byte in the first row
that fits. Read that byte position at the exchange, since the reader can
scroll while the store thread works. Follow the caret only in an editor
that still tracks it. A preview has no visible caret.

Send the caret position with the width. Before publishing the rows,
the store thread puts the row gap after that line. Otherwise the first
edit near the start moves nearly every row on the window thread.
Later caret moves do not invalidate the rows.

The store thread reads its own image, never the moving gap. Give a resize
its own handoff buffer for pending edits. As with a write, assemble those
edits into the image in queue order. Leave the save deadline intact.
A subsequent write can use that image or add newer edits, even during
close. Sharing the write handoff would delay navigation and close.

The last version read stays in read memory until another read. A new
version choice clears the preview before queuing that read. Queue order
therefore lets a resize reuse the version bytes without touching the note
image. Escape invalidates the preview result before resuming the note.

## The refused forms

- **A commit for each key.** It made a version of each key, 35 for one sentence, and a store that grew at each key. It stays the form of `persistence_check`, whose test needs it.
- **The end of a group of changes as in `edit`** (a space, a line end, a move to another line). In a note that is a version for each word. The editor keeps it, as it walks back version by version with Ctrl+Z; `notes` lists its versions by date.
- **A pause in a machine test as a known count of versions.** A test that types waits for the fact of the commit that has its text; it never counts the versions that a pause made, as a slow host can split a word.
- **Rows of 80 cells, as in `edit`.** A note is prose: its lines follow the window. The store thread wraps the text outside the frame.
- **An index object with the order and the titles of the notes.** A second source of the titles, which a stop between two commits would make wrong; the names give the order, and the first bytes give the titles.
- **A pane of the versions beside the list.** At the least width the text then had no room for a row.
- **The calls of the store on the window thread.** A slow disk or a busy storage service stopped the frames and the keys; the window thread hands each call to the store thread.
- **A save action.** The system has no save action. A close of the window commits the change that waits, with no pause, before the stop ([window_close.md](window_close.md)); the wait is the bound of what another stop loses: the keys of the last second, or of the last 5 seconds when the keys never pause.

## Subtle points and hazards

- **A queued write is not a kept note.** Defer a switch, a new note or
  the versions pane until the store accepts the last edit. A later edit
  cancels the destination. A confirmed deletion also waits for an
  outstanding write. Removing the row first leaves an editable text
  with no owner if the write is refused. A refusal cancels the
  destination and the deletion. Keep the text and
  the pending edits. With no newer edits, retry the worker's image.
  Suspend automatic retries until an edit, navigation or a close request.
  If the store refuses a write during close, answer with `Close_Not_Kept`.
  Keep the editable text and the retry image. Only the compositor can
  return input, retry the close or discard the changes ([window_close.md](window_close.md)).

- **A stop loses at most 5 seconds.** A change waits for its commit up to one second after the last key, and never more than 5 seconds after the first change that waits; a stop of the process in that wait loses it, except a close of its window, which commits it first ([window_close.md](window_close.md)). A full queue starts the wait again from the time of the refusal. The status band says "a change waits" while it waits.
- **A note that cannot be read is never written.** A note larger than the budget of `notes` holds, or that the store cannot give, is not shown and keeps its bytes; a damaged note shows empty, and its next change writes a new text with the damaged one kept as a version.
- **The serials end.** After `note_999999`, no new name exists: the window says that the store refused the note. A deletion does not give a serial back.
- **The interface of the storage service that a large note needs.** A commit of ranges holds its pending changes for the connection, sized to the commit; a version is read in pieces, and a room smaller than the version says `Too_Small`. A note larger than what the storage service holds pending is refused by that service as a write, and the status band says "not kept".
- **The list has an inline capacity of 256 notes**, with a caller-supplied arena overflow tier (`list_init_overflow`) and an `overflow_moves` counter so a store with more than 256 notes lists every note that the budget holds; the pane of the versions lists the newest 512 versions of a note, and past them a fact says what is not shown.

## State

Built: the store thread with its queues and prepared loads, the list of the notes with their titles, a new note, the deletion with its question, the text with its keys, the selection by keys and by the pointer, the clipboard, the wrap by word at the width of the window, the scroll bar, the commit after a pause or a change of note, the pane of the versions with the restore, and the machine steps of the main test. Left: a search in the notes, and an undo by key.
