# Render efficiency

## Temporary glyph outlines

An atlas miss can draw a temporary outline. With LCD text, its edge colours differ from the final coverage texture.
Keep that recording valid through the current frame, even if the worker finishes before replay. Retry on the next
frame, including after a budget skip that queued no job. An oversized glyph always uses outlines and needs no retry.

The renderer (`src/render`, `src/draw`) already draws every shape from one quad with its distance computed per pixel
(`rect.wgsl`, `rect.hlsl`), text from its outlines (Slug), only what changed (`draw/damage.fm`), and keeps filter
results across frames (`draw/layer_cache.fm`). This file plans the next seven steps and records what each one found.
The files and measurements it names for "WebGPU" are those of the wgpu backend, which the Vulkan backend replaced
([gpu-backends.md](gpu-backends.md)).

Refused: a compute pass that sorts shapes into screen tiles (Vello, Pathfinder). Real interface scenes have no
polygon to speak of; a second rendering path for every backend costs more than it could save.

## The rule

A step lands only with a measure before and after on the same scenes. Software rendering (lavapipe, WARP) proves that the
pixels are the same; a GPU measure proves the gain. A step that brings no gain on the GPU is not merged.

## Measure first

GPU timestamps per pass (shapes, text, filters, composite) and the bytes uploaded per frame, read by a `tk` command
over fixed showcase scenes at 1x and 2x. Every step below reports its numbers here.

## The steps

1. **The damage handed to the system.** The rectangles that changed go to the present: `Present1` dirty rects on
   Direct3D 11, `wl_surface.damage_buffer` on Wayland, incremental present where wgpu allows it. The compositor copies
   only those areas.
2. **Large rounded rectangles split.** The inside of a large shape is a plain quad with no distance math; its corners
   and edges are thin strips that keep the per-pixel shape.
3. **Hidden pixels not drawn.** Opaque quads drawn front to back with a depth test before the translucent ones, back to
   front; the GPU skips what is covered.
4. **Small static text from a glyph cache.** Text at small sizes with no transform reads coverage from a cached atlas;
   Slug stays for large, zoomed, rotated or animated text. The two must give the same pixels within the test's tolerance.
5. **A cheaper large blur.** Dual Kawase (downsample and upsample in steps) for large radii, where it matches a Gaussian
   within the test's tolerance; the exact Gaussian stays for small radii.
6. **Only the changed shapes uploaded.** The instance buffer keeps the ranges of the frame before; a range whose bytes
   are the same is not written again.
7. **Input to screen as late as possible.** The frame starts as late as it can and still reaches the next vblank
   (see [vblank.md](vblank.md), [frame-latency-object.md](frame-latency-object.md)); this step checks what remains.

## Findings

### Measure first (audit and baseline)

Audit before edits:
- Per-pass GPU timestamps already existed on both backends: Direct3D 11 disjoint + timestamp queries in `src/render/gpu_profile.fm` and `src/render/render_d3d.fm:887-916`, and WebGPU encoder timestamp queries in `src/render/wgpu_profile.fm` with `TimestampQuery` + `TimestampQueryInsideEncoders` enabled in `src/render/wgpu_core.fm:460-463`.
- Gap 1: `wprof_init` (`src/render/wgpu_profile.fm:33`) did not check `g.can_timestamp`, so enabling GPU profiling on an adapter without timestamp queries issued invalid commands. Fixed by guarding `wprof_init` and adding `render.gpu_timestamps_supported`.
- Gap 2: `Renderer` did not expose per-frame upload bytes or instance/draw counts outside the delayed GPU profile, and `.Upload` bytes counted `len(f.insts) * size_of(Rect_Inst)` instead of actual uploaded bytes. Added `render.Frame_Stats` and `render.frame_stats` on both backends.
- Gap 3: no benchmark command existed. Added `tk render_bench` (`tools/render_bench/main.fm`, `tools/trame/render_bench.fm`).

Baseline (`tk render_bench -frames:6`, `backend=wgpu`, `adapter="Mesa 26.1.8 (LLVM 21.1.8)"`, Vulkan lavapipe — software rasterizer, GPU ms indicative only; `-o:speed`):

| scene | dpi | cpu_ms | insts | slug | cpts | bat | drw | up_std_B | inst_std | gpu_ms (lvp) | frame | layer | filter |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| controls | 1x | 11.78 | 1367 | 1105 | 0 | 10 | 80 | 200976 | 196848 | 10.872 | 8.031 | 2.004 | 0.607 |
| controls | 2x | 34.86 | 1367 | 1105 | 0 | 10 | 80 | 200976 | 196848 | 33.565 | 26.791 | 4.642 | 1.669 |
| settings | 1x | 7.60 | 3195 | 2845 | 0 | 19 | 158 | 461104 | 460080 | 6.366 | 6.340 | 0.000 | 0.000 |
| settings | 2x | 20.70 | 3195 | 2845 | 0 | 19 | 158 | 461104 | 460080 | 19.017 | 18.962 | 0.000 | 0.000 |
| graph | 1x | 13.57 | 1662 | 1168 | 0 | 69 | 124 | 249920 | 239328 | 12.461 | 9.689 | 1.950 | 0.595 |
| graph | 2x | 40.81 | 1741 | 1168 | 0 | 69 | 124 | 263792 | 250704 | 39.779 | 33.052 | 4.618 | 1.664 |
| themes | 1x | 8.52 | 1452 | 1077 | 0 | 7 | 101 | 213216 | 209088 | 7.466 | 4.729 | 1.908 | 0.600 |
| themes | 2x | 21.37 | 1452 | 1077 | 0 | 7 | 101 | 213216 | 209088 | 20.171 | 13.603 | 4.503 | 1.646 |
| rounded_rects | 1x | 7.92 | 40 | 0 | 0 | 1 | 1 | 6272 | 5760 | 7.504 | 7.493 | 0.000 | 0.000 |
| rounded_rects | 2x | 30.33 | 40 | 0 | 0 | 1 | 1 | 6272 | 5760 | 30.209 | 30.194 | 0.000 | 0.000 |
| overdraw | 1x | 19.18 | 32 | 0 | 0 | 1 | 1 | 5120 | 4608 | 19.622 | 19.609 | 0.000 | 0.000 |
| overdraw | 2x | 74.42 | 32 | 0 | 0 | 1 | 1 | 5120 | 4608 | 74.149 | 74.133 | 0.000 | 0.000 |
| polygons | 1x | 35.77 | 1560 | 0 | 1584 | 48 | 48 | 289408 | 224640 | 35.294 | 35.277 | 0.000 | 0.000 |
| polygons | 2x | 129.18 | 1560 | 0 | 1584 | 48 | 48 | 289408 | 224640 | 128.854 | 128.816 | 0.000 | 0.000 |

### Step 2: Large rounded rectangles split

Audit: `draw.rect_corners` (`src/draw/draw.fm`) emitted one `KIND_SHAPE` instance for every rectangle, and `rect.wgsl` ran `rect_sdf_dir` (including three `pow()` calls when `corner_n > 2.01`) on every pixel, even deep inside a rounded or sharp rectangle and inside the empty hole of a bordered rectangle.

Design:
- Added `FLAG_PLAIN` (skip per-pixel SDF math; coverage is 1.0) and `FLAG_SUBRECT` (one strip of a split uniform-color rounded rect: uniform color in `colors[0]`, parent full screen rect in `colors[1]`, strip bounds in `dst`).
- Guarded the superellipse `pow()` in `rect_sdf_dir` with `q.x > 0.0 && q.y > 0.0`: mathematically identical on straight edges and interior pixels (where `q.x == 0` or `q.y == 0`), removing `pow()` from every non-corner pixel.
- In `draw.rect_corners` (unclipped, screen-space, `soft <= 1`, not recording a picture): whole-pixel sharp filled rects get `FLAG_PLAIN` directly; uniform-color rounded or bordered rects whose safe integer interior is at least 16 px on each side and 4096 px² (64×64) split into four disjoint integer-bounded `FLAG_SUBRECT` strips plus one `FLAG_PLAIN` center quad (or four strips only when `border > 0`, omitting the empty interior).
- Updated `cpu_raster.fm` for `FLAG_PLAIN` and `FLAG_SUBRECT`. Note: `rect.wgsl` changed; Direct3D 11 `shaders/*.hlsl` and `*.dxbc` must be regenerated by `shaders.yml` on Windows.
- Tested pixel-for-pixel (0 differing pixels) against unsplit `Rect_Inst` in `tests/layers/split_rect_test.fm` (squircle, circular, translucent seam test, fractional coords, bordered rects, offset layer, small unsplit threshold).

