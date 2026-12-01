type: Fixed

**A rescue that starts while a console of the desktop runs.** When the boot console faults or the start policy stops while a console that the menu started still runs, the rescue starts its own console beside it and the machine gets its desktop back: a start policy is refused `Exists` only for a process that it asked for itself, or for a part of the system that runs.
