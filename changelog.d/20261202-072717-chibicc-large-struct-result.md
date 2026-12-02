type: Fixed

**chibicc returns a struct of more than 16 bytes correctly**: the C compiler gave the caller the address of the value in the dead frame of the callee, so a large struct passed straight to another call, as in `f(g(), x)`, lost its bytes past the first 16; it now returns the buffer of the caller, as the ABI says, on modus and on the host.
