# The chores: one pool per process, restartable

`ui.chores()` is the process's pool for work the interface must not wait for (`ui.task`, `ui.open`, the system's file
dialogs, the picker's reads). `ui.chores_stop` ends it at a program's end.

## Decisions

- **A read belongs to its listeners. An operation belongs to the application.** Closing the last view
  must not cancel a copy. Keep the operation registry on the owner thread. Workers post progress snapshots
  with an attempt token. Only the owner translates a successful cancellation request into a worker signal.
  Cancellation stays pending until the worker reports an outcome. A commit can still succeed.

- **Share only in-flight reads.** One state owns a map from a caller's full resource key to a read.
  Include account, revision and parameters in the key. Each subscriber owns its slot. A reply is borrowed
  until its callback returns. Remove the key before callbacks so a refresh starts a fresh read.
- **Cancellation belongs to the last subscriber.** Detach on the UI thread. The worker observes only an
  atomic cancellation flag. The last detach removes the key immediately. The worker and registry hold
  separate references. A dropped post releases its data without touching the registry. Never join a dropped result.
  Queue overflow and shutdown use the same disposal path. Only the task knows how to release its envelope.
  Forwarding that pointer to a program's generic drop callback leaks the ticket and can free the wrong type.
- **Promote without duplicating.** A visible subscriber marks queued work urgent. A worker checks the flag
  when it chooses a job. After eight urgent selections, take one waiting ordinary job.

- **A slot owns the right to deliver, not a worker.** Opening Designer project B supersedes the pending
  read of A. Both can finish, but only B can replace the current project. Check before starting work and
  again on the interface thread, because A can already be in the queue when B starts. Never cancel writes
  this way. Invalidating a callback cannot undo a disk write.
- **Keep the ticket independent of the owner.** Each request and its slot hold one reference each. Closing
  the owner invalidates the ticket and drops the slot reference without waiting. The worker never reads
  the owner. A view keeps separate slots per purpose and posts to its original owner across window moves.
  Close invalidates all slots even if the answer record survives. Reopening the same instance creates new tickets.

- **A stop retires the running pool; the next use starts another.** The first version started the pool once
  (`sync.Once`) and kept a `stopped` flag for good. A process that ran a second app after the first ended (a program's
  tests: galerie, feuille, papier; a window opened after the last closed) then lost every task: `ui.task` called
  `lost` at once, `ui.open` did nothing, a file dialog never answered. Nothing in an app's end may change what a later
  app of the process gets.
- **A stop refuses until it ends; only then is the pool retired.** The stop drains the pool: the chores still running
  end, those waiting run. A chore that asks for another meanwhile (a plugin's channel, a chain of reads) gets the
  stopping pool and a refusal, as before the restart existed. Retired at the start of the stop, the ask started a new
  pool whose work ran after the program had ended. A second stop during the first returns at once.
- **A retired pool's struct is never freed.** A thread may have taken the pointer from `chores()` just before the
  stop; its `tasks.add` then reads a pool that is stopping and answers false (the task's `lost` runs). A bounded stop
  that ran out of time leaves its threads running on that struct. One small struct per stop, at most one stop per
  app, is the price.
- **Refused: a pool per State.** A program with many States (windows, views) would hold threads per window, and a
  task's work does not belong to a window. Refused: a count of owners that stops the pool at zero: a program that
  calls `chores_stop` means its end, and a later app is a new start.

## The test that breaks it

`tests/post/task_test.fm`, `a_task_after_an_app_that_stopped_the_chores_answers`: two apps in turn in one process,
each stops the chores as a program ends; the second's task must answer.
`a_chore_that_asks_for_more_while_the_chores_stop_is_refused`: a chore running at the stop asks for one more; it must be
refused and never run.
