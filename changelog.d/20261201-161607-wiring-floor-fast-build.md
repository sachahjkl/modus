type: Fixed

**The floor of a start holds the page tables of the boot image**: the root service adds to the floor of each start that gets the boot image the page tables of its mapping, at the size of the image that runs, with the rings and the regions of the parts of the system that get it (wiring, principals, disk_processes, powerbox). The fast build no longer fails each machine part that starts wiring with a peak past its floor.
