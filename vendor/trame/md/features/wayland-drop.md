# A drop on a Wayland window

A drag over a window comes as a `wl_data_offer` with `wl_data_device.enter`, `motion`, `leave` and `drop`
(`src/platform/dragdrop_wl_linux.fm`). The protocol has rules a client breaks only once, because the compositor then
ends its connection. This file records them and how the toolkit keeps them.

## The life of an offer

- GTK advertises `DELETE` as a control target. Discard it when collecting the offer.
  Otherwise Trame can accept it as the first type or wait for data after reading the file list.
- Each `enter` names a new offer. The offer is destroyed at `leave`, after `drop`, or at once when `enter` names no
  window of ours. A window destroyed during the drag drops its reference; the offer still goes at `leave` or `drop`.
- At `enter` and at each `motion`, the app's answer (`dnd_answer`) gives `accept` (the first type, or NULL) and
  `set_actions` (the source's actions we take, and the one we prefer, or none). The preferred action is always one of
  the actions sent: `set_actions` raises `invalid_action` otherwise.
- The source's actions (`source_actions`) are kept for the offer that named them. A new offer starts with none: an old
  value made `set_actions` prefer an action the new source does not offer.
- Hyprland can send its only `wl_data_offer.action` before `enter`, even before the MIME types.
  Keep the choice with the pending offer. Only a matching `enter` transfers it to the drag.
  A later action replaces it, including zero. A new offer starts with no choice.
- The toolkit also tracks whether the last `accept` named a type.
- A queued enter reaches the application after the first negotiation. Send a changed answer from
  `drop_set_effect` to the active offer immediately. A pointer can stop inside the target and
  release without a second motion. Do not renegotiate after leave, during drop, or for another window.
- Use the client's latest keyboard modifiers for enter, motion and drop. A local file move needs
  the Ctrl state at release, even if it changed after the last motion.
- Escape during a local drag cancels the source before release. Some compositors deliver the key
  to the source and still send a drop. Refuse that drag even if the drop is already queued.
  Once the drop has occurred, let the transfer finish.
  The offer does not name its source. A private MIME tag identifies the connection and gesture,
  so a delayed offer cannot move files from a cancelled gesture or consume the next drag's data.
  If a toplevel is attached, keep its protocol objects until the compositor ends the gesture.

## The drop

- `finish` is allowed only when the last `accept` named a type and, from version 3, the compositor chose an action
  (`wl_data_offer.action` not none). wayland.xml calls `finish` in any other state the client error `invalid_finish`.
  Smithay posts it when no action was chosen.
- A compositor can send `drop` to a window that refused. Smithay does, when `set_actions` gave it a fallback action
  after an `accept(NULL)`. Such a drop is a leave for the app (`Drop_Leave`): no data is read, no `finish` is sent,
  and the offer is destroyed. The source then gets `cancelled`.
- When the drop was negotiated, the data is read, the app gets `Drop`, and its answer after `Drop` decides: `finish`
  when it takes the drop, only `destroy` when it refuses (a `drop_sync_set` callback can refuse at the drop).
  `finish` always comes before `destroy`, and no request follows `finish` but `destroy`.

## Refused

- `finish` on every drop, before the app sees it: the order the toolkit had until 0.360.1. It ended the connection
  after a refused drop.
- A refused drop delivered as `Drop`: the app would act on a drop it refused, and the source would hear `cancelled`.