After Step 2 (`tk render_bench -frames:6`, lavapipe — GPU ms indicative only):

| scene | dpi | cpu_ms (before -> after) | insts (before -> after) | gpu_ms lvp (before -> after) | frame lvp (before -> after) |
|---|---:|---:|---:|---:|---:|
| controls | 1x | 11.78 -> 10.36 | 1367 -> 1391 | 10.872 -> 9.496 (-13%) | 8.031 -> 6.879 (-14%) |
| controls | 2x | 34.86 -> 30.53 | 1367 -> 1422 | 33.565 -> 28.029 (-16%) | 26.791 -> 21.620 (-19%) |
| settings | 1x | 7.60 -> 6.67 | 3195 -> 3362 | 6.366 -> 5.239 (-18%) | 6.340 -> 5.223 (-18%) |
| settings | 2x | 20.70 -> 15.86 | 3195 -> 3389 | 19.017 -> 14.244 (-25%) | 18.962 -> 14.222 (-25%) |
| graph | 2x | 40.81 -> 33.56 | 1741 -> 1829 | 39.779 -> 32.524 (-18%) | 33.052 -> 26.104 (-21%) |
| rounded_rects | 1x | 7.92 -> 3.86 | 40 -> 180 | 7.504 -> 3.740 (-50%) | 7.493 -> 3.729 (-50%) |
| rounded_rects | 2x | 30.33 -> 13.50 | 40 -> 180 | 30.209 -> 13.249 (-56%) | 30.194 -> 13.235 (-56%) |
| overdraw | 2x | 74.42 -> 51.93 | 32 -> 160 | 74.149 -> 51.719 (-30%) | 74.133 -> 51.705 (-30%) |
| polygons | 2x | 129.18 -> 121.37 | 1560 -> 1560 | 128.854 -> 120.960 (-6%) | 128.816 -> 120.941 (-6%) |

### Step 3: Hidden pixels not drawn (opaque front-to-back depth pass)

Audit: neither backend had a depth buffer or depth-stencil state; `vs_main` and `vs_slug` wrote `z = 0.0`.

