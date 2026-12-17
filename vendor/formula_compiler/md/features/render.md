# Offscreen rendering

The first comparison with Trame isolates its software rasterizer from scheduling, window ownership,
and graphics drivers. Software is a backend in its own right. Reject a missing or mismatched driver. Never
substitute a different backend for an explicit choice.

## Device boundary

Follow Trame's split between the frame and the driver. Import drivers explicitly so a
software program needs neither a loader nor a GPU SDK. Select the driver once per renderer.
Keep the software rasterizer immediate: it needs no command copy and callers can inspect pixels.
GPU draws append clipped quads in painter order. Copy borrowed masks and images before
returning to the caller. A clear starts a new frame and discards earlier commands.
Accumulate allocation failures and report them at submission, never submit a partial frame.

One Bento source produces the Vulkan SPIR-V and Direct3D 12 DXIL entry points offline.
Submit a single ordered draw with six vertices per quad, no vertex buffer, one packed
storage buffer and premultiplied source-over blending. Keep resources until completion.
Use BGRA8 for readback, not the software float frame. Native presentation can bypass
readback when the host and driver share a surface. Test clipping, alpha, gradients,
images and masks against the same software scene with a byte tolerance for target rounding.

Prefer host-cached coherent memory for Vulkan readback. The CPU reads every byte of the
frame. The first coherent memory type can favor writes and make those reads expensive.
Keep the upload buffer independent. A device without cached coherent memory can still
provide readback through coherent memory.

## The first frame

Keep the software kernels on interleaved RGBA. Four vector accesses cover a batch of
4, 8 or 16 pixels without transposing the frame. Select the widest supported batch
that fits the row. Process remaining pixels individually. Keep the arithmetic in
the scalar helpers at the baseline level too: implicit FMA changes rounding.
Preserve the order of the floating-point operations, including division by 255 for
coverage. A zero sample skips the store even when the destination contains a NaN.
Clipped tile draws can pass premultiplied colors directly to the same kernels.

`render.init(Config{backend = .Software, width = w, height = h, pixels = frame})` returns a
`Renderer` and an `Error`. The caller lends the first w × h elements of a row-major `[][4]f32`.
Initialization validates positive dimensions and capacity without overflowing and leaves the pixels
untouched. The caller must keep the slice alive and clear it before drawing unless it already holds
valid premultiplied RGBA. No operation allocates, frees, or retains an output buffer. No teardown
is needed. The caller chooses the execution thread and synchronizes access.

`clear` replaces the frame. `fill_rectangle` composites a solid color over a half-open
`Rect{left, top, right, bottom}` in integer pixels from the top left. Clip before computing offsets.
Opaque fills replace pixels without reading the destination. Transparent fills do no work.
Empty or reversed rectangles do nothing. Both operations accept straight RGBA `[4]f32` in sRGB
values. Clamp finite input channels to [0, 1]. Blend in these values, as in Trame's sRGB CPU stage:
multiply source RGB by source alpha, then add destination RGBA times one minus source alpha.

`write_bgra8` writes premultiplied BGRA bytes to a separate caller slice. The optional
`stride_bytes` defaults to zero for tight packing. A nonzero stride must hold a full row. Leave
padding untouched and require only the visible bytes of the last row. Round
each clamped channel with `u8(value * 255 + 0.5)`. Reject short output before writing. Leave spare
capacity untouched. The byte order is explicit and independent of alignment.

The encoder reuses a converted pixel through a run of identical colors. Compare the bits
of each batch with the repeated pixel. Different representations of zero can miss the
cache but must give the same bytes. An odd stride can change alignment between rows.
Convert NaN channels to zero before packing.

## Image blits

A source describes a borrowed BGRA8 byte slice, dimensions, stride and alpha convention.
Validate storage before writes. Scale by nearest-neighbor sampling in the original destination
rectangle, then clip to the target. A clipped viewport must not stretch the visible portion.
The caller keeps source and destination storage separate.

## Coverage masks

The renderer accepts a row-major 8-bit coverage mask and a straight color. Multiply premultiplied
color and alpha by coverage before composition. The source rectangle places the full mask.
Intersect it with the frame and a caller clip without shifting the source. Validate the mask
before any write. This keeps the renderer independent of font formats.

## Why these boundaries

`std:media/canvas` stores packed RGB. It loses alpha and rounds between draws. `std:media/image`
holds RGBA8 for codecs. `std:media/color` composites in linear light. None is the premultiplied
floating-point frame that Trame's CPU stage and paint operations share. Keep font rasterization in
`std:media/font` and presentation in the application. Test the arithmetic before adding paths,
glyphs, color conversion, or driver resources.

For comparison, clear a 3 × 2 frame to transparent black. Draw red at alpha 0.5 over
[-1, 2) × [0, 2), then blue at alpha 0.5 over [1, 4) × [1, 3). The overlap must be
BGRA (128, 0, 64, 191). Compare all 24 bytes, including the transparent corner.
