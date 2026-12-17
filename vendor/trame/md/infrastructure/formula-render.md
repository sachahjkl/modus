# Moving rendering primitives into Formula

A program that draws into memory needs neither a window nor a widget toolkit. Formula owns operations
that make sense on that buffer alone. Trame owns window lifetime, input, layout, drawing order and
presentation. Dependencies point from Trame to Formula. A Formula test must run without a Trame checkout.

## First boundary: pixels in memory

The first adoption is BGRA8 output for sRGB blending in [the CPU stage](cpu-first-frames.md).
Trame receives a linear premultiplied clear color and converts it before drawing in sRGB.
The stored pixels are premultiplied RGBA floats. Rounding them to bytes after each draw changes translucent overlaps.
The packed RGB canvas cannot represent this alpha. A codec's straight RGBA bytes are not a window buffer.

Use two small scenes so every byte is explainable:

- Clear a 3 × 2 surface to transparent. Draw half-alpha red over [-1, 0, 2, 2), then half-alpha
  blue over [1, 1, 4, 3). The overlap in the second row has BGRA bytes 80 00 40 BF in hex.
  The rightmost pixel of the first row stays transparent. This distinguishes order, clipping and alpha.
- Clear to opaque sRGB (1, 0.5, 0.25). Each pixel is 40 80 FF FF. Trame writes tight rows.
  Formula must also write two rows at byte offsets 0 and 16 into 28 bytes. The four padding bytes
  must retain their initial value. No trailing padding is required.

The caller owns the frame and the destination. Reject invalid extents or insufficient capacity before
writing. Do not retain a destination pointer after encoding. A resize changes the borrowed surface;
the application must finish outstanding work before reusing its storage. The software path needs
no process-wide device, worker pool, file access or per-draw allocation.

Formula 0.21.0 includes the packed BGRA8 loop from `2269aa2b`. Earlier loops compared a
128-bit representation of each pixel. Comparing adjacent RGBA values directly brought both
flat and varying frames within the range of Trame's encoder on the same 1080p inputs.
For an sRGB frame, `init` borrows the pixels and `write_bgra8` writes into the existing BGRA buffer.
Both use the dimensions recorded when Trame began the CPU frame. A later resize applies to the next frame.
Trame retains both buffers and presents or returns bytes only after a successful encode.
Frames blended in linear light still use Trame's sRGB transfer table before packing.

## What stays local

Backend selection is explicit. Compiling a software-only program must not link a GPU driver.
A requested backend that is unavailable must report that fact. A GPU implementation can expose
capabilities without making CPU drawing pretend to support shaders, fences or swap chains.
Keep the [existing GPU backends](gpu-backends.md) in Trame until there is an equivalent implementation.
Keep the linear-light path, glyph coverage, texture mirroring, frame pacing and CPU-to-GPU handoff here.
The minimal window can present a packed buffer directly. Adding a float framebuffer just to clear
that window costs another 16 bytes per pixel.

## When to remove code

Pin a tested Formula revision before merging an API adoption. Compare identical inputs and byte outputs,
then run the existing CPU versus GPU scenes. Measure allocations, peak storage and frame time on the
same machine and build profile, including a flat frame and one with frequent color changes.
Both sRGB encoders reuse the last packed value for runs of equal pixels.
Remove a duplicate only when the replacement preserves behavior and has no unexplained regression.
Do not keep a second implementation behind a version switch.

Apply the same test to image codecs, geometry and font primitives. A shared name is insufficient:
compare format coverage, failure behavior, precision, allocation ownership and a real caller first.
Keep file discovery, thumbnail policy, font fallback and UI-specific behavior in Trame.

For example, [image decoding](../../image/decode.fm) already uses Formula for BMP and optional
JPEG decoding. A replacement for the native JPEG path must preserve scaled decoding and the peak
memory limit. For color, [the renderer](../../render/render.fm) deliberately accepts out-of-range
values in `srgb_decode`. A clamped conversion changes authored colors. For text, compare glyph
coverage before changing the rasterizer. Font discovery and shaping are separate decisions.
