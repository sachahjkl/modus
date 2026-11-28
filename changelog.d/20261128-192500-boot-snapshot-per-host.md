type: Fixed

**The boot snapshot of the machine tests is captured on each host.** A snapshot that an AMD machine captured made each `main_*` part fail on an Intel machine, because QEMU cannot restore the processor state of another vendor. Nix now captures the snapshot on the machine that runs the parts, and never takes it from the binary cache.
