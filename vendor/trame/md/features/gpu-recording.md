# Recording on the GPU

For shared-memory frames, the scalar conversion defines the exact bytes for both SIMD widths and the tail.
Select the red and blue coefficients before the vector converts them to `i16`. With a cast on each branch of
`#if IS_RGBA`, Formula 0.16 emits `4` for both coefficients instead of `2032` and `5983` for BGRA luma.

A recording takes frames from the compositor and gives them to the encoder without a pass through the processor. The path
through shared memory stays, for a system that has no other and for every failure in the middle.

## The measure that decides it

RTX 4070 SUPER, driver 595.71.05, synthetic frames at 30 a second, on a busy machine (medians).

| Stage, a frame | 2560 x 1440 | 3840 x 2160 |
|---|---|---|
| Readback and copy as a compositor does them for shared memory, on its own thread | 3.2 ms | 5.0 ms |
| The stream's copy, before this | 2.5 ms | 4.7 ms |
| `to_nv12` (scalar), processor time | 11.5 ms | 23.4 ms |
| On the card: the compositor's thread | 0.06 ms | 0.06 ms |
| On the card: the NV12, the card's time (the caller waits 0.4 and 0.8 ms) | 0.03 ms | 0.07 ms |
| The program's processor time, a recording of sway through shared memory (no stream copy) | 9.2 ms | 18.0 ms |
| The same on the card | 1.2 ms | 1.2 ms |

The compositor's readback is what slows a desktop: at 180 Hz a frame has 5.6 ms. No work on the program's side removes it.

## The pieces

