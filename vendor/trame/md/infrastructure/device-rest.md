# The device at rest

A program whose windows are all hidden (a tray program: cliche, papier) kept its graphics device. NVIDIA's Linux driver
then runs a thread of its own that wakes about 220 times a second (`pthread_cond_timedwait` every 10 ms in
`libnvidia-glcore`) as long as a Vulkan device exists: measured with strace on house-desktop, cliche hidden. The
program's own threads slept; the driver's did not. The only way to stop that thread is to have no device.

## The constraint, reduced

- No window shows, so no frame needs the device.
- The program keeps its renderer, its draw context, its texture handles, its pictures: everything a frame takes, the
  next frame takes again. Nothing the program holds may change when its device goes.
- The next frame of a shown window needs the device again, soon: a person pressed a shortcut and waits.
- The renderer already has a state with no device: the **CPU stage** of a start ([cpu-first-frames.md](cpu-first-frames.md)).
  Every call of the renderer that a program makes is safe there (textures and heaps on the CPU, no target, no frame on
  the GPU), and its end moves the textures and the heaps to a device.

So the rest is the CPU stage again, entered from a running renderer.

## Decisions

- **`render.rest(r, others)`**: the device, the adapter, the instance and every surface go. The renderer's own window and
  each Surface of `others` (the program's other windows) lose their surface; their state (size, formats, present
  statistics) stays in their Window_Target. The texture slots stay (kind, size); their GPU objects go. The renderer
  is then in the stage (`cpu.active` and `cpu.resting`), with `lost` set: a call that does not ask the stage first (a
  readback, a capture, a canvas) sees a lost device, as it already must. False: the backend has no rest (below), or the
  renderer has no device (in the stage already). `render.resting` and `render.has_device` say where it is.
- **`device_generation` moves at the rest, not at the wake.** A frame builds before its `frame_begin`: an owner that
  looks at the generation in its build, and `draw.begin_frame` that resets its glyph pages, must see the change in the
  wake's frame, before the device comes. When the change came with the device (in `frame_begin`), the first frame after
  a wake drew its text and its pictures from empty textures. Their uploads in that build go to the stage's CPU copies;
  the end of the stage uploads them. `heap_generation` moves at the rest too: the heaps are emptied, the pictures upload
  again.
- **A CPU copy only of what is written during the rest.** A texture made before the rest has no copy. Its first write
  during the rest makes one, zeroed: memory the kernel gives only as it is written. Refused: a readback of every texture
  at the rest. It doubles each texture in memory for as long as the program rests (cliche's thumbnails, a picture cache
  of 96 MB), and the owners must upload again after a real device loss in any case.
- **The wake is the end of the stage, on the device made early.** `render.wake(r)` starts `preload_device` (a thread)
  and does not wait. The next `frame_begin`, or the next `surface_init`, ends the stage: it takes the device made early
  (it waits for its thread when it is not done), else makes one; then the current window's surface when that window
  shows, the shaders, the texture objects with their CPU copies, the heaps' copies, the application shaders. The
  pipelines are made as at a start (the pre-warming thread, and the first two made with the device). The other windows'
  surfaces are made when each is used (`swap_gen`), as after a recovery. From the device made early the renderer takes
  the device and what was made on it; its own window state and its tables stay.
- **No CPU frame at a wake.** The stage of a start shows its first frame on the CPU, on the window `init_window` was
  given. A wake can come in any of the program's windows, and the renderer knows the platform window of none: the wake
  waits for the device. Measured below. A CPU frame at a wake is in ROADMAP.md, Later.
- **A hidden window is a state of its Window_Target** (`hidden`): set by `surface_drop`, cleared by `surface_remake`.
  A window hidden on Wayland has no surface any more: its handles name a destroyed `wl_surface`, and a surface made on
  them aborts the process. On Windows, a hidden window also drops its Vulkan surface when the Vulkan fallback is active,
  so `hide_window` and `show_window` bump `Window.shown_again` as X11 and Wayland do; `host_frame` then calls
  `surface_remake`, which clears `hidden`, recreates the Vulkan surface, restores `surface_handles` and `hwnd` when in
  the CPU stage, and resets `frame_ready` and `presented_full` so the first frame after showing always draws and presents
  full. The end of the stage, and a Surface refreshed after a new device, make no surface for a
  hidden window; `surface_remake` makes it when the window shows. (Before, only the stage of a start knew it, as
  `cpu.hidden`, which this replaces.)
