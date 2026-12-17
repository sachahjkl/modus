# GPU backends of our own: Vulkan and Direct3D 12

The renderer reaches the GPU through backends of our own, written in Formula against the APIs directly. Vulkan is the
renderer on Linux, the only one there (step 5 for Linux, below). Direct3D 12 is Windows' renderer (step 5 for Windows);
Direct3D 11, its HLSL translation and the Windows-only DXBC step (`shaders.yml`) are gone. WebGPU through wgpu-native
was the renderer of Linux before Vulkan, and is gone.

## Why

- **The renderer is ours down to the GPU.** A 2D renderer with a dozen pipelines, one target change per pass and a few
  kinds of resources needed a small, fixed part of what wgpu offered. The rest was a dependency we pinned, downloaded, and
  debugged through (the `discard` compiled by DXC on WARP; the depth pipelines that held the device).
- **What wgpu-native did not give**: a pipeline cache (`VkPipelineCache`, `ID3D12PipelineLibrary`): our start's cost
  is compiling pipelines; incremental present on Wayland (`VK_KHR_incremental_present`): the partial redraw stops at
  the swap chain there; the choice of the shader compiler: DXIL compiled offline, never FXC or DXC at run time.

## The boundary

`frame_walk.fm` decides the order of a frame: batches, target changes, the partial redraw's cut, scissors, Slug's
split. It is parametric over the backend's submit type (`D12_Submit` or `Vk_Submit`) and dispatches its `walk_*` steps at
compile time with zero runtime overhead per batch. A backend implements those steps and the `api.fm` calls (device,
textures, surfaces, present, capture, read-back, video, application shaders, GPU times).

`RENDER_BACKEND` (`TOOLKIT_RENDER`) controls which backends are compiled into the binary: `"auto"` (Windows' default:
compiles both Direct3D 12 and Vulkan, `HAS_D3D12` and `HAS_VULKAN`), `"d3d12"` (Windows, Direct3D 12 only), or `"vulkan"`
(every other system's only backend, and Windows' when requested). On single-backend builds, the other backend is eliminated
at compile time. On Windows `"auto"` builds, each `Renderer` records its chosen `backend` (`Backend.D3D12` or
`Backend.Vulkan`) and dispatches through it. `backend_choose` probes Direct3D 12 at startup and falls back at runtime to
Vulkan when Direct3D 12 cannot run Shader Model 6.9 and `vulkan_can_draw` succeeds.

## Decisions

- **Vulkan 1.3 core, the modern subset.** Dynamic rendering (no render pass objects), synchronization2 (one barrier
  call per target change), push descriptors for each batch's few bindings and a descriptor set of textures indexed in
  the shader. Every device we draw on has them: NVIDIA (house-desktop), lavapipe (CI, tests), AMD and Intel's Mesa.
- **Direct3D 12 with the same shape**: one root signature (constants, tables of the frame, a descriptor heap of
  textures), enhanced barriers where present, else legacy transitions.
- **Memory: a few heaps, no general allocator.** Upload rings per frame in flight (host-visible, coherent), device-local
  textures and tables in blocks; a texture's lifetime is the renderer's handle's, freed after its last frame retires.
- **Two frames in flight**, a fence each. A frame's uploads, tables and constants live in its ring until its fence.
- **Shaders compiled offline, embedded.** The source is Bento; `tools/shaders` writes one SPIR-V and one DXIL blob per
  entry point with Shokado, the same on every system, and the backends' descriptor layouts follow Shokado's numbering (set 0
  constants and storage, set 1 textures, set 2 samplers): [shaders.md](shaders.md). No shader compiler runs in a program.
- **The pipeline cache on disk**, in the program's state folder, keyed by the device and the driver's version and
  the shaders' hash; a stale or foreign cache is ignored, never trusted blindly.
- **Surfaces**: `VK_KHR_wayland_surface`, `VK_KHR_xlib_surface` / `xcb`, `VK_KHR_win32_surface`; Direct3D 12:
  `CreateSwapChainForHwnd`, and `CreateSwapChainForComposition` for a translucent window (DirectComposition, as
  today). Present modes as the preferences ask (vsync, tearing); a swap chain out of date is made again.
- **Device loss** is the same machine as today (`Renderer.lost`, recover, the `lifecycle` tests): `VK_ERROR_DEVICE_LOST`
  and `DXGI_ERROR_DEVICE_REMOVED` lead to it.
- **No GL fallback.** wgpu's GL backend served a Linux with no Vulkan driver. Mesa ships lavapipe, its software Vulkan,
  in the same package as its drivers of graphics cards (`mesa-vulkan-drivers`), and everywhere it ships GL:
  `vk_device_rank` takes it when there is no GPU. A GL path would be a second renderer to test for the machines that
  have neither; the no-graphics sentence asks for that package (no-graphics.md).
