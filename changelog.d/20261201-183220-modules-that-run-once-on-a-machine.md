type: Added

**Modules that run once on a machine say so.** A module description can state `processes = .One_On_The_Machine`, and the root service then refuses a second start of that module file, from any asker and under any nickname, while one runs: the console says that another process runs it, and the menu writes one line. `remote` and `remote_display` state it. Before the rescue start policy starts, the root service stops such a process, so the rescue starts its own `remote` in place of one bound to the desktop that it replaces.
