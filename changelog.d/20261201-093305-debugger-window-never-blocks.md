type: Changed

**A debugger window that never blocks.** The window of the debugger calls the service on a worker thread, with the 60 s hang bound on each call, so it draws and takes keys while the service is slow or stopped; a key pressed during a call waits its turn. Each refusal shows as the sentence of its error record, in place of a code. With no process attached, the window lists the processes that it can debug, which the root service gives through the new export debugger.processes, and a click attaches. After the service stops, the window opens a new connection by itself.
