# A machine with no graphics driver

A program started where its graphics API has no device (no Vulkan driver, a loader the program cannot reach, a virtual
machine, a broken driver) ends with a sentence for the person and the exit code the program chose. It never aborts.

## What aborted

wgpu-native, the renderer of Linux before Vulkan (gpu-backends.md), ended the process on some errors: a Rust `panic!`
cannot unwind through the C ABI, so the process aborted (SIGABRT, and `trame:crash` wrote a crash report). Making a window's
surface on an instance with no driver was one of them. Our Vulkan backend calls the loader itself, and every call that can
fail returns a result the renderer reads: no call ends the process.

## What the renderer reports

`init`, `init_window` and `init_offscreen` return false and keep why in `Renderer.failure` (`render.init_failure`):

- `No_Driver`: the graphics API found no device. On Vulkan the detail says which step failed: the loader cannot be loaded
  (`libvulkan.so.1 cannot be loaded`), is older than 1.3, the instance is refused (no driver: `vkCreateInstance`'s result),
  or no device has what the renderer needs (`no Vulkan 1.3 device with push descriptors, dynamic rendering and
  synchronization2`).
- `No_Window`: a device exists but cannot draw into this window (the loader has no `VK_KHR_surface`, the device no
  `VK_KHR_swapchain`, or the surface is refused).
- `Failed`: the device, its swap chain or its pipelines failed after the driver answered.

A failed init releases what it made, and keeps only the failure. `init_failure_text` writes the sentence for a person: what
is missing, the driver's words, and what to install. The hint depends on the system: on Linux, the Vulkan driver (the
package `mesa-vulkan-drivers` on Debian and Ubuntu); on Windows, the graphics driver.

## What the person sees

`host.host_open` returns false. It also says why, once, where the person looks:

- the program's log (`std:log`, the program's logger: the log file and the tail of a crash report);
- standard error, as `<program>: <sentence>`;
- on Windows, a message box: a program built with `-subsystem:windows` has no console.

`host.open_error(h)` gives the same sentence to a program that shows it its own way. The program then ends with its exit
code after `crash.end_session`, and the next start finds no crash: a clean end, not a crash report.

The message box is shown only when standard error goes nowhere (no handle: a `-subsystem:windows` program started from
the desktop). A program with a console has read the line, and a box would hold a test run until someone closes it.

## Direct3D 12

A renderer falls back to WARP, the software rasterizer, when no hardware device can be made. The system's WARP gives
shader model 6.8 (Windows 11 build 26300), under the 6.9 the shaders need, so a program without a GPU driver fails its
init with `Shader_Model` and its sentence. Tests and CI put WARP 1.0.22 beside their executables, which gives 6.9; a
program never ships it. A failure of both devices is `No_Driver`.

## The software device (Linux)

A machine with Vulkan but no driver for its graphics card (an old card, a virtual machine with a GL-only virtual GPU) draws
with lavapipe, Mesa's software Vulkan. `vk_device_rank` ranks a GPU first and the CPU's device last, so lavapipe draws only
where no GPU does. It draws everything the renderer has, slower; `adapter_info` says `software`, and the Diagnostics page
shows it. Lavapipe is in the package the sentence asks for (`mesa-vulkan-drivers`), beside Mesa's drivers of graphics cards:
installing what the sentence says gives a machine a device that draws.

Refused: an OpenGL fallback, as wgpu's GL backend was. It needed a second shader path (GLSL, one sampler per texture), a
check of the pipelines at every start, an Xlib connection on X11, and its own tests, for a machine that has GL and not the
package that holds lavapipe. Mesa ships them together.

## Tested

- **Linux:** a child in a headless sway whose Vulkan loader points at a driver list that does not exist: no device, the
  sentence (`tests/no_graphics`). With lavapipe alone as the driver list: the window opens, `adapter_info` says software, and
  a capture reads its red frame back. With the system's drivers: the window opens on Vulkan.
- **Windows:** render's fault `D3D_Device` refuses `CreateDevice` call by call (`TOOLKIT_RENDER_FAULTS`). One refusal: the
  window draws on WARP. Two: no device. The child then runs twice: with standard error in a file (no box, the sentence
  there), and with no console and no standard handles, as a `-subsystem:windows` program from the desktop (a box, which
  the test finds by its class and closes). A real machine without a driver is not needed: what the program sees is the
  same failed call.
