type: Added

**Modules that run once on a machine say so.** A module description can state `processes = .One_On_The_Machine`, and the root service then refuses a second start of that module from any asker while one runs. `remote` and `remote_display` state it, so the rescue keeps a `remote` that the menu started and counts its row as present, in place of a second `remote` that took the front and stopped on its port.
