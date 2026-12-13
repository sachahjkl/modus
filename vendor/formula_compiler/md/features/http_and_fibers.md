# Pure-Formula Fibers and HTTP Client/Server

`std:threads/fiber` provides portable stackful cooperative fibers with hardware and software fault isolation. `std:net/http` builds a hardened HTTP/1.1, TLS 1.3, and RFC 6455 WebSocket client and server on top of those fibers, `std:net/socket`, `std:net/tls`, and `std:net/websocket`, with zero C library dependencies.

## Purpose

- Replace external HTTP/WebSocket dependencies (`libcurl`) across Formula and Trame programs with pure-Formula code.
- Serve thousands of concurrent HTTP/1.1 keep-alive, SSE, TLS 1.3, and WebSocket connections on lightweight guard-paged fiber stacks instead of 2 MiB OS threads.
- Isolate per-request faults (`panic`, `assert`, bounds checks, null-pointer dereferences, stack overflows, and integer divide-by-zero) on both Linux and Windows so a single failing request returns `500 Internal Server Error`, reclaims its arena, and never terminates the server process.

## Fiber Design (`std:threads/fiber`)

- **Context switch**: x86-64 `#asm(...)` procedures save and restore callee-saved registers (`rbx`, `rbp`, `r12`–`r15`, `rsp`, `rip` on SysV Linux; plus `rdi`, `rsi`, and `xmm6`–`xmm15` on Win64).
- **Guard-paged stacks**: allocated via `mmap` + `mprotect(PROT_NONE)` on Linux and `VirtualAlloc` + `PAGE_GUARD` on Windows. Default stack size is 64 KiB, pooled and reused across connections.
- **Software fault isolation**: each running fiber installs a custom `context.assertion_failed` procedure. On `panic`, `assert`, or a failed check of the language (a bound, a division, `u.(T)`, `m.?`, `unreachable()`), it records the message and `Source_Place`, marks the fiber `.Faulted`, and switches directly back to the scheduler context without executing the trailing trap.
- **Hardware fault isolation**:
  - **Linux**: each worker thread installs an alternate signal stack (`sigaltstack`) and a `rt_sigaction` (`SA_SIGINFO | SA_ONSTACK | SA_NODEFER`) handler for `SIGSEGV`, `SIGFPE`, and `SIGBUS`. When a fault occurs inside an active fiber, the handler classifies the fault (including guard-page stack overflow vs access violation), stores the fault address, marks the fiber `.Faulted`, and rewrites `ucontext.uc_mcontext.gregs` to resume directly at the scheduler context.
  - **Windows**: registers a Vectored Exception Handler (`AddVectoredExceptionHandler`) for `EXCEPTION_ACCESS_VIOLATION`, `EXCEPTION_INT_DIVIDE_BY_ZERO`, and `EXCEPTION_STACK_OVERFLOW`. When a fault occurs inside an active fiber, the handler records the fault, rewrites `ContextRecord` registers to the scheduler context, and returns `EXCEPTION_CONTINUE_EXECUTION`.
- **Reactor**: non-blocking readiness polling via Linux `epoll` (`epoll_create1`, `epoll_ctl`, `epoll_wait`) with `eventfd2` cross-thread wakeup, and Windows `WSAPoll` / `std:io/poll`, paired with a deadline timer queue.

## HTTP Security & Protocol Invariants (`std:net/http`)

- A response head ends at the blank line. The caller chooses body framing from the headers, request method and status.
- The chunk reader borrows payload bytes from each input. Only a split size or trailer line needs persistent storage. The reader stops at the final blank line so the caller can detect extra bytes.

- **Smuggling rejection (RFC 9112 §6.3)**: reject any request with both `Transfer-Encoding` and `Content-Length`, duplicate differing `Content-Length` values, missing or multiple `Host` headers in HTTP/1.1, obsolete line folding (`obs-fold`), whitespace before `:`, bare CR/LF, NUL/CTL bytes, or chunk-size integer overflow.
- **Bounded resources**: enforce `max_header_bytes`, `max_header_count`, `max_uri_bytes`, `max_body_bytes`, `max_connections`, and separate `read_header_timeout`, `read_body_timeout`, `write_timeout`, and `idle_timeout` deadlines to defeat Slowloris attacks.
- **Per-request arena**: each HTTP request runs with a dedicated arena reset between keep-alive requests so steady-state memory stays flat and faulted fibers leak no request memory.
- **Client**: `Http_Client` adds keep-alive connection pooling, bounded redirect following with cross-origin credential stripping, transparent gzip/deflate decoding, streaming uploads, and RFC 6455 `ws://` / `wss://` WebSocket client connections.

## Refused Alternatives

- **One OS thread per connection**: 2 MiB default stack per thread exhausts memory under thousands of idle keep-alive/WebSocket clients and lacks clean per-request fault recovery.
- **State-machine callbacks everywhere (stackless coroutines)**: forces handlers, routers, TLS handshakes, and WebSocket loops to split across manual state enums; stackful fibers keep straightforward blocking-style handler code while still multiplexing on `epoll`/`WSAPoll`.
- **External `libcurl` / `openssl` / `libuv`**: breaks Formula's zero-C-dependency freestanding and cross-compilation story.
- **HTTP/2 in this pass**: HPACK and binary stream multiplexing add large surface area; HTTP/1.1 + TLS 1.3 + WebSocket covers current needs and is fuzzed thoroughly first.

## Fuzzing Strategy

A deterministic, seedable SplitMix64/Xoshiro fuzzer (`tests/http_fuzz_test.fm` and `formulatool fuzz --http`) exercises:
1. Pure wire parsers (`parse_request`, `parse_response`, `decode_chunked`, `Sse_Parser`, `websocket_decode_frame`, `parse_url`, `query_next`, cookies) with structured mutations, smuggling payloads, truncation, and overflow cases.
2. Live loopback fiber `Http_Server` fault injection: slow-trickle 1-byte reads, half-closed sockets, malformed frames, and handlers triggering `panic`, `assert`, bounds failures, and null-pointer dereferences while concurrent valid clients verify uninterrupted `200 OK` service.