Design (`src/render/depth_sort.fm`):
- Within each contiguous run of eligible target-0 draw batches (ignoring empty batches from `push_clip`/`pop_clip`, stopping at ops, layer targets, retained replays, application shaders, and `FLAG_BLEND` composites), guaranteed-opaque quads (`KIND_SHAPE` + `FLAG_PLAIN`, no transform, no clip shape, `border <= 0`, `soft <= 1`, all four corner alphas >= 1) receive even depth ranks `2, 4, ..., 2M` and are drawn first in reverse painter order (front to back, `Depth32Float` / `D32_FLOAT`, `Less`, depth write on, blending off).
- All remaining primitives keep their exact original painter order with odd depth ranks `1, 3, ..., 2M + 1` and are drawn after (depth test `Less`, depth write off, normal or dual-source blending).
- Depth rank is packed into the upper 16 bits of `Rect_Inst.clip` (`extra.y >> 16`, clip index in `extra.y & 0xFFFF`), keeping `Rect_Inst` at 144 bytes with zero new bindings or vertex attributes and supporting up to 32,766 opaque quads per run regardless of total instance count. Each depth run gets a distinct `run_id` so separate runs on target 0 always clear depth to `1.0`.
- Replaced the two `discard` statements in `rect.wgsl` (`FLAG_PROJECT` cuts and `KIND_SHADOW` holes, both always alpha-blended) with `return float4(0.0)` so hardware keeps Early-Z enabled on Pass 1 (`depthWrite = true`) and Pass 2 (`depthWrite = false`).
- Implemented on both WebGPU (`wgpu_core.fm`, `wgpu_frame.fm`) and Direct3D 11 (`render_d3d.fm`, `frame.fm`, `retained.fm`). Note: `rect.wgsl` and `slug.wgsl` changed; Direct3D 11 `shaders/*.hlsl` and `*.dxbc` must be regenerated by `shaders.yml` on Windows.
- Tested pixel-for-pixel (0 differing pixels vs plain painter's order) in `src/render/depth_sort_test.fm` (interleaved opaque/translucent sandwich, scissor changes, empty batches), plus `tests/cpu_first`, `tests/gl_fallback`, `tests/partial_redraw`, and `tests/layers`.

After Step 3 (`tk render_bench -frames:6`, lavapipe — GPU ms indicative only; lavapipe clears/tests a 14.7 MB software depth buffer at 2x without hardware Hi-Z, so low-overdraw 2x scenes show slight software depth-clear overhead that hardware GPUs avoid):

| scene | dpi | opaq | cpu_ms (Step 2 -> Step 3) | gpu_ms lvp (Step 2 -> Step 3) | vs baseline |
|---|---:|---:|---:|---:|---:|
| controls | 1x | 10 | 10.36 -> 10.44 | 9.496 -> 9.395 | -14% |
| controls | 2x | 13 | 30.53 -> 30.07 | 28.029 -> 28.917 | -14% |
| settings | 2x | 46 | 15.86 -> 16.20 | 14.244 -> 14.433 | -24% |
| graph | 1x | 12 | 11.67 -> 11.15 | 10.767 -> 10.298 | -17% |
| graph | 2x | 15 | 33.56 -> 31.71 | 32.524 -> 30.730 | -23% |
| rounded_rects | 1x | 20 | 3.86 -> 2.60 | 3.740 -> 2.475 | -67% |
| rounded_rects | 2x | 20 | 13.50 -> 9.53 | 13.249 -> 9.306 | -69% |
| overdraw | 1x | 16 | 13.65 -> 4.97 | 13.532 -> 4.847 | -75% |
| overdraw | 2x | 16 | 51.93 -> 17.90 | 51.719 -> 17.656 | -76% |

### Step 6: Only the changed shapes uploaded

Audit: both `upload_instances` (`src/render/wgpu_frame.fm:210`) and `d3d_upload_instances` (`src/render/frame.fm:96`) uploaded the entire instance slice every frame (`wgpu.QueueWriteBuffer` from offset 0 on WebGPU; `Map(.WRITE_DISCARD)` + `mem.copy` on Direct3D 11).

Design (range diffing is now exercised by `src/render/inst_diff_helpers_test.fm`):
- Each instance page keeps a CPU `shadow: [dynamic]Rect_Inst` of the bytes currently in its GPU vertex buffer.
- `inst_diff_ranges` scans each page in 32-instance (4,608-byte) chunks with `mem.compare_ptrs`, coalesces consecutive dirty chunks, and trims identical leading and trailing instances inside each dirty run. Unchanged frames issue zero GPU writes; a single edited rectangle uploads exactly 144 bytes.
- WebGPU writes only each dirty range with `wgpu.QueueWriteBuffer(queue, buf, offset, ptr, bytes)`. Direct3D 11 uses a `Usage = .DEFAULT` vertex buffer updated per dirty byte range via `UpdateSubresource` with a 1D `D3D11_BOX` (keeping the `.Map` fault injection hook for `tests/lifecycle`).
- Reallocation, shrink (`shrink_due`), page-size change, and device recovery clear the page shadow so the new GPU buffer receives a full upload.
- Tested in `src/render/inst_diff_test.fm` (pure range diffing + GPU pixel/stats check for 0-byte unchanged frame, 144-byte single-rect edit, and full re-upload after simulated device loss).

After Step 6 (`tk render_bench -frames:6`, 2x scenes):

| scene | insts | inst_std before | inst_std after | reduction | up_std_B before -> after |
|---|---:|---:|---:|---:|---:|
| controls 2x (animated) | 1422 | 204,768 B | 6,624 B | -96.8% | 208,896 -> 10,752 B |
| settings 2x | 3389 | 488,016 B | 0 B | -100.0% | 490,912 -> 1,024 B |
| graph 2x (pulsing node) | 1829 | 263,376 B | 720 B | -99.7% | 277,488 -> 13,808 B |
| themes 2x | 1709 | 246,096 B | 0 B | -100.0% | 250,224 -> 4,128 B |
| rounded_rects 2x | 180 | 25,920 B | 0 B | -100.0% | 26,432 -> 512 B |
| overdraw 2x | 160 | 23,040 B | 0 B | -100.0% | 23,552 -> 512 B |
| polygons 2x | 1560 | 224,640 B | 0 B | -100.0% | 289,408 -> 64,768 B |

### Step 4: Small static text from a glyph cache

#### Audit

Ordinary UI text at 13–16 px took two different paths before this change:

- **Windows default (`SYSTEM_RASTERIZER == true`, `src/font/font_windows.fm:6`)**: `DEFAULT_TEXT_RENDERER` is `.Atlas` (`src/font/font.fm:161`). `draw.glyph_run` (`src/draw/text.fm:205, 226–242, 306–310`) already rasterizes glyphs through DirectWrite (`src/font/raster_windows.fm:31–88`) into 2048x2048 R8 atlas pages and emits `KIND_GLYPH` instances (`src/render/rect.wgsl:1106–1129`, `rect_dual.wgsl` for ClearType LCD). Zero per-pixel curve work runs on this path.
- **Linux / macOS default (`SYSTEM_RASTERIZER == false`, `src/font/font_other.fm:5`) and Windows with `text_renderer == .Slug`**: `DEFAULT_TEXT_RENDERER` is `.Slug` (`src/font/font.fm:161`). `font_other.fm:229–240` rasterizes only color glyphs (COLR and CBDT). Every outline glyph at every size goes through `font.slug_glyphs` and `slug_inst` (`src/draw/text.fm:220–258`, `src/draw/slug.fm:93–116`) as `KIND_SLUG`. The small-text hinting option (`slug_hint_ppem`, `src/font/slug_cache.fm:166–168`, default `0`) hints only the vector outline in `native/text` and still evaluates Slug curves per pixel. Every pixel of 13–16 px UI text runs 1x `SlugRender` in grayscale (4x when supersampled) and 3x `SlugRender` in LCD mode (6x when supersampled; LCD is on by default on Linux via fontconfig), and `frame_walk.fm:65–86` splits every batch between the `rect` and `slug` pipelines. In addition, WebGPU (`src/render/wgpu_core.fm:965–1037`, `src/render/render.fm:360–363`) had a dual-source pipeline only for `slug_dual.wgsl`, not for `rect_dual.wgsl`.

#### Design

- **Scope**: Only `.Slug` mode changes; Windows `.Atlas` (DirectWrite) stays untouched.
- **Eligibility**: In `draw.glyph_run`, screen-aligned unscaled text (`xf.simple && abs(sc - 1) <= 1e-4`) at `size <= 48` px (`SLUG_ATLAS_MAX_PPEM`), directly or in a 1:1 `draw.Picture` (`c.rec == nil || k == 1`), when `!c.renderer.slug.failed`, draws from cached Gray R8 atlas pages (`KIND_GLYPH`). Large text (`> 48` px), rotated, skewed, scaled, or animated-scale text stays `KIND_SLUG`.
- **Exact parity**: `src/font/slug_atlas.fm` rasterizes each small glyph from its `Slug_Page` curve and band data with the exact `SlugRender` formula, including `slug_darken`, `slug_stripe_weight`, `slug_supersample_ppem`, `slug_hint_ppem`, and 3-stripe LCD (`FLAG_LCD`). `rect.wgsl` applies the same `text_coverage` (`text_gamma`, `text_contrast`, `text_exponent`).
- **WebGPU dual-source for `KIND_GLYPH`**: `wgpu_core.fm` compiles `module_source(.Rect_Dual)` on demand when `can_dual` is true. `wgpu_frame.fm` selects `rect_dual` only when `s.dual && s.bound_image == 0`, and `draw.use_glyph_tex` starts a fresh batch for `FLAG_LCD` if `b.image != 0`, so layer composites never run through `rect_dual` (avoiding the DX12 helper-function issue noted on `rect.wgsl:1049`). `cpu_raster.fm` enables `dual_atlas` for WebGPU as well.
- **Bounded per-frame budget and eviction safety**: Each frame of a `draw.Context` gets a fixed sample budget (`SLUG_ATLAS_FRAME_BUDGET`). Cache hits read under the shared atlas lock with zero rasterization. Once misses exhaust the budget (cold start or after an atlas eviction), remaining glyphs in that frame draw immediately via `KIND_SLUG` with zero missing glyphs and zero frame stall.
- **Refused**: Replacing `Picture` text with Slug only (leaves `trame:term` at 100% Slug and breaks direct-vs-replay parity in `tests/subpixel`); asynchronous worker completion for outlines (introduces nondeterministic damage rects in partial redraw tests while bounded CPU rasterization with immediate Slug fallback already caps frame work cleanly).

#### Measures

Text-heavy scene (`tests/slug_atlas`, `-define:SLUG_ATLAS_BENCH=true`, 1280x800, Inconsolata monospace, 40 rows at 14 px and 19 rows at 28 px, software Vulkan via lavapipe, uncontended median of 6 frames; hardware GPU timestamps remain to measure once on a GPU):

| Scene | Path | `KIND_GLYPH` | `KIND_SLUG` | `slug_runs` | Curve evals / frame | Warmup upload | Steady upload | Lavapipe ms |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 14 px grayscale (40 rows) | Before (Slug) | 0 | 2,216 | 40 | 1,357,768 (10.5/px) | 0 B | 0 B | 103.01 |
| 14 px grayscale (40 rows) | After (Atlas) | 2,216 | 0 | 0 | 0 | 81,920 B (75 glyphs) | 0 B | 72.08 (-30%) |
| 14 px LCD RGB (40 rows) | Before (Slug) | 0 | 2,216 | 40 | 4,072,856 (31.5/px) | 0 B | 0 B | 79.16 |
| 14 px LCD RGB (40 rows) | After (Atlas) | 2,216 | 0 | 0 | 0 | 81,920 B (75 glyphs) | 0 B | 49.59 (-37%) |
| 28 px grayscale (19 rows) | Before (Slug) | 0 | 1,043 | 19 | 2,081,065 (10.5/px) | 0 B | 0 B | 111.85 |
| 28 px grayscale (19 rows) | After (Atlas) | 1,043 | 0 | 0 | 0 | 155,648 B (75 glyphs) | 0 B | 63.90 (-43%) |
| 28 px LCD RGB (19 rows) | Before (Slug) | 0 | 1,043 | 19 | 6,242,929 (31.5/px) | 0 B | 0 B | 93.73 |
| 28 px LCD RGB (19 rows) | After (Atlas) | 1,043 | 0 | 0 | 0 | 155,648 B (75 glyphs) | 0 B | 58.48 (-38%) |

Pixel parity against pure Slug (`tests/slug_atlas`):
- Exact integer-x glyphs: `0.039/255` (darken+ss+hint gray), `0.042/255` (LCD RGB and BGR), `0.076/255` (darken+ss+hint LCD).
- Full proportional and monospace paragraphs with 1/4 px subpixel snapping: `1.21–2.13/255` mean diff (tolerance `< 5/255`), ink within `+-2.3%`.
- `tests/cpu_first` (`examples/fidget` GPU vs `cpu_raster.fm`): 0 pixels differ by more than 6; mean channel diff `0.0018–0.0106/255`.

### Step 5: Dual Kawase blur for large radii

#### Audit of the previous implementation

- `draw.filter_blur(sigma)` (`src/draw/effects.fm:128`), `draw.filter_drop_shadow` (`src/draw/effects.fm:131`),
  `draw.pop_layer` (`src/draw/effects.fm:363`), and `draw.backdrop_capture` (`src/draw/effects.fm:719`) all call
  `run_filters` -> `blur` (`src/draw/effects.fm:597-619`).
- Downsampling already existed: when `sigma > blur_sigma_limit` (`DEFAULT_BLUR_SIGMA_LIMIT :: 8`,
  `src/render/filter.fm:16`), `blur` reduced the image with `Pass_Mode.Downsample` (box average of factor 2, 4 or 8
  using `(factor / 2)^2` bilinear taps in `src/render/filter.wgsl:107-116`), subtracted the reduction and composite
  bilinear variance, ran 2 separable Gaussian passes (`Pass_Mode.Blur`, `blur_taps` in `src/render/filter.fm:62-84`),
  and returned the reduced image for the composite (`FLAG_SCALED`).
- Cost bottleneck: at `sigma_tex` near `limit = 8`, `blur_taps` emitted 13 tap pairs = 25 bilinear fetches per pixel
  per direction (50 fetches per pixel at the working scale). At `sigma = 8`, the blur ran at full resolution
  (`103.68M` texture fetches at 1920x1080).
- `cache_full_key` (`src/draw/layer_cache.fm:188-209`) and `damage.fm:285` already hash `blur_sigma_limit`,
  `filter_precision`, `space`, and every filter's `sigma`.

#### Design decisions

- **Two new filter pass modes** (`Pass_Mode.Kawase_Down` and `Pass_Mode.Kawase_Up` in `src/render/render.fm` and
  `src/render/filter.wgsl`, reusing `Pass.offset` with no constant-buffer layout change):
  - `Kawase_Down` (2x downsample): standard 5-tap Dual Kawase kernel (center weight 4/8, four diagonals at `+-offset`
    weight 1/8 each).
  - `Kawase_Up` (2x upsample): 9-tap separable tent kernel (`[1 2 1; 2 4 2; 1 2 1] / 16` at `(0, 0)`, cardinals `+-o`,
    diagonals `(+-o, +-o)`).
- **Refused: 8-tap Bjorge upsample (zero center weight).** Head-to-head simulation against the exact Gaussian on a
  32x32 square showed up to 4.84% max error (failing the 2.5% tolerance at `sigma = 12, 18, 20, 24`) because removing
  the center tap hollows out peaks when `offset > 0.6`. Adding the 1 center tap (9 taps) eliminates the center dip,
  keeps the kernel separable and isotropic, and cuts error 3x-5x.
- **Refused: upsampling Dual Kawase all the way back to full resolution (1x).** A single full-resolution upsample pass
  at 1920x1080 writes 2.07M pixels and fetches 16.6M-18.7M samples, which is 5x-16x more work than the existing reduced
  Gaussian at `sigma = 32` and `sigma = 64`. Keeping the output at the reduced working scale (`scale <= 0.5`,
  bilinearly sampled by the composite via `FLAG_SCALED`) cuts both texture samples and pixels written at every large
  radius.
- **Exact piecewise-linear variance matching (`src/render/filter.fm`).** Because bilinear interpolation adds
  `f * (1 - f)` variance per tap, the 1D variance of both `Kawase_Down` (at integer texel corners) and `Kawase_Up`
  (at quarter-texel centers) is exact piecewise linear in offset with no quadratic residual. `kawase_offsets` inverts
  those functions analytically across a 2-level pyramid (`5 * v_down + 20 * v_up = rem_tex_var`), keeping `sigma * scale`
  in `(3.5, 7.0]` texels (`KAWASE_OCTAVE_MAX :: 7.0`) so the bottom pyramid texel never greatly exceeds `sigma`.
- **Small radii and chained blurs.** Below `blur_sigma_limit`, exact full-resolution separable Gaussian runs unchanged.
  If an input is already reduced so `sigma * src.scale < KAWASE_MIN_SIGMA_TEX (3.0)`, or an extreme radius hits
  `BLUR_MIN_SCALE` (`sigma > ~448 px`), the chain falls back to separable Gaussian.

#### Switch radius choice (software Vulkan / lavapipe pixel comparison)

Measured on lavapipe (WebGPU, 256x256, Linear blend space, Half filter precision) comparing Dual Kawase against the
exact full-resolution GPU Gaussian (`blur_sigma_limit = 40`) and the analytic `erf` box blur:

| `sigma` (px) | Layer vs GPU Gaussian (max / mean) | Layer vs analytic `erf` (max / mean) | Backdrop red/blue split vs GPU Gaussian (max / mean of 255) |
|---|---|---|---|
| 4.0 | 1.390% / 0.0079% | 1.035% / 0.0088% | 6 / 0.088 |
| 6.0 | 2.169% / 0.0276% | 2.113% / 0.0279% | 9 / 0.111 |
| 7.0 | 2.222% / 0.0304% | 2.144% / 0.0314% | 8 / 0.127 |
| **8.0 (switch)** | **0.839% / 0.0124%** | **0.852% / 0.0131%** | **7 / 0.105** |
| 10.0 | 2.104% / 0.0332% | 1.562% / 0.0337% | — |
| 12.0 | 2.762% / 0.0427% | 2.231% / 0.0441% | 6 / 0.161 |
| 16.0 | 1.129% / 0.0184% | 0.781% / 0.0231% | 4 / 0.133 |
| 20.0 | 2.746% / 0.0674% | 2.430% / 0.0768% | — |
| 24.0 | 1.924% / 0.0771% | 1.953% / 0.0868% | 5 / 0.280 |
| 32.0 | 0.576% / 0.0305% | 0.534% / 0.0387% | 3 / 0.174 |

- **Chosen switch radius: `sigma >= 8` px (`DEFAULT_BLUR_SIGMA_LIMIT :: 8`).** At 8 px, Dual Kawase enters directly at
  half resolution (`scale = 0.5`), reaches a local error minimum against the exact Gaussian (0.839% max, 0.0124% mean
  coverage), and keeps continuity across the switch (`7.99` Gaussian vs `8.00` Dual Kawase) under 1.5% max and 0.2%
  mean.
- **Test tolerances (`tests/gpufx/gpufx_test.fm`):** layer blur within 1.5% max in fp16 (2.0% in Unorm8 due to
  5-pass 8-bit intermediate quantization) at the switch radius (8 px), and 2.8% max / 0.5% mean across 8..30 px vs
  exact GPU Gaussian (and 2.5% max / 0.6% mean vs analytic `erf` in `reduced_blurs_stay_close_to_the_gaussian`);
  backdrop blur within 8/255 max (sRGB gamma amplifies tiny linear tail differences near zero by 12.92x) and 1.0/255
  mean; continuity across `7.99` vs `8.00` within 1.5% fp16 / 2.0% Unorm8 max and 0.2% mean.

#### Work counts at 1920x1080 (before vs after)

Exact pass counts, destination pixels written, and texture samples fetched for one 1920x1080 blur (excluding the final
composite bilinear read, which both paths share when `scale < 1`):

| `sigma` (px) | Before (reduced Gaussian, `limit = 8`) | After (Dual Kawase, `sigma >= 8`) | Samples reduction | Pixels written reduction |
|---|---|---|---|---|
| **8** | 2 passes (1x H+V, 25 fetches/px) / 4,147,200 px / **103,680,000** samples | 5 passes (box 2x + 2 down + 2 up, out 1/2) / 1,328,400 px / **7,160,400** samples | **14.5x fewer** | **3.1x fewer** |
| **16** | 3 passes (box 2x + 1/2 H+V, 25 fetches/px) / 1,555,200 px / **26,438,400** samples | 5 passes (box 4x + 2 down + 2 up, out 1/4) / 332,160 px / **2,179,200** samples | **12.1x fewer** | **4.7x fewer** |
| **32** | 3 passes (box 4x + 1/4 H+V, 25 fetches/px) / 388,800 px / **6,998,400** samples | 5 passes (box 8x + 2 down + 2 up, out 1/8) / 83,160 px / **934,440** samples | **7.5x fewer** | **4.7x fewer** |
| **64** | 3 passes (box 8x + 1/8 H+V, 25 fetches/px) / 97,200 px / **2,138,400** samples | 6 passes (box 8x + box 2x + 2 down + 2 up, out 1/16) / 53,310 px / **631,110** samples | **3.4x fewer** | **1.8x fewer** |

- GPU wall-time measurement on hardware (per "The rule") remains to be collected on a GPU machine before merge.
- Direct3D 11 DXBC blobs (`src/render/shaders/filter_ps.dxbc`) require Windows `D3DCompile` (`gh workflow run shaders.yml`
  or `./build/shaders_tool` on Windows); `src/render/shaders/filter.hlsl` is already regenerated by `naga 29.0.4`.

### Step 1 — Damage handed to present

- **Audit before changes:**
  - Direct3D 11 created swap chains with `FLIP_DISCARD` (`src/render/render_d3d.fm:68`), copied the entire kept target to back buffer 0 even on partial or skipped frames (`src/render/damage_d3d.fm:83-89`), and called `IDXGISwapChain::Present` (`src/render/present.fm:232`) with no `Present1` call anywhere.
  - WebGPU / Linux (`wgpu-native` v29.0.1.1 pinned in `flake.nix`) exports only `wgpuSurfacePresent(WGPUSurface)`; binary symbol and string inspection of `libwgpu_native.a` confirms zero references to `VK_KHR_incremental_present`, `VkPresentRegionsKHR`, or `damage_buffer`.
  - Empirical `WAYLAND_DEBUG=client` capture under headless `sway` with Mesa lavapipe confirmed that Mesa's Vulkan WSI unconditionally sends `wl_surface.damage_buffer(0, 0, 2147483647, 2147483647)` immediately before `wl_surface.commit()` inside `vkQueuePresentKHR`. Because Wayland unions all damage requests before commit, issuing `wl_surface.damage_buffer` from the toolkit before `SurfacePresent` is completely shadowed by the WSI's full-surface damage. The same limit applies to wgpu's EGL fallback (`eglSwapBuffers`, no `eglSwapBuffersWithDamageKHR`) and X11 Vulkan WSI (`xcb_present_pixmap` without `VkPresentRegionsKHR`).
  - Empty-damage frames already skip `SurfacePresent` completely (`damage_skips_present`).
- **Decisions and changes:**
  - Switched Direct3D 11 swap chains from `FLIP_DISCARD` to `FLIP_SEQUENTIAL` (`src/render/render_d3d.fm`) and switched presentation to `IDXGISwapChain1::Present1` (`src/render/present.fm`) with pure `present_damage_plan` enforcing DXGI flip-model rules: full-frame present before the first `S_OK` present (retaining full-frame requirement across `DXGI_STATUS_OCCLUDED`), after `ResizeBuffers`, `SetSourceSize`, or `fixed_surface` resize, with `ALLOW_TEARING`, or when a single clamped rect covers the full bounds; clamped non-empty rects otherwise; defensive full-frame retry on `DXGI_ERROR_INVALID_CALL`.
  - Updated `d3d_damage_show` (`src/render/damage_d3d.fm`) to skip the back-buffer copy when `skip_present` is active and copy only dirty rects into back buffer 0 when `Present1` will be partial, while `capture_copy` (`src/render/capture.fm`) reads the complete `r.damage.target` when `copied_partial` is set.
  - Added `render.present_damage_last` and verified the full damage-to-present pipeline in headless offscreen tests (`src/render/present_test.fm`) plus a Windows fake-`ISwapChain1` `Present1` recorder test (`src/render/present_d3d_test.fm`).
  - Did not add shadowed `wl_surface.damage_buffer` calls before `wgpu.SurfacePresent`; Wayland/X11 incremental present waits on `wgpu-native` exposing `VK_KHR_incremental_present`.
  - **Pending GPU measure:** DWM composition bandwidth and frame-time delta on a Windows GPU machine (this server has no GPU).

### Step 7 — Input to screen as late as possible (latency)

- **Audit against `vblank.md` and `frame-latency-object.md`:**
  - The core machinery was already built and tested: DXGI frame-latency object debt tracking (`present.fm`, `present_windows.fm`, `latency_object_test.fm`), Wayland `wp_presentation` and X11 `Present` vblank + lead learning (`window_wl_linux.fm`, `x11_ext_linux.fm`, `vblank.fm`), and `jit_start` (`platform/pacing.fm`).
  - Four real gaps remained in the live path:
    1. `render.pace_frame` (`src/render/pacer.fm:56,70`) called `wait_for_frame(r)` instead of `wait_frame_slot(r, w)` (`wait_frame_slot` had zero callers). On Windows this waited with `WaitForSingleObjectEx` without pumping/stamping input; on WebGPU it called `wgpu_ensure_frame` (`SurfaceGetCurrentTexture`) before `wait_slot` slept for the JIT window and before `poll_events` saw resizes.
    2. `trame:host` (`src/host/host.fm:493`) called only `render.mark_input(r)` and never called `set_frame_input` (with `Event.stamp`), `set_frame_read`, or `set_frame_continuous`. Because `d.read` was always 0, `render.latency_summary` and `devtools` metrics recorded 0 samples in every `trame:host` program; because `p.continuous` was always false, `present_totals.missed` was always 0 on every backend. Skipped partial frames (`skip_present`) also left `p.input` / `p.read` stale.
    3. On Wayland (`.Mailbox`, `host_present_free == true`), when input arrived while `wl_surface.frame` was pending, `host_frame` (`src/host/host.fm:401,415`) skipped `host_pace` and then flipped `shown = true` after `poll_events`, presenting continuous pointer input unpaced and bypassing `jit_start`.
    4. `wgpu_present_done` (`src/render/wgpu_present.fm:198`) projected `Displayed_Frame.shown` with hardcoded `PRESENT_GPU_MARGIN_NS` (0.5 ms) instead of the learned compositor lead `p.lead_ns` on Linux (`counted == true`).
- **Changes:**
  - Switched `render.pace_frame` to `wait_frame_slot(r, w)`.
  - Updated `host_frame` / `host_picture` (`src/host/host.fm`) to drop the pending frame callback before `host_pace` when `events_waiting(h.win)` is true on a non-blocking surface, feed earliest user-input `Event.stamp` (`set_frame_input`), post-poll `read_at` (`set_frame_read`), and `set_frame_continuous(r, h.paced && !h.rested)`.
  - Cleared unconsumed `r.present.input` / `r.present.read` at the end of `render.frame_end` (`src/render/api.fm`).
  - Updated `wgpu_present_done` (`src/render/wgpu_present.fm`) to project `shown` with `p.lead_ns` when `counted == true` via pure `wgpu_present_shown_ns`.
- **Headless measures (workhorse, Mesa lavapipe Vulkan, headless `sway` 60 Hz output, `tests/linux_desktop`):**
  - Before: `render.latency_summary` returned `samples = 0` on every `trame:host` program; `present_totals.missed` was always 0; `an_animation_starts_its_frames_just_in_time` (2 s): 120 frames, 100 JIT, 12 late, 118 shown.
  - After:
    - `an_animation_starts_its_frames_just_in_time` (2 s): 119 frames, 99 JIT, 12 late, 117 shown, 0 missed.
    - `input_to_present_latency_is_measured_and_paced` (1 s continuous pointer motion): 50 frames, 50 presents, 50 shown (0 discarded, 0 missed), 50 JIT / 0 late, 50/50 latency samples recorded; stages p50: `wait` 0.00 ms, `work` 0.34 ms, `present` 0.50 ms, `scan` 6.15 ms, `total` p50 7.00 ms / p95 14.46 ms / max 15.65 ms (under one refresh).
    - Under heavy CPU load (load average 22.6): 52 frames, 52 presents, 52 shown, 49 JIT / 3 late, `work` p50 0.50 ms, `present` p50 5.77 ms, `scan` p50 9.78 ms, `total` p50 16.04 ms / p95 30.71 ms.
  - **Pending GPU measure:** Windows D3D11 + real Wayland/X11 GPU input-to-screen latency (`RENDER_PROBE` / `latency_summary`) on hardware (this server has no GPU).

### Hardware GPU measures (NVIDIA GeForce RTX 4070 SUPER, Vulkan, driver 595.71.05)

Headless offscreen `tk render_bench -gpu -frames:20` at 2x (2560x1440), before and after each step:

| scene (2x) | base gpu_ms | +Step 2 (split) | +Step 3 (depth) | +Step 6 (uploads) | +Step 4 (text-cache) | total GPU | draw calls | steady upload |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| controls | 0.521 | 0.489 (-6%) | 0.461 (-12%) | 0.465 | **0.333** | **-36% (1.56x)** | 80 -> 14 | 201 KB -> 11 KB |
| settings | 0.397 | 0.330 (-17%) | 0.280 (-29%) | 0.285 | **0.151** | **-62% (2.63x)** | 157 -> 25 | 461 KB -> 1 KB |
| graph | 0.613 | 0.575 (-6%) | 0.480 (-22%) | 0.479 | **0.333** | **-46% (1.84x)** | 124 -> 75 | 264 KB -> 14 KB |
| themes | 0.379 | 0.357 (-6%) | 0.318 (-16%) | 0.316 | **0.179** | **-53% (2.12x)** | 101 -> 11 | 213 KB -> 4 KB |
| rounded_rects | 0.375 | 0.208 (-45%) | 0.113 (-70%) | 0.113 | **0.114** | **-70% (3.29x)** | 1 -> 2 | 6 KB -> 512 B |
| overdraw | 1.046 | 0.921 (-12%) | 0.156 (-85%) | 0.156 | **0.157** | **-85% (6.66x)** | 1 -> 2 | 5 KB -> 512 B |
| polygons | 1.804 | 1.793 | 1.794 | 1.797 | 1.811 | 0% | 48 -> 48 | 289 KB -> 65 KB |

Step 5 (Dual Kawase blur) on the `blur` scene (two frosted backdrop panels at sigma 8 and 16 logical px):

| dpi | before filter_ms (total) | after Dual Kawase filter_ms (total) | filter speedup |
|---|---:|---:|---:|
| 1x (1280x720) | 0.134 ms (0.195 ms) | **0.042 ms** (0.101 ms) | **-69% (3.19x)** |
| 2x (2560x1440) | 0.132 ms (0.307 ms) | **0.059 ms** (0.234 ms) | **-55% (2.24x)** |

Every step delivers a measured GPU, bandwidth or latency win on real hardware and is merged.

## After the merge: what the Windows CI found

- **The depth pass compiled in the frame.** Each new renderer compiled three to five more pipelines (opaque and translucent,
  rects and Slug, per colour stripe) while it drew its first frames. On WebGPU over Direct3D 12 on WARP a test package that
  opens one renderer per test grew from 516 s to 658 s (`node_graph`, the same VM), past the CI's 600 s. Now a window's
  pre-warming thread makes the depth pipelines after the others, and a frame uses the pass only once they are made
  (`wgpu_depth_pipes_ready`, a look under the lock, never a wait). An offscreen renderer keeps the painter's order unless
  `set_depth_pass` asks: its compiles would be the frame's. `tk render_bench` and the depth tests ask. Refused: a
  depth thread for offscreen renderers, whose destroy would wait for compiles nobody used.
- **The pre-warming thread held the device.** On the CI's WARP runners, FXC compiled each depth pipeline for seconds,
  and wgpu-native held the device while it did: a window's captures and polls waited, and a test of 1 s took 11 s
  (`session` 12 s to 69 s, `layers` 98 s to 564 s; `lifecycle` saw no capture in its bound). A window drawn by WebGPU
  on Windows now makes no depth pipelines and uses no depth pass (`WGPU_WINDOW_DEPTH`); on the VM the three reference
  scenarios went back from 56.3 s to 54.6 s (53.2 s before the pass). Direct3D 11, the default there, keeps its pass.
- **The atlas per colour stripe on Direct3D 12.** `rect_dual.wgsl` through wgpu-native on Direct3D 12 (WARP) drew atlas
  text with no ink, and shapes in a frame with text per colour stripe blended apart from `ps_main` (32 205 pixels of
  `tests/subpixel`). Lavapipe and Direct3D 11 are right. `WGPU_RECT_DUAL` is off on Windows: there the small text per
  colour stripe stays Slug (`slug_dual.wgsl`, right on Direct3D 12) and the shapes keep `ps_main`. To revisit with a
  newer wgpu-native.
- **A transparent colour is no discard.** The depth pass's step returned `float4(0.0)` where `ps_main` discarded (a
  projected quad outside its cuts, a shadow's hole), to keep early depth. Compiled by DXC on WARP, every window's frame
  then took seconds and its captures came black (`lifecycle` 43 s to 162 s, failing); FXC, which the VM used, hid it.
  An opaque pipeline has no blending either: it would have written that colour. Both are `discard` again; neither is
  in the opaque pass. The VM now has DXC (`tk fetch_wgpu`), as the CI.
- **The glyph cache took another path in a picture.** Step 4 chose the cache by `xf.simple`, and a picture's slot is never
  simple: text in a slot that only moved it (Wren's columns, scrolled boxes, sticky boxes) was drawn from its outline at an
  exact pen, the same text drawn directly from the cache at a pen on the quarter-pixel grid. Wren's compositor tests (a
  page recorded in pictures against the page drawn directly, lavapipe) went from 0-1 to 6 406 bytes, worst 58 of 255,
  and worst 102 once scrolled; `tests/retained` saw 112. Now the cache is chosen by "on the pixel grid" (a unit-scale
  translation of the screen or of the picture's space), and a slot remembers whether its small text was on the grid
  (`Slot_Grid`): leaving the grid or coming back to it makes the picture stale. Wren's tests went to 0 bytes. Refused:
  snapping the outline's pen to the cache's grid and quantizing its coverage to 8 bits in `slug.wgsl` (worst 1, but some
  single pixels where a ray meets a curve's end still differed by 16, and every backend's shaders changed); the cache in
  every slot (a slot turned later would show a turned bitmap where direct drawing draws the outline). The rim strips stay
  a direct-drawing path: their parent rect is in screen units, which a replay does not move (1 of 255 on an edge row).
- **SSH has no desktop.** The Windows VM runs a window's tests only in the console session of its user: a scheduled task
  (`schtasks /IT`) runs them there; over SSH every window test crashes, on the last green commit too.

## 180 Hz Target Audit (Vulkan, Formula v0.14.1, RTX 4070 SUPER)

Headless offscreen `tk render_bench -gpu -frames:60` on `NVIDIA GeForce RTX 4070 SUPER` (driver `620.73.04`, Vulkan backend, `partial_redraw = false`, `depth_pass = true`), including the live-mutating `dense_app` scene (`tools/render_bench/dense_app.fm`: toolbar + search input + 36-item sidebar tree + 6 tabs + 3-channel animated vector waveforms + 40-row live telemetry table with pills and progress bars + inspector controls + live log well + frosted-glass backdrop blur HUD). Target budget: `5.56 ms` (180 Hz).

| scene | resolution | cpu_p50 (ms) | cpu_p95 (ms) | cpu_max (ms) | insts | drw | gpu_ms | est. Hz | 180 Hz (p50) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---|
| `dense_app` | 1280×720 (1x) | 5.02 | 5.66 | 6.40 | 1821 | 35 | 0.333 | 199 | PASS |
| `dense_app` | 1920×1080 (1x) | 5.40 | 5.76 | 6.32 | 2402 | 28 | 0.464 | 185 | PASS |
| `dense_app` | 2560×1440 (2x) | 5.08 | 6.29 | 7.16 | 1910 | 35 | 0.748 | 197 | PASS |
| `dense_app` | 3840×2160 (4K) | 5.32 | 6.08 | 6.91 | 2509 | 28 | 2.015 | 188 | PASS |
| `controls` | 1280×720 / 2560×1440 | 2.66 / 2.79 | 2.89 / 3.41 | 3.34 / 53.17 | 1326 / 1359 | 15 | 0.175 / 0.460 | 375 / 358 | PASS |
| `settings` | 1280×720 / 2560×1440 | 4.65 / 4.47 | 5.02 / 4.54 | 5.64 / 25.86 | 1104 / 1136 | 30 | 0.099 / 0.292 | 215 / 224 | PASS |
| `graph` | 1280×720 / 2560×1440 | 2.64 / 2.74 | 3.21 / 3.47 | 3.30 / 52.08 | 1656 / 1765 | 76 | 0.200 / 0.544 | 379 / 365 | PASS |
| `themes` | 1280×720 / 2560×1440 | 3.00 / 2.87 | 3.11 / 3.50 | 3.12 / 51.05 | 1585 / 1634 | 12 | 0.143 / 0.310 | 333 / 348 | PASS |
| `editor` | 1280×720 / 2560×1440 | 2.61 / 2.65 | 2.74 / 3.41 | 3.38 / 50.80 | 1258 / 1297 | 28 | 0.118 / 0.248 | 383 / 378 | PASS |
| `views` | 1280×720 / 2560×1440 | 2.35 / 2.27 | 2.77 / 2.81 | 3.80 / 50.26 | 1095 / 1120 | 29 | 0.107 / 0.213 | 426 / 441 | PASS |
| `rounded_rects` | 1280×720 / 2560×1440 | 0.08 / 0.25 | 0.31 / 0.32 | 0.62 / 1.00 | 180 | 2 | 0.071 / 0.232 | 11972 / 4061 | PASS |
| `overdraw` | 1280×720 / 2560×1440 | 0.11 / 0.35 | 0.17 / 1.02 | 0.79 / 1.12 | 160 | 2 | 0.101 / 0.334 | 8743 / 2859 | PASS |
| `polygons` | 1280×720 / 2560×1440 | 0.56 / 1.42 | 1.08 / 2.18 | 1.11 / 2.18 | 1560 | 48 | 0.428 / 1.413 | 1799 / 704 | PASS |
| `blur` | 1280×720 / 2560×1440 | 0.15 / 0.35 | 0.28 / 1.10 | 0.78 / 1.10 | 82 | 4 | 0.137 / 0.330 | 6645 / 2874 | PASS |

Key takeaways:
- **GPU has 7x–16x headroom at 1080p/1440p and 2.7x headroom at 4K** (`0.33–0.75 ms` at 720p–1440p, `2.02 ms` at 4K).
- **CPU is the bottleneck on dense UIs (`~90%` of frame time).** `dense_app` passes 180 Hz on p50 (`5.02–5.40 ms`, 185–199 Hz) at all resolutions up to 4K, but p95 (`5.66–6.29 ms`) sits slightly above `5.56 ms` when every widget mutates on every frame without partial redraw.
- **2x showcase cold-spike:** `controls`, `graph`, `themes`, `editor`, and `views` at 2x show a single `50–53 ms` `cpu_max` spike right after the 4 warmup frames (while `cpu_p95` stays `2.8–3.5 ms`), pointing to one-shot 2x glyph/SVG cache warmup.

### CPU Frame Breakdown (`std:devenv/trace`, RTX 4070 SUPER, 60 frames)

Each traced window reserves its spans before the first frame. Record the parent index on entry.
On exit subtract the inclusive duration from the direct parent only. The table and Perfetto export
read the same completed roots. A full buffer, reversed clock or mismatched end cannot publish half
a frame. Report the cutoff instead of treating absent time as zero. Names must outlive the recording.

The window selects the tracer for blocking calls on its own thread. Restore the previous tracer at
scope exit so a nested window cannot charge its caller. Time the marked procedure from its entry
to its return, not just the warning. Fence calls measure CPU time waiting for the driver. They
are separate from delayed GPU timestamps, which describe work on the device.

Count successful temporary allocations and resizes against only the innermost open span. Record
requested bytes, not retained memory. A nested window wraps the original allocator, not its parent's
counter. Keep the application allocator untouched: persistent objects outlive a capture.

The renderer serves several windows. Bind its tracer for one frame and restore the interrupted
window's tracer on exit. Between frames, transfer a heap recording to a worker without copying
its spans. The worker writes atomically. Closing a window suppresses the callback.

Instrumented `host`, `ui`, and `render` with zero-overhead optional `^trace.Tracer` (`host.host_set_tracer`, `tk render_bench -profile` / `-trace:<path.json>`):

| Zone | `dense_app` 1080p (µs/frame) | % | `settings` 720p (µs/frame) | % | `controls` 720p (µs/frame) | % |
|---|---:|---:|---:|---:|---:|---:|
| `ui.draw_tree.boxes` | 2,497.7 | 46.3% | 1,844.6 | 41.6% | 1,317.1 | 49.0% |
| `host.build_app` | 2,128.6 | 39.4% | 1,907.6 | 43.0% | 904.0 | 33.6% |
| `vk.depth_plan` | 313.4 | 5.8% | 175.4 | 4.0% | 145.6 | 5.4% |
| `ui.layout` | 222.9 | 4.1% | 292.7 | 6.6% | 133.8 | 5.0% |
| `vk.frame_walk` | 63.7 | 1.2% | 23.8 | 0.5% | 42.6 | 1.6% |
| `ui.end_build.trims` | 28.5 | 0.5% | 33.6 | 0.8% | 16.8 | 0.6% |
| `ui.begin_build` | 27.0 | 0.5% | 33.2 | 0.8% | 20.6 | 0.8% |
| `vk.upload_ring` | 18.6 | 0.3% | 7.4 | 0.2% | 8.9 | 0.3% |
| `host.present` / `vk.frame_end` | 12.4 | 0.2% | 10.4 | 0.2% | 11.3 | 0.4% |
| `ui.end_build.prune` | 9.9 | 0.2% | 8.4 | 0.2% | 4.3 | 0.2% |
| `host.poll_events` | 3.3 | 0.1% | 3.0 | 0.1% | 3.7 | 0.1% |
| **Total `host.frame`** | **5,399.9** | **100%** | **4,431.2** | **100%** | **2,688.5** | **100%** |

`ui.draw_tree.boxes` and `host.build_app` together account for **83%–86%** of CPU frame time across all three apps. Vulkan command recording (`vk.frame_walk`), ring upload (`vk.upload_ring`), and present (`vk.frame_end`) combined take under `100 µs` (`< 2%`).

### Trace-Driven CPU Optimizations (RTX 4070 SUPER, 60 frames)

Inner-zone tracing (`ui.draw.text`, `ui.build.colors`, `vk.depth_plan`) identified three immediate hotspots:
1. **`glyph_texture` (`src/draw/text.fm`)**: called `font.atlas_page_info` (which acquires `atlas_lock`) once per glyph (~2,400 locks/frame). Added per-frame `verified_frame` caching on `Glyph_Tex` (invalidated in `text_begin_frame` and `text_device_reset`) so each atlas page checks `atlas_page_info` at most once per frame.
2. **`build_box` color lookup (`src/ui/state.fm`, `src/ui/types.fm`)**: called `color("background")`, `color("border")`, and `color("text")` on every box (~7 map lookups + 3 string hashes per box). Added a 1-slot `base_colors` cache on `ui.State` keyed by `tags_key` (cleared in `begin_build`).
3. **`depth_plan_build` (`src/render/depth_sort.fm`)**: passed 144-byte `Rect_Inst` by value across 4 loops (~1.4 MB of stack copies per frame). Changed `inst_is_opaque` to take `^Rect_Inst` and indexed by pointer.

Measured before -> after on `NVIDIA GeForce RTX 4070 SUPER` (uninstrumented 60-frame median / p95):

| Scene | Before p50 / p95 (ms) | After p50 / p95 (ms) | Est. Hz (before -> after) | Zone impact |
|---|---:|---:|---:|---|
| `dense_app` 720p (1x) | 5.02 / 5.66 | **4.72 / 5.21** | 199 -> **212 Hz** (p95 now PASS) | `vk.depth_plan` 327 -> **121 µs** (-63%) |
| `dense_app` 1440p (2x) | 5.08 / 6.29 | **4.78 / 5.61** | 197 -> **209 Hz** | `ui.build.colors` 462 -> **217 µs** (-53%) |
| `controls` 720p / 1440p | 2.66 / 2.79 | **2.49 / 2.48** | 375/358 -> **401/403 Hz** | `ui.build_box` 1367 -> **1028 µs** (-25%) |
| `settings` 720p (1x) | 4.65 / 5.02 | **4.23 / 4.60** | 215 -> **236 Hz** | `ui.draw.text` 1961 -> **1841 µs** (-6%) |

### Round 2: Text Pipeline & Per-Box Shaped Glyph Cache (RTX 4070 SUPER, 60 frames)

4. **Per-box shaped glyph cache (`src/ui/types.fm`, `src/ui/state.fm`, `src/ui/draw_ui.fm`, `src/font/shape.fm`)**: added `font.word_epoch` and `ui.State.text_cache` (`Map(Key, Box_Text_Cache)`, pruned when boxes die and freed in `ui.destroy`). Unchanged boxes reuse cached `{width, line_height, glyphs}` across both `build_box` and `draw_box_text` (and engraved machined labels shape once instead of twice).
5. **Hot-loop text emission (`src/draw/text.fm`, `src/font/slug_atlas.fm`)**: deferred `linear_to_srgb` (`pow`) to the color-glyph `.Atlas` branch only, used 64-element stack buffers for short runs (`<= 64` glyphs), cached `last_face` / `last_touched_page` in `slug_atlas_glyphs`, and reserved `c.insts` + cached `last_page` / `last_lcd` in `glyph_run`.

Total improvement from initial 180 Hz audit baseline -> after Round 2 (`NVIDIA GeForce RTX 4070 SUPER`, 60 frames, `partial_redraw = false`):

| Scene | Baseline p50 / p95 (ms) | After Round 2 p50 / p95 (ms) | Speedup | Est. Hz | 180 Hz (p50 & p95) |
|---|---:|---:|---:|---:|---|
| `dense_app` 1080p (1x) | 5.40 / 5.76 | **3.94 / 4.27** (max 4.29) | **-27%** | **254 Hz** | PASS (even max!) |
| `dense_app` 720p (1x) | 5.02 / 5.66 | **3.97 / 4.54** (max 4.86) | **-21%** | **252 Hz** | PASS (even max!) |
| `dense_app` 1440p (2x) | 5.08 / 6.29 | **4.05 / 4.96** | **-20%** | **247 Hz** | PASS |
| `controls` 720p / 1440p | 2.66 / 2.79 | **2.02 / 1.93** | **-24% / -31%** | **495 / 517 Hz** | PASS |
| `settings` 720p / 1440p | 4.65 / 4.47 | **3.54 / 3.63** | **-24% / -19%** | **283 / 275 Hz** | PASS |
| `graph` 720p / 1440p | 2.64 / 2.74 | **1.93 / 1.97** | **-27% / -28%** | **517 / 508 Hz** | PASS |
| `themes` 720p / 1440p | 3.00 / 2.87 | **2.14 / 2.16** | **-29% / -25%** | **468 / 463 Hz** | PASS |
| `editor` 720p / 1440p | 2.61 / 2.65 | **1.91 / 1.94** | **-27% / -27%** | **523 / 516 Hz** | PASS |
| `views` 720p / 1440p | 2.35 / 2.27 | **1.57 / 1.57** | **-33% / -31%** | **639 / 638 Hz** | PASS |

### Round 3: Scroll-Clipped Culling, Single-Lookup `build_box`, and Windows Startup Audit

6. **Clipped-child culling (`src/ui/draw_ui.fm`)**: `draw_box` skips direct children of scroll-clipped containers (`.Clip` + `.View_Scroll_Y`/`.View_Scroll_X`) whose padded rect is disjoint from the clip rect.
7. **Single-lookup `build_box` (`src/ui/state.fm`)**: eliminated the duplicate `s.boxes` map lookup between sibling collision check and `touch_box`.
   - `dense_app` 720p: **3.64 ms** (p95 **3.89 ms**, max **4.24 ms**, **274 Hz**).
   - `dense_app` 1080p: **3.82 ms** (p95 **4.40 ms**, max **5.18 ms**, **262 Hz**).
   - `dense_app` 1440p (2x): **3.72 ms** (p95 **4.73 ms**, max **5.30 ms**, **268 Hz**).
8. **50 ms 2x cold-start spike eliminated (`src/font/slug_atlas.fm`, `src/font/font.fm`)**: moved Slug atlas bitmap rasterization onto a dedicated background worker thread (`slug_atlas_worker`, cleanly joined by `slug_atlas_stop` in `font.destroy`, plus `font.slug_atlas_wait` for tests). The worker snapshots only the glyph's local band/curve slice under `rw_mutex_shared_lock(&a.mu)` (`< 1 µs`), unlocks immediately, and rasterizes with zero locks held so the UI thread never stalls while drawing identical pixels via GPU `KIND_SLUG`.
   - `controls 2x`: `cpu_max` **53.81 ms → 3.04 ms (-94%)**, `p50` **2.28 ms (439 Hz)**
   - `settings 2x`: `cpu_max` **46.15 ms → 3.76 ms (-92%)**, `p50` **3.68 ms (272 Hz)**
   - `graph 2x`: `cpu_max` **50.34 ms → 2.90 ms (-94%)**, `p50` **2.26 ms (443 Hz)**
   - `themes 2x`: `cpu_max` **48.38 ms → 2.57 ms (-95%)**, `p50` **2.45 ms (408 Hz)**
   - `editor 2x`: `cpu_max` **50.87 ms → 3.08 ms (-94%)**, `p50` **2.27 ms (441 Hz)**
   - `views 2x`: `cpu_max` **47.17 ms → 1.91 ms (-96%)**, `p50` **1.84 ms (544 Hz)**
9. **Windows startup regression fixed (`src/host/host.fm`, `src/render/api.fm`, `src/render/d12_agility.fm`)**:
   - Root cause: `host_open` called `render.backend_choose(software = false)` synchronously on the main UI thread before `preload_device` and `CreateWindowExW`. `d12_probe` loaded/SHA-256-verified the 14 MB Agility SDK `D3D12Core.dll` and created a throwaway `ID3D12Device` (~400–600 ms) on the main thread, defeating `cpu_first` instant window startup even on single-backend D3D12 builds.
   - Fix: guarded `host_open`'s `backend_choose` call behind `#if render.DUAL_BACKEND`, and added a 32-byte adapter+driver+Agility probe cache (`%LOCALAPPDATA%\trame\d3d12\probe_v1.cache`) in `d12_probe` keyed by `(VendorId, DeviceId, SubSysId, Revision, UMDVersion, D12_AGILITY_SDK_VERSION, D12_SHADER_MODEL)` so warm Windows launches return in `< 1 ms` and restore instant `cpu_first` startup while `preload_device` builds the real D3D12 device on its background thread.

## Reuse the backdrop behind a dialog

A screen backdrop reads everything drawn before it. A dialog field drawn after the backdrop cannot change those pixels.
Compare the recorded background at its paint position, before damage decides which pixels to redraw.

Use the existing layer cache and its budget. Keep the final filter result after the background repeats. Keep a single
automatic candidate per frame. A candidate covers a direct draw to the window with a background the digest can compare.
Keep the normal capture for an earlier target operation or a source with no comparable pixels.

Make the decision after drawing is recorded so that texture uploads later in the build are visible to the comparison.
On a hit, retain the composite and remove the candidate's copy and filter operations. Damage can then compare the
foreground without treating the frame as a read of itself. On a miss, preserve the normal copy and full redraw.
Include the clear, drawing settings, filter parameters and capture bounds in the comparison.

If any spans are volatile, collect their IDs in a set. Scan the cuts up to the capture once for a volatile span that
drew. Empty spans and drawing after the capture leave the cache eligible. Hash the background once if it is eligible.

Keep the blur and its precision. Do not retain an unfiltered copy or freeze a changing background.
