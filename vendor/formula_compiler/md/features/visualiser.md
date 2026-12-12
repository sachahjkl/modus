# Graphical compilation visualiser

## Purpose

A graphical program in Formula that runs **live inside `#run`** under `formula build --impure examples/visualiser`, driving a real target workspace through `compiler.message_next` while rendering compilation phases, modules, declaration units, code-generation sizes, and an interactive concurrent animation in a native OS window.

## Design

- **Live compile-time execution via `--impure` native `#run`.** When run with `formula build --impure examples/visualiser`, Formula JIT-compiles the visualiser's `#run` graph to native x86-64 under strict W^X, binds `base:compiler` (`workspace_begin`, `message_next`, `declaration_module`, `code_add`, `procedure_*`, `output_*`) directly to the in-process compiler, and executes OS windowing natively while compilation is in flight ([metaprogramming.md](metaprogramming.md), "Opt-in `--impure` native `#run`").
- **Any target project via `--define TARGET=<path>`.** Defaults to `target/app.fm` (a 4-module sample project with multi-round `code_add` synthesis at `Typechecked_All`). Passing `--define TARGET=<path>` points the live visualiser at any Formula file or module folder.
- **One shared pure-Formula 2D framebuffer (`std:media/canvas`).** `library/media/canvas/canvas.fm` draws into a 32-bit `0x00RRGGBB` pixel surface with clipping, primitives, and a 5x7 ASCII bitmap font. Both X11 24-bit `ZPixmap` and Windows 32-bit top-down `BI_RGB` DIBs consume this layout directly.
- **Two dependency-free native window hosts selected by `compiler.HOST_OS`.**
  - **Linux (`examples/visualiser/src/host_linux/`)**: speaks raw X11 over a Unix domain socket (`/tmp/.X11-unix/X<N>`) through `std:sys/linux`, reading `DISPLAY` and `XAUTHORITY` (MIT-MAGIC-COOKIE-1) from `/proc/self/environ`, sending `CreateWindow`, `CreateGC`, `MapWindow`, and striped `PutImage` requests, and polling X11 keyboard and pointer events. Zero Xlib, zero C library.
  - **Windows (`examples/visualiser/src/host_windows/`)**: uses `std:sys/windows` (`kernel32.dll`, `user32.dll`, `gdi32.dll`) bound dynamically by `--impure` native `#run`, registers a native `proc "win64"` window class, pumps `PeekMessageW`, and blits via `StretchDIBits`. Zero MSVC, zero external linker.
- **Artificial slow mode and live interactive concurrent demo.** `--define SLOW_MS=<ms>` (default `45`) spaces each `compiler.message_next` step so a person can watch compilation unfold in real time (`Space` pause, `R` live recompile of the workspace, `Up`/`Down`/`+`/`-` adjust delay, `Esc`/`Q` quit). A 60 FPS interactive orbital wave field runs concurrently inside the same window, spawning colored pulse rings as each live compiler message arrives and reacting to pointer movement and clicks.
- **Deterministic headless verification.** `formula build --impure --define HEADLESS=1 --define SLOW_MS=0 examples/visualiser` executes the entire live `#run` native JIT + `compiler.message_next` + 960x600 `std:media/canvas` rendering pipeline without opening any OS window, verifying module coverage, phase progression, and pixel checksums on both Linux and Windows CI.

## Refused forms

- **Two-step record-then-replay binaries.** Baking a trace at build time and replaying it later in a separate executable hides live compilation; `--impure` native `#run` runs the real visualiser live during compilation while keeping pure builds deterministic by default.
- **Linking Xlib, SDL, or GLFW.** Raw X11 over `AF_UNIX` and Win32 `StretchDIBits` keep the entire stack pure Formula.