- **Where the CPU stage is** (`CPU_FIRST`): Linux on Vulkan, and Windows builds that include Direct3D 12 (including when
  runtime selection chooses Vulkan). A Direct3D 12 rest waits for the queue, lets the other windows' swap chains, the
  canvas's pools, the read-backs, the heaps and the device go, and keeps the texture slots. `cpu_stage_begin` records
  `hwnd` alongside `surface_handles`, and `d12_rest_end` recovers `hwnd` from `surface_handles` if needed and clears
  `lost` before creating pipelines, remaking the swap chain and uploading the stage's textures and heaps (matching
  `vk_rest_end`), so a tray program started hidden (`--hidden`) that rests before its first frame still wakes with a
  windowed swap chain and uploaded textures. A Windows build compiled for Vulkan only does not rest. The measured cost
  is a Linux driver's; an idle Windows device's is not measured (ROADMAP.md, Later).

## The host rests by itself

- **When.** No window of a Shared has been visible for `Shared.rest_after` (0: `REST_AFTER_DEFAULT`, 30 s; negative:
  never). Hiding a window and showing one again soon (cliche's overlay, then its editor) costs no device: 30 s is far
  longer than such a gap, and short against a tray program's hours. A zero that means the default, and not "off": a
  Shared is a zeroed struct of the program, and the program that says nothing gets the rest. `host.rest(&shared)`
  rests now, for a program that knows better.
- **The thread's wait measures the time.** A program whose windows are all hidden does not call the host: cliche waits
  on its anchor (`platform.wait_event(anchor, 0)`), papier on its hidden window. A timer in `hosts_wait` never ran. So
  the platform's wait carries one deadline per thread (`platform.wait_deadline_set`): every `wait_event` on that thread
  sleeps no longer than the deadline, and the first wait that ends past it calls its procedure, once. `host_hide` of the
  last visible window sets it; `host_show` and `host_close` clear it. The procedure runs between frames only (the
  thread's frame gate is Idle), on the interface's thread, where the renderer lives. Refused: a timer thread that rests
  the renderer (the renderer is not thread-safe, and a lock on each of its calls for this is too high a price); a call
  in each program's loop (every tray program would need it, and none would think of it).
- **The wake.** `host_show` on a resting Shared calls `render.wake`: the device is made on its thread while the window
  maps and the loop turns; the window's first frame takes it.

## The owners of textures

A recovered device, and a wake, give each texture back empty, in the same handle. An owner that keeps a texture across
frames must upload its pixels again when `Renderer.device_generation` changes. Several did not: the program's logo, a
menu's icons, the setup's marks, the file picker's preview, the mark editor's picture and its blurred copies, the
thumbnails and the picture cache. Each drew nothing after a recovery: a latent bug that the rest makes daily.

- **`render.Kept_Texture`**: a texture whose owner keeps the pixels. `kept_texture(r, &k, pixels, w, h)` makes it at its
  first call, uploads the pixels again after a new device, makes it again on another renderer; `kept_release` lets it
  go. The owner keeps its pixels as it likes (a program's constant, its heap); the helper keeps the handle, its renderer
  and the generation it was filled on. A new device keeps the handle: a value that copied it (`setup.Logo`) stays valid.
- **An owner that dropped its pixels asks again.** The thumbnails and the picture cache free the pixels once uploaded
  (their budget is the GPU's). At a new generation they drop their textures, and their entries are asked again: the
  next build asks, the chores decode again. Refused: a CPU copy of each (the memory twice).
- **Who did it already**: `trame:draw`'s glyph pages (`draw.begin_frame`), the licence card's textures
  (`licence_card_kept.fm`), a staged upload (`render.Upload`), a LUT (`draw.lut_texture`: the program's, as said
  there).

## Measured

Lavapipe, house-desktop with a load average of 44 to 56 (other builds ran), `tests/rest`, four runs:

| step | time |
| --- | --- |
| `render.wake`, then the frame that ends the rest (text, logo, a menu with an icon, a picture) | 361 to 668 ms |
| of which: the device made early, waited for | 52 to 110 ms |
| of which: the first two pipelines, made on the device's threads and waited for at the first draw | most of the rest |
| a start's first frame of the same scene (`session.start`), for comparison | 484 to 1094 ms |
| `host_show` of a hidden window to its first frame drawn (a label) | 474 to 1349 ms |
| the frame after the wake's | 2.1 to 3.6 ms |

The wake costs about what a start's first frame costs: the device and the compiles of the pipelines. NVIDIA keeps its
compiled shaders on disk, where lavapipe compiles them again. A CPU frame at the wake, or the pipelines of before the
rest made on the wake's thread, would hide it (ROADMAP.md, Later).

The wakes of a resting process are not measured here: lavapipe has no driver thread that wakes. NVIDIA's are the reason
for the work; measure them with `strace -f -c -p <pid>` on cliche hidden for longer than `rest_after`.

Before the fix of the owners, the frame after a rest and the frame after a recovered loss each differed from the frame
before in 6 809 pixels (the logo, the menu's icon, the picture); after it, in none.