- `trame:gpu_frame`: a Pool of three images (Vulkan, exported as dmabufs), a Target (NV12, exported to the encoder's driver),
  a View (a part of an image, turned). It knows neither a compositor nor an encoder.
- `trame:capture` gives the pool's images to the compositor and puts a View in `Stream_Frame.gpu`.
- `trame:h264` reads a View in `Frame.gpu`.

The program asks with one word, `Stream_Options.encode`: "these frames go to an encoder". It says the use, not the way:
the same word gives the compositor's own shared memory, uncopied, where there is no card.

## Decisions

- **The consumer's card allocates.** Only who reads knows what it can read. The modifiers are those that both the
  compositor draws and the card samples and clears, in one plane. Never LINEAR by choice: NVIDIA's GL does not render to it.
- **The offer decides the protocol, never the compositor's name.** ext_image_copy_capture when its session offers dmabufs;
  else wlr-screencopy 3 with zwp_linux_dmabuf_v1 (ShojiWM: its ext offers shared memory only). ext's session then stays
  open, unused, as the way back.
- **zwp_linux_dmabuf_v1 at version 4, or none.** Its feedback names the compositor's card; version 3's modifiers come with no
  card, and a second card could be taken for it. The formats are those of that card's tranches.
- **Only the compositor's card is opened.** Its vendor is read in sysfs first, so another card that sleeps is not woken. If
  ext's session names one card and the dmabufs another, neither is used. No LINEAR: it is the layout two cards share, and
  NVIDIA's GL draws to none.
- **`create`, not `create_immed`.** A refusal is an event; with the other it is a protocol error that ends the connection.
- **No libgbm, no GL.** Vulkan exports the dmabuf. The loader is opened at the first stream for an encoder.
- **NV12 in our shader.** NVENC converts RGB with BT.601. The integers are `convert.fm`'s; a test holds them equal.
- **A queue without graphics**, so that the job runs beside the compositor's draws.
- **Its own Vulkan types** (`gpu_frame/vk`, a test against `vendor:vulkan`): `vendor:vulkan`'s type information added 506 KB to
  a program; with these, and the table of calls behind a pointer, the whole path adds 84 KB (with the 24-bit reading, the feedback and the kept cards).
- **NVIDIA only, for now.** VA-API's path has its own allocation (ROADMAP). A card no encoder reads is not opened.
- **Windows stay in shared memory**: they have an alpha and change size.

## When a frame may be read

The synchronisation is the compositor's, and the kernel's where there is one:

- **"ready" after the fence.** ShojiWM's screencopy exports its GL fence, waits for it in its loop, then says "ready".
- **The dmabuf's own fence.** The kernel's fences on the dmabuf (`DMA_BUF_IOCTL_EXPORT_SYNC_FILE`) are waited for, at most one
  second. wlroots' Vulkan renderer and Mesa's drivers leave theirs there.

NVIDIA's GL leaves none: on a dmabuf it was drawing, the sync file was signalled 16 ms before `glClientWaitSync` returned. No
protocol carries a fence for a capture (wp_linux_drm_syncobj is for surfaces). wlroots' GLES renderer only flushes before
"ready", by its source. Measured, sway 1.12 with it was never early: not even with 50 ms of the card a frame (800 layers
at 4096 x 2304, the fence wait 3 us, each picture whole at the first look). Why is not known, so nothing is claimed from it.

**The colour check is a guard for that last case, not a synchronisation.** The image is filled with a random colour and a
random alpha that is no opaque one; the shader that makes the NV12 looks for a row of four pixels (fewer at the right edge)
that still has both.

- It sees a copy that has not reached a row yet. It does not see a compositor that clears the image, or draws layers, and
  says "ready" between: there the fence is the only guarantee. ShojiWM clears and draws: for it the check says nothing.
- A finished frame is taken for unfinished when a drawn row has the colour and the alpha. Where the compositor writes a
  screen's alpha (255) that cannot be; sway's two renderers do, on this driver. Where the alpha keeps what it was, the rate is
  K / 2^24 a frame, K being the distinct colours that fill a row of four: hundreds to thousands on a page, more on a
  gradient.
- So one refusal decides nothing. The picture is looked at again for 50 ms, then dropped and asked again at once (a screen
  that stays still would else be missing from the file). Three in a row leave the card.
- It costs a clear (0.09 ms at 2560 x 1440, 0.16 at 3840 x 2160, waited for) and nothing more in the shader.

## The one way back

Any failure (no loader, no common modifier, a refused buffer, a fence that does not come, a lost device, a refused
import, three frames in a row not finished) does the same: the stream leaves the card for good and asks the next frame in shared
memory, at once (a new ext session, or a first screencopy copy without damage: neither waits for a change). The encoder
tells it through the image (`gpu_frame.refuse`): the frame that failed gives no packet, is not counted, and the keyframe
due stays due. A program writes no code for it.

The way back must exist: wlroots' GLES renderer on NVIDIA offers 24 bits a pixel only (BGR888), which the capture did not read,
and the recording ended where it had to go on. Shared memory reads both 24-bit formats, at the price of a copy.

The waits of this path are bounded (a job 2 s, the fence and the dmabufs 1 s each, a new session 2 s). NVENC's own lock of the
bitstream is not: it was so before.

An NVENC session that itself dies (the driver reset) ends the recording: its SPS would not be a new encoder's.

## Lifetimes

- A frame lives until two more `stream_next`: hence three buffers for an encoder (two where frames are copied), and the
  ones of an old size or of the card are retired, not freed.
- A card is opened once and kept for the process, from the first recording on: NVIDIA's vkDestroyDevice joins a thread of the
  driver that can wait for a thread of the program that ends then (seen with a debugger; the renderer has such threads, and
  no lock of ours is theirs). A recording's images and buffers go with it; its Device only counts their users.
  At rest, measured: 10 MiB of video memory, 5 threads, 40 descriptors, and the driver's libraries in memory (137 MB resident
  in a program that had none, nearly all shared with the renderer's in a program that draws).
- **The card may still sleep.** NVIDIA's runtime power management (README, chapter 22): the fine-grained mode, a notebook's
  default from Ampere on, powers the card down while programs hold it; the coarse mode does not, but only the compositor's
  own card is opened, which the compositor holds, and a card that drives a screen stays on in every mode. Not measured: no
  such notebook here.
- A job is its recording's own (a command buffer, a fence); the card's lock is held for a submission only, so that two
  recordings wait for themselves. With the lock held for the wait, one starved beside two.
- A job that runs past 2 s is *pending* and ends its recording's way on the card: what it uses is destroyed after its fence,
  waited for once, 2 s at most, or left to the driver. The card itself is kept, unless the driver says that it is lost.
- The encoder closes its registration, CUDA's pointer, CUDA's import, then Vulkan's memory, then the session and its context.
- **A process that exits with an NVENC session open hangs** in the driver's exit handlers (a wait on a futex that never ends).
  Isolated by tearing down one thing at a time: `nvEncDestroyEncoder` alone cures it; the CUDA context's end, Vulkan's and
  GL's do not. It was so before this path. A program closes its encoder before it exits.

- **One Vulkan instance for the process** too. The loader unloads the drivers with the last instance, and each load of
  NVIDIA's takes static thread-local memory that glibc does not give back: the 21st device did not open ("cannot allocate
  memory in static TLS block"). The fall back to shared memory hid it.

## Refused

- **EGL and CUDA interop.** A CUDA array still needs a kernel of ours for BT.709, and a GL context beside the interface's.
- **Vulkan Video first.** Its own rate control, references and headers, for the same hardware.
- **More processor threads.** The compositor's readback stays.
- **The renderer's own context.** No external dmabuf path matches its isolation; keeping one dedicated Vulkan compute device
  per process keeps the render loop unblocked.
- **A delay after "ready".** It is a guess, and a loaded card is later than any guess.

## Tests

`tests/gpu_frame`: the pure parts run everywhere (turns, modifiers, unfinished-frame retry state machine, Vulkan types
against `vendor:vulkan`, cgroup memory-bound parsing, and an orphan-impossibility test using a dummy process inside a
process tree and systemd scope). With `GPU_FRAME_LIVE=1` (NVIDIA's driver, a headless sway): the conversion against
`to_nv12`, what the colour check sees and does not, jobs that run on, ends beside threads, each fault, recordings of a
window that shows a number (all bands of a picture agree, the numbers only grow) idle, under compute load, and of a
compositor with much to draw. Live tests refuse to start without a cgroup memory bound (<= 8 GiB), and each headless sway
runs in its own `process.Tree` (keeper + life pipe + `setsid` + `PR_SET_PDEATHSIG` + `pidfd`) and 2 GiB systemd user
scope so neither sway nor its clients can orphan or exhaust host memory. Asked for, a missing card or sway fails. CI has no
such card: there they log that they are skipped.