- **Validation is a test's failure.** Tests run with `VK_LAYER_KHRONOS_validation` (lavapipe) and the Direct3D 12 debug
  layer (WARP); a message of either fails the test that made it.

## The steps

1. **Vulkan, beside wgpu** (`TOOLKIT_RENDER=vulkan`): device, offscreen target, the frame's walk, textures, read-back.
   The pixel suites ran on it in the Linux job beside wgpu's.
2. **Vulkan windows**: swap chain, present modes, partial redraw with incremental present, latency, a second window.
   Test programs for house-desktop: the examples and two programs built with it.
3. **The rest of the backend's surface**: video planes, application shaders, GPU times, the pipeline cache, the
   device at rest (render.rest, device-rest.md: wgpu only until then, REST_SUPPORTED).
4. **Direct3D 12**, the same steps, on WARP in CI and the Windows VM.
5. **Vulkan and Direct3D 12 become the defaults**; wgpu-native, Direct3D 11, naga at run time and `shaders.yml` go.
   Done: Vulkan is Linux's only renderer, Direct3D 12 Windows' default, and wgpu-native and Direct3D 11 are gone.

## Step 1 as built

`vk_core.fm` and `vk_frame.fm`, offscreen renderers only. Where it differs from the decisions above, or decides what they
leave open:

- **Every image is in the GENERAL layout** from its creation (zeroed then: what is never written reads transparent). No layout is tracked; a
  command that follows another waits for it by one global barrier (`vk_barrier`). Desktop drivers pay little for GENERAL;
  a swap chain image (step 2) has its own PRESENT transitions.
