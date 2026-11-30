# The window of the log

## Purpose

The process `log` shows the log of the machine to a developer who looks for a fault. The developer must find a record fast: by level, by process and by a word. The developer must see the values of a record as typed fields, and must read the newest records as they come, or stop them to read an older one. The window is built from the elements of the interface package, so that the keyboard, the focus order, the scroll and the semantic tree work as in each other window.

The counts of the records that the window did not read keep their design: [log_window_losses.md](log_window_losses.md). The records that the window may read keep theirs: [log_reader_scope.md](log_reader_scope.md).

## Constraints

- The ring of the kernel keeps `op.LOG_RECORD_CAPACITY` records. A reader that wants an older record finds it nowhere: the window must keep its own copy of what it read.
- One text of a process can take several records (`Log_Record.more`), and one fact can take up to `op.LOG_FACT_RECORDS_MOST` records. A row of the window is one whole text or one whole fact, never one record.
- The window draws in the thread that also serves `records`, `follow` and the other exports. A frame must cost the rows on the screen, never the rows of the log.
- A record arrives at any time. A filter, a count or a choice must stay right while records arrive and while the oldest rows leave.

## The chosen form

### The layout

From the top down:

1. **The filter bar.** A segmented control of the levels: `All`, `Info`, `Warning`, `Error`, `Debug`. Each level has the count of its kept rows in its label. Then a search field, then the toggle button `Follow`.
2. **The body.** At the left, the list of the processes: `All processes`, then each process that has a kept row, with its count of kept rows at the right. At the right, the table of the rows: the columns `Time (s)`, `Process`, `Level` and `Text`.
3. **The detail pane.** The chosen row with all its fields: the number, the time, the process with its slot, its serial and its thread, the level, the form, and the whole text with its value runs. For a fact, the pane adds the fact template and one line for each field: its name, its value and its value kind.
4. **The status line.** The rows shown and the rows kept, then the records gone before the start and the records lost since.

Each count is on the screen once. The status line gives the totals, so `All` and `All processes` have no count.

### The history

The window keeps its rows in a ring of entries (`history.odin`). An entry holds the head of the first record (number, time, process, thread, level) and a place in a ring of bytes. That place holds the text that the window shows, then the value bytes of a fact, then the value runs. The text of a fact is its sentence, written once when the window takes the fact. A frame copies nothing and renders nothing.

- **The entries**: `op.LOG_RECORD_CAPACITY`. This bound is computed: a row takes one record or more, so the window keeps each row that the ring of the kernel keeps.
- **The bytes**: 256 bytes for each entry. This bound is a plan value: it is the size of one record of the kernel. A log of long sentences keeps fewer rows. The oldest rows leave first, as in the ring of the kernel. The ring holds at least two of the longest entries.
- **The processes**: one place for each entry, and one more. This bound is computed: each kept row has one process, and the filter names at most one process with no kept row, so the table of the processes never fills. A process whose last row leaves the history leaves the list, unless the filter names it: then it stays with the count 0, and its next row comes back to it.

### The filtered index

The rows that the filter accepts are a ring of entry numbers, in their order. A new entry that the filter accepts goes at the end. An entry that leaves the history leaves the front of the index. A change of the filter builds the index again, once, over the kept entries. Thus a frame reads the rows of its view by their place in the index, and a scroll over all the kept rows costs the rows on the screen.

The filter is three conditions: the level, the process (its slot and its serial), and the search. The search finds its text in the text of the row or in the name of its process, with no difference of case for ASCII letters.

### Follow and pause

The view has two states, and the scroll alone decides which:

- **Following**: the view is at the newest row. A new row moves the view so that it stays at the newest row.
- **Paused**: the view keeps its first row, by its entry number. A new row changes nothing on the screen. The button `Follow` counts the rows that came since the pause.

After each action of the reader on the table (the wheel, the scroll bar, a key), a view that shows the last row is in the state Following, and another view is Paused. The button `Follow` goes back to the newest row. A press on the button in the state Following pauses the view where it is.

The choice of a row is apart from these states. The window keeps the chosen row by its entry number, so the choice stays on its record while rows arrive. If the chosen entry leaves the history, no row is chosen.

### The table of the interface package

The table is `interface.data_table`, with the options of a large table:

- The caller gives the cells of the rows in view only (`cells_first_row`).
- The active row is the one chosen row (`chosen_is_active`).
- The caller draws the cells of some columns (`columns_drawn_by_caller`): here the level, with the mark of its color, and the text, with each value run in the color of its kind.
- The table gives the places of its body and of its columns, and a name to each row for the semantic tree.

The table keeps its own keys: Up, Down, Home, End, Page Up and Page Down. The window reads the active row and the first row back after each frame, and turns them into entry numbers.

### Copy

The key of the copy gives the line of the chosen row: the time, the process, the level and the whole text. The search field takes the copy first when it has the focus, as each text field does.

## Refused forms

- **Keep the last 30 records, as before.** A reader could not see a record of the boot, and the counts of the processes covered records that the window did not show.
- **A copy of the records of the kernel.** It costs 256 bytes for each record, and a fact of several records needs its join and its render at each frame. The sentence that the window keeps is what it shows and what the search reads.
- **Rows that wrap their text.** A row of one line has a fixed height, so the place of a row is its index times the height, and the scroll needs no measure of the rows above it. The detail pane shows the whole text.
- **A follow state apart from the scroll.** Two facts for one view can disagree: a view at the last row in the state Paused shows no new rows. The scroll decides, so the two cannot disagree.
- **A pass over the kept rows at each frame for the filter or the counts.** The cost grows with the log. The index and the counts change when a row arrives, leaves, or when the filter changes.
- **A new table element only for the log.** `data_table` gives the keys, the scroll bar, the focus and the look of every table of the system. Its new options serve each window with many rows.

## Subtle points

- **A fact joins at take time.** The window joins a fact when its last record arrives (`op.log_fact_join_take`). A fact that cannot be joined shows each of its records raw, after `op.LOG_FACT_JOIN_BROKEN_MARK`, as one row each.
- **A text joins at take time.** A record with `more` waits for the next record of the same writer. A record of another writer closes the open text. A text joins at most `TEXT_JOIN_RECORDS` records: `system.log` writes at most 512 bytes.
- **A level byte that names no level** is refused at the border, and counts with the records that the window did not read.
- **A second frame at once.** A key can move the first row inside the call of the table, after the caller gave its cells. The window then draws a second frame at once, with the cells of the new view.
- **Facts that a machine test waits for.** `log: the memory of the log: ...` and `log: ok, ...` keep their templates. `records` in `log: ok` counts the records that the window took at its first pass.

## State

Built: the history, the filtered index, the follow state, the filter bar, the list of the processes, the table, the detail pane, the copy of a line, and the options of `data_table` for a large table.
