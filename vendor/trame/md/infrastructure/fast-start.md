# A fast start

The time a person waits is from the click to the first frame shown. The toolkit measures it from the process's start
(`base.start_*`), and makes the long steps of a start run side by side.

## What took the time

A small window (a label and a button), `-o:speed`, lavapipe (Vulkan on the CPU), Xvfb; the times since the process
started, medians of 7 runs:

| step | before | after |
|---|---|---|
| `main` | 4 ms | 5 ms |
| the window open (`platform.open_window`) | 58 ms | 57 ms, while the device is made |
| the device (instance, adapter, device) | +32 ms after the window | 70 ms, on its thread from the start |
| surface, its configuration, shaders | 7 ms | 1 ms (shaders made with the device) |
| the pipelines | 455 ms (8, one after the other; the first frame waited for all) | 111 ms (2, side by side) |
| the first frame shown | 592 ms | 205 ms |

In the window open, the toolkit's part is small: the xcb library loaded (0.3 to 11 ms), the atoms (1 ms: 46 round
trips, now one), xkb (1 ms), the dark-mode read (2.5 ms). The rest, about 40 ms, is Xvfb's connection setup: `xprop`
alone takes 50 ms on the same server. The font loads in 0.1 ms (the embedded face).

## The decisions

- **The pipelines with the device, never in the window's way.** `preload_device`'s thread makes the shaders, then the
  two pipelines of a window's first frame (its rectangles and its Slug text), then the depth pass's. A pipeline needs no
  surface, only its target's format: on Vulkan a window draws into a frame image of its own, whose format follows the
  window's `transparent` and `space` (`preload_device`'s, a host window's by default), known before the window.
  Refused: making them for every format (each costs 50 to 110 ms on lavapipe). (wgpu, before Vulkan, started them on
  threads of their own and guessed the surface's format.)
- **The device asked by `host_open`.** The first `host_open` asks for the device before it opens the window, and
  loads the font before the renderer's init waits for the device. A probe that opens its window through `host_open`
  measures the start a person has; plume's `--probe-start` skipped the device made early, its `main` asked for it.
- **A frame never waits for a compile it does not need.** A window's depth pipelines, when its device has none, come from
  a pre-warming thread that works on copies of the device's objects; the frame takes them once they are made
  (`vk_prewarm.fm`).
- **The shaders go with their device.** A window whose surface the device made early cannot present to releases that
  device and makes its own; the shaders and pipelines made with the first one are released with it (`tests/no_graphics`,
  `a_driver_opens_the_window`, under sway, found it with wgpu).

A pipeline cache on disk: the toolkit's Vulkan backend keeps one (`VkPipelineCache`, [gpu-backends.md](gpu-backends.md), step 3;
its first GPU picture 2.6 s with no cache at all, 0.33 s with it, on NVIDIA). wgpu-native 29 had no call that made one.

The first picture no longer waits for the device at all on Linux: it is drawn on the CPU while the device comes
([cpu-first-frames.md](cpu-first-frames.md)). What this file measures is now the time of the first picture on the GPU.

The test that breaks the design: `src/render/device_preload_test.fm` checks that the device made early holds the
shaders and the early pipelines started, that a pipeline of another format is made without them, and that the
renderer's pipeline of their format is the one made early. `early_pipelines_are_made_in_the_window_s_format` checks the
prediction.