- **Textures are pushed per batch**, not indexed: the shaders bind named textures (`atlas`, `image`, `backdrop`, Slug's two),
  so set 1 is a push descriptor set of five sampled images. The samplers are immutable, in set 2, one set made with the device
  and never pushed (lavapipe on Windows sampled nothing through an immutable sampler of a push set). An indexed table would be
  Bento's bindless heaps; until then descriptor indexing is not asked of the device.
- **One allocation per image and per heap**, device-local; the rings are the only blocks. The blocks of the decision above
  come when an application's count of textures nears `maxMemoryAllocationCount`.
- **The frame's tables live in its ring**, bound where they are written: no buffer of tables is kept, and every instance is
  written each frame (no dirty-range diff, which only paid off for a device-local copy).
- **Commands go into one open command buffer** per frame slot from the first upload; `frame_end` submits it. A read-back
  submits what is open and waits; a poll submits it and never waits.
- **Partial redraw** draws into the offscreen image in place (it keeps the last frame), cut to the region and cleared there by
  `vkCmdClearAttachments`: no kept target and no copy, what a swap chain with incremental present will do too.
- **Validation**: `TOOLKIT_VULKAN_VALIDATION=1` turns the layer on (message limit off). The layer speaks on the thread whose
  call made the message; the backend says the messages as `log` errors in that thread's context when its call returns, which
  fails the test running there.

## Step 2 as built

`vk_window.fm` and `vk_surface_linux.fm`: Linux's windows, Wayland and X11 (XCB).

- **A window draws into a frame image of its own, kept from frame to frame**, as an offscreen renderer does; `frame_end` draws
  it into the image the swap chain gives and presents that. Partial redraw, capture and read-back are then one path for both,
  and a frame of a region rasterizes the region alone. The pass costs the GPU a read of the frame each present; buffer age
  (drawing the union of the regions an image missed) would spare it, at the price of a region per image of the swap chain.
- **The frame goes into the swap chain image by a draw, never by a transfer**: a full-screen triangle that loads each texel
  (`mip.bento`'s `ps_copy`, which wgpu used for the same reason), into a render target view of the image. The swap chain has the
  frame's own format, so the texel loaded is the texel stored, and its images are render targets only.
- **A resize never releases a window's size-dependent image**: the frame image, its side image (damage verify) and the depth
  image are allocated larger than the window (`vk_frame_allocation`, one rule for all three) and drawn in their top-left part,
  the window's size: render area, viewport and scissor are the window's, `ps_copy` loads that part. A shrink keeps the
  allocation. A growth past it allocates, per axis, `max(asked, 1.5 × current)` rounded up to 256, and the old image waits on the
  garbage list until its last submit has run and `VK_RETIRED_PRESENTS` presents more have been made (the swap chains' margin).
  The renderer does not know the output's size, so the allocation follows growth alone; on a larger output it follows at the
  next growth. Damage rectangles and present regions are in window pixels, clamped to the window. An offscreen renderer
  keeps the exact size: no present engine reads its images. Cost: a window opened at 3840 × 2160 holds 3840 × 2304 (BGRA8:
  35.4 MB instead of 33.2 MB); measured on house-desktop, a window grown from 1600 × 1000 to 3840 × 2100 holds 4352 × 2304
  (40.1 MB instead of 32.3 MB, +24 %), depth the same ratio. At most 1.5 × each axis, plus the rounding.
- **Why**: on NVIDIA (595.71, RTX 4070 SUPER, ShojiWM on DRM), repeated resizes that shrank the window faulted the GPU: Xid 13,
  an MMU fault in a shader warp (earlier builds showed Xid 109, a context switch timeout, then a lost device). Validation,
  synchronization validation and GPU-assisted validation were silent; robust buffer and image access changed nothing. Keeping
  every freed frame image alive stopped the fault, keeping any other freed object did not, and a few microseconds of CPU work
  in the resize hid it: something (the driver at present, or its own work) still reads a released frame image after our
  fences say done. The fix removes the class, not the instance: no size-dependent image is released while the window lives
  and presents, except one outgrown, which waits for presents as a retired swap chain does. Refused: `vkCmdCopyImage` into a
  `TRANSFER_DST` swap chain (it faulted the same way; the draw alone did not end the faults); a frame image freed at its
  serial (the fault).
- **The present names the region** (`VK_KHR_incremental_present` when the device offers it): the compositor composes only it.
- **Vulkan acquires the image at `frame_end`**, after the damage decision. A frame with no damage leaves the swap chain free to
  follow a resize before the next present. An explicit `wait_for_frame` still reserves an image early. An unchanged frame can keep
  that reservation, but a resize invalidates it if the next frame needs a different size.
- **Semaphores and acquire fences**: an acquire signals both a semaphore and a fence from a ring; the semaphore is reused once the
  submit that waited for it has run, and the fence ensures the presentation engine finished signalling before teardown. The submit
  signals the image's own present semaphore, waited on by its present. Before `vk_submit` signals `present_sems[image]`, the backend
  waits on that image's prior present fence (when `swapchain_maintenance1` is active) or on the acquire fence (without it) so a
  present semaphore is never reused while an earlier present still waits on it. A failed present discards its fence instead of
  leaving an unsignalled fence that would time out on teardown.
- **A swap chain made again is retired, never destroyed at once**: made with `oldSwapchain`, tagged with its owning `surface` and
  `window_id`, then the old one, its semaphores and its present fences wait on the device's retired list until the last submit that
  used them has run and their presents are done. A present carries a fence (swapchain maintenance 1, where offered) that says so;
  without one, a retired swap chain goes `2 × VK_MAX_SWAP_IMAGES` presents of its own window later (per-window `presents` counter,
  used for outgrown sized images too so one busy window never collects another window's resources early). Before
  `vkDestroySurfaceKHR`, every retired swap chain matching that surface is collected and destroyed. `vkDeviceWaitIdle` is no answer:
  an idle queue says nothing of the presentation engine, which may still wait for a present's semaphores (NVIDIA's Wayland WSI does,
  and lost the device when a resize destroyed them). If a resize invalidates an explicit reservation, the acquire fence proves
  that the semaphore signal is complete. Vulkan retires the old chain without presenting its unused image.
- **Per-window capture buffers**: each window's Vulkan capture host buffer (`capture_vbuf`) lives in `Vk_Window` and retires through
  `Vk_Garbage`, so device teardown releases every window's capture buffer before `vkDestroyDevice` and an in-flight capture on device
  loss is never freed while the copy command runs.
- **Every command buffer starts with the global barrier**: on one queue, submission order orders the start of commands, not
  their memory, so a submit's first command waits for what the earlier ones wrote and read (synchronization validation).
- **Present modes**: FIFO for vsync (a mailbox on Wayland, which the window paces on the compositor's word),
  IMMEDIATE or MAILBOX for no wait. A change of mode, of size, of a see-through window's alpha, or a swap chain out of date or
  suboptimal makes the swap chain again before the next acquire.
- **A second window** is a `Vk_Window` on the heap, exchanged whole by `surface_use`; the device lists them, so a recovery and a
  destroy release every swap chain before the device. A recovery keeps the surfaces (the instance's).
- **The device made early** (`preload_device`) makes, on its thread, the shaders and the first frame's two pipelines: a window's
  frame format is the frame image's, known before the window.
- **The CPU first-frame stage** is kept: its end makes the window, then gives the textures and heaps their GPU objects.
- **No latency object**: `wait_frame_slot` returns at once; the frame statistics come from the compositor's answers
  (`present_done_estimate`, `vk_present.fm`).

## Step 3 as built

`vk_profile.fm`, `vk_video.fm`, `vk_app.fm`, `vk_pipeline_cache.fm`, and the Vulkan side of `rest.fm`.

- **GPU times**: a timestamp query pool of `GPU_QUERY_FRAMES` slots, written in the frame's command buffer (`vkCmdWriteTimestamp2`):
  the submit's start, one after each step (a target's draws, a clear, a copy, a filter pass), the end. A slot is reset in the
  command buffer that writes it, and read `GPU_QUERY_FRAMES` timed submits later with `vkGetQueryPoolResults` without the wait
  flag: the CPU never waits, a slot not ready is read later. Supported when the queue family's `timestampValidBits` is not 0;
  ticks become milliseconds by `timestampPeriod`. The steps and the profile are `gpu_profile.fm`'s, shared with Direct3D 11.
- **Video planes**: the planes come from memory (I420, NV12, and P010 / I420_10 when the device samples 16-bit normalized
  formats), each an image of its own kept between pictures (made again when its size or format changes, the old one through the
  garbage list), written through the frame's ring, then `video.bento` (its SPIR-V beside the others) draws the picture into the
  target's level 0 in the open command buffer; the target's mips are drawn before it is next sampled. A decoder's texture
  (`gpu_texture`) is refused: no Direct3D 11 device to share it with.
- **Application shaders**: a program's Bento module `app`, linked with `app.bento`'s `ps_app` ahead of time by Shokado (`./build/shaders_tool
  app <name> <file.bento> <dir>` writes `<name>.spv`, `<name>.dxil` and `<name>.sha256`), given as
  `App_Shader_Desc.spirv`, refused when the SHA-256 of its sources differs; the vertex stage is the frame's `vs_main`. Set 0 is the
  frame's tables and the parameters' table (binding 10), allocated at most once per submit and reused across all app draws via
  dynamic offsets; set 1 the four textures (bindings 5 to 8), pushed; set 2 the samplers. One pipeline per target format and blend
  mode; destroyed app pipelines retire through `Vk_Garbage`.
- **The pipeline cache**: one `VkPipelineCache` per device, loaded from disk only off the UI thread: synchronously when created on
  the early-device worker, or asynchronously on a background thread and merged via `vkMergePipelineCaches` (when prewarm is idle)
  when created on the UI thread. The file is `<cache>/trame/vulkan/<uuid>-<vendor>-<device>-
  <driver>-<shaders>.bin` in the user's cache folder (`XDG_CACHE_HOME`): the toolkit's pipelines are the same in every program,
  and a cache is what may be deleted. `<uuid>` is the driver's `pipelineCacheUUID`; `<shaders>` hashes the embedded SPIR-V. The
  driver checks the blob's header again; a file it refuses is ignored. Written when new pipelines were made since the last write:
  the blob is taken on the renderer's thread (retrying on `VK_INCOMPLETE`), the file written by a self-cleaning worker thread (a
  per-write unique temporary name, then renamed). Device teardown detaches background I/O without joining on the UI thread and skips
  saving when the device is lost. A test build keeps it in memory: tests write nothing in the person's folders.
  Measured on house-desktop (RTX 4070 SUPER, driver 595.71, showcase in a headless sway, three starts each): the device made
  early is ready (device, shaders, the first frame's and the depth pass's pipelines) 2.06 to 2.10 s after it is asked for with
  no cache at all (NVIDIA's own disk cache off), 0.29 to 0.31 s with ours (1.26 MB); the first GPU picture 2.60 to 2.64 s, then
  0.31 to 0.33 s. NVIDIA's disk cache, on by default, gives the same 0.29 s from the second start: ours is what a driver without
  one gets, and the first start after a driver update. lavapipe keeps nothing in it (a 32-byte header).
- **The device at rest**: `REST_SUPPORTED` is `CPU_FIRST` (Linux). `rest` waits for the device, releases every window's
  swap chain and surface (a hidden Wayland window's surface is gone already), the heaps, the read-backs, then the device; the
  instance stays (the process's: it holds no driver thread). The end of the rest is the end of the CPU stage on a device made
  early or made then, without a window when the renderer's own is hidden.
- **The window's depth pass**: a window draws with the depth pass once its pipelines are made, asked or not. The device made
  early makes them after the first frame's. A device with none (a recovery, a wake, a window opened with no device made early)
  gets them from a pre-warming thread (`vk_prewarm.fm`): `vk_frame_submit` starts it when a window wants the depth pass and
  its pipelines are missing; the thread makes them with copies of the device's objects (`vk_pipeline_make`), and a later frame
  takes them. A frame never waits for it; a device that refuses them is not asked again (`prewarm_failed`).

## Step 5 for Linux as built

Vulkan is Linux's only renderer, and wgpu-native is gone from every system.

- **Removed**: the `wgpu_*.fm` backend and `damage_wgpu.fm`, `USE_WGPU` and every branch on it, `TOOLKIT_WGPU_BACKEND`,
  `TOOLKIT_WGPU_TRACE`, `TOOLKIT_WGPU_DX12_COMPILER`, the GL fallback and its Xlib connection (`linux_lib.fm`), `tk fetch_wgpu`
  and DXC's download, wgpu-native in the flake, the WebGPU CI jobs (eleven groups on Windows' WARP), `run_tests`'s
  `-backend`, `-group` and shards, `tests/gl_fallback`, wgpu-native's licence in THIRD-PARTY-NOTICES, `docs/webgpu.md`.
  `toolbox.formula_target_check` needs no separate sysroot for another system's check: no package needs another system's library.
- **naga runs when the toolkit is built only** (`tools/shaders`), for Direct3D 11's HLSL then DXBC: Vulkan's SPIR-V is Shokado's
  ([shaders.md](shaders.md)). No program compiles a shader. `shaders.yml` stays: Direct3D 11's DXBC needs D3DCompile, which only Windows has.
- **The software device is named for what it is**: `init_offscreen(software = true)`, `preload_device(software = true)`,
  `Renderer.software` (WARP on Direct3D 11, lavapipe on Vulkan), where the option was named for WARP.
- **Tests**: every Linux test runs on Vulkan under the validation layer, on lavapipe (`TRAME_TEST_LAVAPIPE`); the offscreen pixel
  packages (including `retained`) and `lifecycle_faults` run on Linux too (`Step.offscreen`). Worker threads (`preload_device`,
  `vk_prewarm`) transfer their validation messages back to the caller thread so validation errors there fail tests too.
  `tk desktop_tests` runs the windows of every Linux backend on Vulkan. `tests/no_graphics` checks the sentence of a machine without
  Vulkan and a window drawn by lavapipe.
- **macOS** has no renderer that draws: it compiles the Vulkan backend (`-target:darwin_arm64` checks), with no Metal surface.
  A window there needs MoltenVK (ROADMAP).
- **Windows** draws with the Vulkan backend too (`-define:TOOLKIT_RENDER=vulkan`): below.

## Windows' Vulkan as built

Vulkan is Windows' fallback where Direct3D 12 lacks what the shaders need (Shader Model 6.9, which the DXIL of the next shaders
requires). The Direct3D 12 work defines the procedure that picks the backend when a program starts; the Vulkan side is ready for it.

- **The surface** (`vk_surface_windows.fm`): `VK_KHR_win32_surface` from the HWND and the module of `Surface_Handles`; the instance
  asks for the extension where the loader offers it (`vk_process.win32`). The rest of the window path is Linux's: the frame image of
  the window's own, kept across frames and never released by a shrink (`vk_frame_allocation`), drawn into the swap chain's image; a
  swap chain made again at a new size, a new present mode or when it is out of date. Present modes: FIFO for vsync, MAILBOX or
  IMMEDIATE when a frame does not wait (Wayland's mailbox paced by the compositor is Wayland's alone).
- **Vulkan windows keep their GDI surface** (`platform.gdi_presents()` / `platform.set_gdi_presents(bool)`): a window opened
  `transparent` or as an overlay omits its redirection bitmap (`WS_EX_NOREDIRECTIONBITMAP`) on Direct3D 12, which presents
  through DirectComposition; Vulkan presents into the window's own surface, and lavapipe's WSI draws there with GDI. Its
  windows are opaque: a translucent theme draws its page opaque. On Windows `"auto"` builds, `render.backend_choose()` runs
  before the first window opens (in `host_open`, or called directly) and calls `platform.set_gdi_presents(true)` when Vulkan
  is chosen so both `open_window` and `open_overlay` keep the GDI surface. On `-define:TOOLKIT_RENDER=vulkan`,
  `platform.gdi_presents()` defaults to `true`.
- **The choice at start**: `render.backend_choose(software)` probes Direct3D 12 first, inspecting DXGI adapter descriptions
  and outputs (`EnumOutputs(0)`) before calling `CreateDevice` so sleeping Optimus discrete GPUs are not woken and
  display-driving GPUs are preferred over display-less iGPUs. If hardware Direct3D 12 exists and lacks Shader Model 6.9,
  it never falls back to WARP; instead, `render.vulkan_can_draw(software)` checks whether a Vulkan 1.3 device can draw
  without creating one, and if so selects Vulkan and calls `platform.set_gdi_presents(true)`. `TOOLKIT_FORCE_NO_SM69=1` (and
  `Fault.D3D_Shader_Model` when `TOOLKIT_RENDER_FAULTS=true`) forces Shader Model 6.8 to test runtime fallback to Vulkan.
- **Swapchain maintenance 1 of one kind**: the device's `VK_KHR_swapchain_maintenance1` needs the instance's
  `VK_KHR_surface_maintenance1`, the EXT one the EXT one. A loader older than the KHR extensions (LunarG's 1.4.309) offers the EXT
  ones alone; the validation layer said so on Windows, where the device had taken the KHR one.
- **A push set's sampler is pushed, never immutable** (the mips', the filters', the video's): Mesa 26.2's lavapipe on Windows
  sampled nothing through an immutable sampler of a push descriptor set, so every mip level and every filter run on a reduced
  image came out empty (`tests/planes`, `tests/effects`). Linux's 26.1 did not show it; the rule holds for both.
- **A software device's fence is waited for 120 s before the device is taken as lost** (a GPU's: 10 s): lavapipe is the CPU,
  and with three test processes on four cores a frame passed 10 s. A copy whose fence was not seen keeps its buffer until the
  device's garbage goes (`vk_read_target_raw`): the validation layer saw it destroyed under a running command.
- **Not done**: no latency object and no compositor timing on Windows' Vulkan (`wait_frame_slot` returns at once; the frame
  statistics stay off until DWM's timing fills them); no translucent window (DirectComposition over Vulkan needs an interop that
  Vulkan's WSI does not offer).
- **Tested on the Windows machine without a GPU**: Mesa's lavapipe for Windows (pal1000/mesa-dist-win 26.2.6, MSVC build) and LunarG's
  Vulkan loader 1.4.309, in one folder, the driver and Khronos' validation layer registered under `HKLM\SOFTWARE\Khronos\Vulkan` (an
  elevated process's loader ignores `VK_DRIVER_FILES` and `VK_LAYER_PATH`). `./build/run_tests -define:TOOLKIT_RENDER=vulkan`
  runs the Windows list on it, under validation.

## Step 4 as built: Direct3D 12

`TOOLKIT_RENDER=d3d12`, Windows. `d12_core.fm` (device, queue, frames in flight, memory, descriptors, textures, heaps,
root signatures, pipelines, loss), `d12_frame.fm` (the frame's walk, its operations, filter passes, mips, read-back,
capture), `d12_window.fm` (swap chains, DirectComposition, present, latency, surfaces), `d12_video.fm`, `d12_app.fm`,
`d12_profile.fm`, `d12_pipeline_cache.fm`. It takes Vulkan's shape (steps 1 to 3) wherever the APIs allow; where it
differs:

- **Fixed composition surfaces keep their initial monitor capacity.** If the client outgrows one axis, round only
  that axis to the next 256-pixel boundary. Keep the other axis. Use the actual buffer size to decide whether to
  resize again. This additive reserve limits extra memory on large monitors. The texture dimension limit caps the
  reserve for both the back buffers and the retained frame image.
- **Shaders come from Bento and Shokado** (DXIL and SPIR-V written directly, the real validator hash, shader model
  6.9). Refused: naga's HLSL compiled by DXC, and SPIR-V to DXIL (Mesa's `spirv_to_dxil`): two translators more, when
  Shokado writes both targets. `d12_shader_code` (`d12_shaders.fm`) gives a module's DXIL: Shokado's blobs in
  `src/render/shaders/*.dxil`, the ones `tools/shaders` writes beside the SPIR-V.
- **Bento's bindings, one root signature per shader family**: `constant(0)` Globals and `constant(1)` Replay are root
  CBVs `b0`, `b1`; `storage(0..7)` (xforms, clips, points, grads, slots, rclips, rpoints, rgrads) a table of UAVs
  `u0`–`u7`; `texture(0..4)` (atlas, image, backdrop, Slug curves, Slug bands) a table `t0`–`t4` in `space1`;
  `sampler(0..2)` static samplers `s0`–`s2` in `space2`; vertex attributes are `TEXCOORDn`. Application shaders add
  `storage(8)` and `texture(5..8)`. The filter, mip and video shaders take `b0`, their textures and `s0`. A root CBV
  needs no descriptor: a constant's place in the ring is its address.
- **Storage tables are UAVs**, so they cannot live in an `UPLOAD` buffer: the frame's tables are a per-slot ring in a
  `CUSTOM` heap (write-combined, L0, unordered access), mapped for good. A retained heap is a `DEFAULT` buffer with
  unordered access, read in `UNORDERED_ACCESS` (the instance heap as a vertex buffer). A buffer decays to `COMMON`
  after `ExecuteCommandLists`: each submit forgets the tracked state of every heap and ring.
- **The Agility SDK, compressed inside the program**: no DLL stands beside a released program. `tk fetch_d3d12` compresses
  `D3D12Core.dll` with `trame:flate` (zlib) into the program's `build/D3D12/D3D12Core.dll.zlib`.
  The build passes its absolute path as `TRAME_AGILITY_FILE`. Resolving it relative to the renderer
  source selects another build or a read-only toolkit. The renderer embeds that compressed
  blob (`#load`, pinned by the raw DLL's SHA-256). On the first device of a process, on the device's thread, it checks an
  existing `%LOCALAPPDATA%\trame\d3d12\<sha256>\D3D12Core.dll` by SHA-256 directly (zero decompression on warm starts,
  freeing the read buffer immediately from the heap). On a cold start or mismatch, it decompresses the embedded blob, verifies
  its SHA-256, writes to a temporary file, calls `FlushFileBuffers` before closing (avoiding a ~1.3 s dirty-page flush stall
  on `LoadLibraryW`), and renames it atomically with `MoveFileExW(..., MOVEFILE_REPLACE_EXISTING)`. The device comes from
  `D3D12GetInterface(CLSID_D3D12SDKConfiguration)`, `ID3D12SDKConfiguration1::CreateDeviceFactory` on that folder (falling back
  to `%ProgramData%` or `%SystemRoot%\Temp` when `%LOCALAPPDATA%` cannot be represented in ANSI), then the factory's
  `CreateDevice`. Refused: the `D3D12SDKVersion` and `D3D12SDKPath` exports, which want the DLL beside the executable and fail
  the device (`D3D12_ERROR_INVALID_REDIST`) without it. If the factory fails, the system's runtime makes the device.
- **Adapter enumeration**: before creating any `ID3D12Device`, DXGI enumerates adapters with `GetDesc1` and `EnumOutputs(0)`
  (immediately releasing the output) to skip software adapters and prefer hardware adapters that drive a display over
  display-less adapters. This avoids waking sleeping Optimus dGPUs and avoids cross-adapter presentation on display-less iGPUs.
- **WARP in tests and CI only**: `tk fetch_d3d12` puts WARP 1.0.22's `d3d10warp.dll` beside the test executables;
  programs never embed or ship it. WARP 1.0.23 refuses every device on Windows 11 build 26300
  (`DXGI_ERROR_UNSUPPORTED`, through the factory and the system's runtime alike); 1.0.22 gives shader model 6.9 through
  the factory, the system's WARP 6.8.
- **Shader model**: device creation asks `CheckFeatureSupport(SHADER_MODEL)` for `D12_SHADER_MODEL` (6.9, Shokado's).
  Below it, hardware creation fails with `Init_Error.Shader_Model` (never silently falling back to WARP). On Windows `"auto"`
  builds, `backend_choose` switches at runtime to Vulkan when `vulkan_can_draw` succeeds and calls
  `platform.set_gdi_presents(true)` before the first window opens.
- **Depth pass on hardware and WARP**: `rect.bento`'s `shade` returns transparent instead of `kill` (discard) for
  projected-quad cuts and shadow holes, which are always alpha-blended. Any `dx.op.discard` in `ps_main` disabled
  hardware Early-Z on every pipeline and triggered device removal in WARP 1.0.22 when depth testing was enabled. Without
  `discard`, the depth pass runs on WARP and in CI (`depth_sort_test`).
- **Descriptors**: a texture's view lives in a CPU heap (a free list); a batch copies its five into the slot's
  shader-visible heap, a ring reset at the slot's fence; a batch with the textures of the batch before copies nothing.
  A full ring is replaced by one twice as large (the old one waits for its serial), set again, and the tables bound
  again. RTVs and DSVs are in CPU heaps with free lists.
- **Memory**: committed resources, one per texture and heap. A slot's upload ring is an `UPLOAD` buffer mapped for
  good: instances (vertex buffer views in it, as Vulkan's), tables, constants (256-byte aligned), texel and heap
  uploads. Texel rows are copied at the 256-byte pitch `CopyTextureRegion` asks.
- **States: legacy barriers, tracked on the CPU.** One queue, recorded in order: the state a resource has when a
  command is recorded is the state it has when the command runs. A texture rests in a shader-resource state; a write
  (copy, draw, clear) moves it, and the next read moves it back. A mip chain is drawn level by level with barriers per
  subresource and ends whole in the resting state. Enhanced barriers are not used: WARP and every driver take the
  legacy ones, and the tracking is a field per resource.
- **Frames**: two in flight (`D12_FRAMES`), a command allocator and a list per slot, one fence whose values are the
  submits' serials. The open list is submitted by `frame_end`, a read-back's wait or a full ring.
- **The frame image** (Vulkan's step 2): every renderer draws into an image of its own, kept from frame to frame;
  partial redraw draws a region into it in place, cut to the region, cleared by `ClearRenderTargetView` with the
  region's rectangles. `frame_end` draws it into the back buffer with `ps_copy` (a full-screen triangle that loads each
  texel; never `CopyResource` into a swap chain buffer), then `Present1` names the region's rectangles. The frame, its
  side image (damage verify) and the depth image grow by Vulkan's rule (`d12_frame_allocation`: per axis
  `max(asked, 1.5 × current)` rounded up to 256) and are never released by a shrink; an outgrown one waits for its
  serial and `D12_RETIRED_PRESENTS` presents more.
- **Swap chains**: `FLIP_SEQUENTIAL` (dirty rectangles), B8G8R8A8 (an sRGB view in linear light) or R16G16B16A16_FLOAT
  for a translucent window in linear light; `CreateSwapChainForComposition` on the queue and DirectComposition (made
  without a device) for a translucent window; `fixed_size`, `under_children` and the alpha mode that follows the
  frames as Direct3D 11 did. `ResizeBuffers` wants every back buffer idle and unreferenced: the queue is waited for
  first; the resize slack (`SetSourceSize`) keeps that rare.
- **Composition replacement**: keep the old chain attached until the replacement queues a frame (`Present1` returns
  `S_OK`) and DirectComposition accepts both its content and the commit. Until that switch, a rejected present or
  transaction invalidates the redraw baseline. If the current chain needs no switch, `DXGI_STATUS_OCCLUDED` leaves
  the frame image valid for partial redraw. It still invalidates the DXGI baseline. The next frame presents the
  whole image, even if no pixels changed. This preserves the pixels outside the damage region while the window
  cannot present. The old chain goes to the retired list only after the switch. It waits there for its last submit
  and `D12_RETIRED_PRESENTS` presents of the device. If a composition commit fails, restore the old pending content
  before another transaction can commit it.
- **Present diagnostics**: keep the final `Present1` result for the frame, including the result of a full retry.
  Clear it before each frame ends. Tests can distinguish a skipped present from `S_OK`, `DXGI_STATUS_OCCLUDED`,
  and errors that also leave the present counter unchanged.
- **Latency**: the waitable object and its count (`frame-latency-object.md`), as Direct3D 11 had them.
- **Loss**: `DXGI_ERROR_DEVICE_REMOVED` / `RESET` from a present, a fence that reads `UINT64_MAX`, or
  `GetDeviceRemovedReason` after a submit: `r.lost`, then the recovery of Vulkan's shape (the new device first, the old
  one kept when none comes).
- **The 2D canvas** (`d12_canvas.fm`): the replay of `canvas.fm`, whose states, pools and layers both backends
  share. One root signature on `canvas.bento`'s bindings serves the quads and the filter passes. A submit reserves at its
  start everything its replay writes in the slot (instances, tables, constants, texels, descriptors, mips), so nothing
  submits the slot mid-replay and the bindings stay valid. A read-back is a READBACK buffer and the serial of its copy;
  `canvas_read_cancel` takes the renderer, because the buffer goes only after the GPU has written it. Each submit has its
  own tables: Direct3D 11's buffers kept the last submit's paints, and a test that named them without sending them again
  passed by chance.
- **Pipeline cache**: an `ID3D12PipelineLibrary` per device, a pipeline stored under its key's name; the file is
  `%LOCALAPPDATA%\trame\d3d12\<vendor>-<device>-<driver>-<shaders>.bin`, refused by the runtime when the driver
  changed (then empty). Written by a thread when pipelines were added; kept in memory in a test build.
- **Validation**: `TOOLKIT_D3D12_DEBUG=1` (and a debug build) turns the debug layer on, when `d3d12SDKLayers.dll`
  exists (the Agility SDK's, copied into the runtime's cache folder from the executable's `D3D12\` folder or beside it),
  and DRED with it: a removed device says the last operations of its command lists; its messages are muted for a debugger and read from the info queue: an exception
  raised for `OutputDebugString` ends a Formula test. Errors are said as `log` errors on the thread whose call made
  them, which fails the test there, as Vulkan's; `TOOLKIT_D3D12_DEBUG=all` says the warnings too.
- **Waiting before a release**: `d12_idle` signals the fence after the last submit and waits for it, so that the
  presents DXGI queued are done too. A resize, a destroy and a recovery go through it, a lost renderer included: a
  simulated loss leaves the GPU running. Only a device the system removed has nothing to wait for.

## Refused

- **SDL's GPU API.** It would take the same SPIR-V and DXIL, but it wants an `SDL_Window` over our own windows, and it
  is another layer we would debug through.
- **Keeping wgpu with SPIR-V passthrough.** Experimental, and the pipeline cache and incremental present still missing.
