# Accessible text

A reader owns no editor memory. The window publishes complete changed nodes, including changed visual runs.
AccessKit keeps its tree. AT-SPI resolves object paths against owned nodes on the bridge dispatch thread.
Drop detached descendants and pending requests before releasing their copies. Reparenting in one patch keeps the child.

AT-SPI has one object namespace per connection. Each document has its own node namespace.
On the worker, map document IDs to unused paths and translate references, including both selection endpoints.
Keep ordinary window paths when free. Return the original tree and local IDs with each action.
Publish a document root as the graft host's child so traversal, cache and removal use the same edges.
Replacing a document invalidates its old paths and actions, even if the new document reuses its local IDs.
Follow focus into a document only through its focused host. A late update cannot recreate a removed host.

One worker owns the accessibility connection, its exported objects and its snapshots. The window sends owned
deltas in order and a copy of its screen position. The worker returns actions by value. It never sees a window pointer.
A pending action must pass through any newer deltas before delivery: a removal or edit can invalidate it.
Keep the notification attached to the pending action batch, even while the worker checks it. Re-arm it only
when the window tries to take the actions or the batch becomes empty.
Bound the mailbox in deltas. If a reader stalls, reject overflow before copying and pause publication.
Once the worker drains the queue, wake the window for a full snapshot. A delta after a gap has no valid base.
Detach signals the worker and transfers final cleanup to it. The window never waits for a reader to drain the socket.
An accepted update can precede bus registration. A test reader needs the assigned bus name before its first call.

The window owns keyboard activation. A control can retain logical focus while another window is active.
Queue native activation changes even when the widget diff is empty. Expose focused only on an active window's
control, never on the root used as the UI's no-focus sentinel. Refresh cache rows before announcing new focus.
Orca needs an embedded application and an active frame to accept a focused entry. Announce activation first.
On loss or close, withdraw focus before deactivation. Close the connection only after the window's destroy signal.

Keep one encoded cache row per public object. Start at the application and follow public children only.
Assemble GetItems on the connection owner. D-Bus also copies the body while framing it and can wait for socket space.
Finish each reply before publishing subsequent removals on that connection. A later request then sees the new rows.
Text runs describe offsets, not objects. Never copy an editor value into cache metadata. Only labels use their value as a name.
Publish changed rows after linking the patch and applying focus. A move can change a child's row without changing its snapshot.
Use index -1 for the application: only the registry knows its position among other applications.

A position belongs to a run and counts graphemes. AT-SPI reads Unicode scalars. UI Automation returns UTF-16
strings, but AccessKit moves TextUnit_Character endpoints by run character lengths. Convert at the boundary,
never by slicing at the supplied integer. Readers can inspect part
of a cluster, but a caret cannot divide one. Preserve anchor and focus separately. Resolve both against the
published runs before editing. Reject a selection if the editor text has changed. A new read sees the newest snapshot.
A reveal button changes only the display. Publish bullets with their own byte lengths, never secret text or word breaks.

The Windows test uses a surrogate pair before the selection and a combining mark inside it.
A successful Select only queues the request. Read a fresh selection through TextPattern and check the editor's
byte offsets after the client exits. A local range alone cannot prove that the window applied the request.

The Linux discovery test starts at the private registry desktop. Giving the client a bus name or object path
would hide a failed Embed. A selection succeeds only when the editor publishes it back to a separate libatspi client.
Build the real widgets on window events without presenting pixels. The first GPU frame can stall after publishing
the selection. In that case the window cannot process the next action before the cache test's deadline.

Orca tests a different boundary: which words reach its speech layer after a key press. Use a separate public
text fixture because the debug log includes full text. Require fresh speech for each step on a private desktop.
This cannot establish how the speech sounds or how well a person can use the editor.

Put the editor and Export in separate panel stacks. F6 and Shift+F6 must move focus through the frame.
Check the destination control in speech each time. A key echo cannot prove that the panel received focus.
On return, require the selected state as well as the editor role.
Then revisit Actions and close it with Ctrl+W. Focus must return to a live control in Document.
This tests removal of the focused control separately from cycling through two live panels.
Repeat the same route at 1.5 times the base font and row height with high contrast and no motion.
Keep the window size fixed. Enlarging the window with the text hides focus failures in constrained panels.

Two views can report the same export result. Share one task between both reports. Orca suppresses rapid
duplicates, so one speech line alone can hide a second AT-SPI announcement. The second export fails.
Count each outcome at the next completed focus event. Orca processes failures at priority 2 and
successes and focus at priority 3. A quiet interval gives no such guarantee.

The owner of an operation shares one announcement state across its views. Progress advances by tenths.
A terminal result closes the operation even between progress steps. Report failures through the window so a missing
notification service cannot lose them. Start a fresh state for a retry.
