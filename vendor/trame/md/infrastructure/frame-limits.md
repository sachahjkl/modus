# A frame larger than one buffer

A frame of any size is drawn or, past what a device can bind at all, partly drawn. It never ends the process.

## What aborted

plume selected a line of 52 MB: one rectangle per row of the wrapped line, 2.87 million instances, 413,634,096 bytes in
one instance buffer. With wgpu (Linux's renderer before Vulkan), WebGPU's default `maxBufferSize` is 256 MiB. `wgpuDeviceCreateBuffer` gave an invalid buffer (an
error to `uncaptured_error`), the render pass that bound it was invalid, and `wgpuQueueSubmit` of invalid commands is a
`handle_error_fatal` in wgpu-native: a Rust panic through the C ABI, an abort ([no-graphics.md](no-graphics.md) has the
mechanism). Direct3D 11 did not abort but drew nothing: `CreateBuffer` fails past the device's resource size (128 MiB
is what every device guarantees), and past 4 GB `ByteWidth` (a `u32`) wrapped to a small buffer that the copy then
overran.

## Pages of instances

On Direct3D 11 the frame's instances go to the GPU in pages: one buffer per page, each at most the device's largest
buffer (`D3D11_BUFFER_BYTES_MAX` = 128 MiB). Vulkan writes them into the frame's ring and cuts a draw at `inst_page` when a
test sets it (`set_instance_page`). A batch's run of
instances is cut where a page ends (`page_run`): one draw per piece, each with its page bound and its first instance
counted from that page. The shaders never read `instance_index`, so the cut changes nothing they compute. A page grows by
doubling up to its limit and shrinks as the one buffer did (`shrink_due`); a page no frame used is released.

Refused: one buffer bound at an offset. The offset does not lift the limit on the buffer's size. Refused: raising the
device's limits to the adapter's. It moves the limit, it does not remove it, and a frame twice as large fails again.

## What cannot be split

A storage table (transforms, clips, points, gradients, an application shader's parameters) is bound whole, and its
instances index it: it cannot be cut. Past the device's limit for a binding (`maxStorageBufferRange` on Vulkan) the elements past the limit are not
uploaded; the shader reads zeros for them, and one line on standard error says so once per renderer. The
retained heaps refuse a picture that would pass their limit: `heap_alloc` returns false, as for a buffer the device
refuses. A frame whose constants (one 256-byte entry per batch) pass the largest buffer is not drawn.

The last defence on wgpu was to skip a submit after an error reported since the last one (wgpu-native ended the process
on a submit of invalid commands). Vulkan has no such state: each call that can fail returns its result, a buffer or a
pipeline refused is not used, and a lost device is a recovery (`src/render/lost_submit_test.fm`: the first frame of a
recovered device is drawn).

## The cull before the GPU

`trame:draw` makes no instance of a rectangle or an image wholly outside the current clip (plus one pixel for an antialiased
edge and a clip off the pixel grid), when nothing is recorded: a picture is replayed elsewhere. Text did this already. A
program that draws a row per line of a long text stays bounded by what the view shows, with no cull of its own. Only
the simple transform (scale and offset) is culled: a rotated rectangle's bounds cost more to compute than the instance.

The test: `src/render/instance_pages_test.fm` draws a frame of 512 one-pixel rectangles from pages of 100 on the
software device, and checks every pixel. `tests/layers` checks that a million rows under a clip of four make at most 8
instances.
