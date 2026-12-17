# Worker threads in test fixtures

A test thread keeps its interface mark after it builds a frame. Fixture setup and cleanup can need blocking calls on either side of that frame.
Run those calls on a fresh worker so the interface mark and the blocking counter stay intact on the test thread.
An inline callback or a guard reset hides the difference between fixture work and blocking work on the interface thread.

The test owns the callback data until the worker exits. Joining the worker before returning lets fixtures pass stack data and read results without atomics.
Use the worker's own context so its temporary allocations do not depend on the caller's context.
Keep assertions on the test thread. Do not join a worker from a frame or run work that needs the test thread to make progress.

Session artifacts follow the same rule. Read renderer pixels and build the failure tree on the test thread.
Pass the captured data to a worker for directory creation, PNG encoding and decoding, and file access.
Copy decoded pixels into test temporary memory after the join. The worker must not use the test's temporary allocator.
Failure artifacts use the same file operations as explicit saves. An artifact error must not trigger another failure capture.

The frame counter test injects a blocking notification without doing I/O. A real disk read stops the callback
at Formula's effect check before the session can count it. The effects fixtures check that rejection separately.
