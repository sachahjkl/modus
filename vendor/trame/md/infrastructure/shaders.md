# Shaders: Bento, compiled by Shokado

The renderer's shaders are written in Bento and compiled ahead of time by Shokado (<https://shokado.org>), the same on every
system: SPIR-V for the Vulkan backend, DXIL for the Direct3D 12 backend. No shader compiler runs in a program, and no other
compiler runs in the build: no naga, no DXC, no FXC.

## Why

- **One source, two targets, one compiler.** Our backends need SPIR-V and DXIL. With WGSL, SPIR-V came from naga and DXIL from
  naga's HLSL compiled by DXC: two translators, a Rust crate to build, and a DLL pair to fetch on Windows. Shokado writes both
  from one IR, with no other compiler in between.
- **A language that checks what WGSL left to chance.** Bento proves the uniformity of derivatives and implicit-level samples
  at compile time, through calls. Its floating point is strict IEEE unless a block asks otherwise, so a driver does not contract
  our arithmetic differently from one GPU to another.
- **Variants without text surgery.** `rect_dual.wgsl` needed its own module, an `enable` line and a string replacement that
  turned `ps_main` into a function. In Bento the dual-source variants are entry points beside the others, over the same
  function (`frame.bento`: `ps_main_dual`, `ps_slug_dual`).
- **Modules and a linker.** An application shader is a module `app` compiled against the renderer's module `rect` and linked
  with the renderer's entry point (`app.bento`). It is not a concatenation of source texts.

## Decisions

- **Sources.** `src/render/rect.bento` (module `rect`: the instanced quads' types, functions, `vertex` and `shade`, and the
  application shaders' interface), `slug.bento` (module `slug`), `frame.bento` (the entry points of the main pass),
  `filter.bento`, `video.bento`, `mip.bento`, `canvas.bento`, `app.bento` (the entry point of an application shader).
  `src/ui/licence_card.bento` and `tests/appshaders/test.bento` are application shaders.
- **Resources are parameters.** Bento has no global resources. A struct with bindings can only be an entry point's parameter
  or result: it cannot be passed whole or exported. The entry points pass the storage tables as `&storage` references, the
  textures and samplers as plain structs (`rect::Textures`), and the frame's two constant buffers as a context
  (`with rect::Uniforms`). WGSL's `var<private>` state became parameters and results (`rect::Corner`; `shade` returns the
  stripe weights that `ps_main_dual` reads).
- **One blob per entry point.** Shokado generates one entry point at a time for a GPU target. `src/render/shaders/` holds
  `<entry>.spv` and `<entry>.dxil` for each entry point, and a pipeline takes a vertex module and a fragment module.
- **Bindings: Shokado's numbering, adopted by both backends.** Each kind is numbered from 0. On Vulkan, set 0 holds the
  constant buffers and then the storage buffers (`storage(n)` at binding `C + n`, `C` the module's count of constant buffers),
  set 1 holds the textures, set 2 the samplers. On Direct3D 12 these are `b` and `u` registers in space 0, `t` in space 1 and
  `s` in space 2. The frame: `constant(0..1)` Globals and Replay, `storage(0..7)` xforms, clips, points, grads, slots, rclips,
  rpoints, rgrads, `texture(0..4)` atlas, image, backdrop, slug_curves, slug_bands, `sampler(0..2)` samp, samp_img, samp_wrap.
  An application shader adds `storage(8)` (its parameters) and `texture(5..8)` (its four textures). The Vulkan backend's layouts
  follow this numbering. Set 2 holds the three samplers, immutable, in one descriptor set made with the device and bound as it
  is: never pushed, as lavapipe on Windows sampled nothing through an immutable sampler of a push set. Every module's
  `sampler(0)` is bilinear and clamped, so the filter, mip and video passes use the same set. Set 1 is pushed. A filter pass's and
  a video picture's set 0 is one constant buffer at a dynamic offset in the slot's ring (`vk_constants_set`). The mip and copy
  passes have an empty set 0.
- **Clip space is Direct3D's, y up.** Shokado writes the position as the source gives it, on every target. naga flipped y for
  Vulkan; Shokado does not. The Vulkan backend flips it with a viewport of negative height (`vk_viewport`).
- **DXIL is Shader Model 6.9.** Shokado's DXIL generator writes vectors as vectors (`RawBufferVectorLoad`), so 6.9 is its
  minimum, and 6.8 is not an option. A program embeds the Agility SDK's runtime (1.620, [gpu-backends.md](gpu-backends.md));
  tests and CI put WARP 1.0.22 beside their executables. `tk fetch_d3d12` pins both. A device without Shader Model 6.9
  fails Direct3D 12 init with `Init_Error.Shader_Model`, and `backend_choose` selects Vulkan at runtime when available.
- **The container is signed by Shokado.** Shokado writes the DXBC checksum (the modified MD5 of the container), the one the
  runtime checks. Nothing signs or validates it after Shokado.
- **tools/shaders runs Shokado's tools** (`bto-c`, `skd-link`, `skd-llc`), not its C library. These tools are Shokado's
  documented interface. The boundary is a command line and files, and the build gets no binding to keep in step with an alpha
  header. In the Nix shell the tools come from the flake, built from the source release. Elsewhere `tk fetch_shokado` unpacks the
  same release's build, pinned by SHA-256. The output is byte-identical between the two (checked: SPIR-V and DXIL of
  `frame.bento` from the Linux build and from the Windows release), so `-check` gives one answer on every system.
- **Fingerprints.** `render/shaders/bento.sha256` is the SHA-256 of the Bento sources, Shokado's version, and the `skd-llc`
  flags (`render.bento_hash`): tests/shaders fails when a source or flag changed and the blobs were not written again. An application shader
  keeps its checked fingerprint: `create_app_shader` refuses a blob built from other sources, the toolkit's `rect.bento` and
  `app.bento` included.
- **No WGSL is left.** Direct3D 11, the last user of naga's HLSL and FXC's DXBC, is gone: both backends load Shokado's
  blobs, Vulkan the `.spv`, Direct3D 12 the `.dxil`.
- **The canvas** (`canvas.bento`) is drawn by Direct3D 12 (`d12_canvas.fm`).

## Parity with the WGSL build

The offscreen pixel suites ran on lavapipe under the validation layer, once with naga's SPIR-V and once with Shokado's
(remapped to the old layouts for this comparison, in the test only). The two runs read back 985 pictures. 830 were identical byte for byte.
The other pictures differ by 1/255 at most, except in `gpufx`, where they differ by 6/255 at most, on 60 pixels at most.
The difference is arithmetic order: Bento is strict IEEE (`NoContraction`), naga's SPIR-V let the driver contract. Every suite
passed as it did with naga, and `retained` failed the same two tests as with naga. With the layouts on Shokado's numbering the
suites pass again on lavapipe, on Linux and on Windows.

## Shokado's open bugs (0.1.1-alpha)

Found while porting. Each one has its repro in the report of the work that found it.

- **DXIL: a vertex shader that uses a storage buffer misses the flag `UAVsAtEveryStage`.** The validator says "Flags must
  match usage" (declared and actual flags differ by bit 16). `vs_main` and `vs_slug` read the transform and slot tables. No
  workaround in our source: the D3D12 runtime does not run the validator, and every Direct3D 12 device supports UAVs at every
  stage.

Fixed in `0.1.1-alpha` (the harmless workarounds in `app.bento` and `canvas.bento` remain in place):

- **DXIL: a gap in the input locations wrote a semantic index table the validator refused** ("In 'SemanticIndexTable', '1' is
  not used"). Fixed in Shokado `0.1.1-alpha` (`0993a897`).
- **skd-link refused a module: "alloca isn't with the allocas at the top of the body"**, for `canvas.bento`'s `shape_coverage`
  with its local array declared after its early returns. Fixed in Shokado `0.1.1-alpha` (`c2e5fd4c`).

## Refused

- **Keeping WGSL with naga.** naga gives SPIR-V, but DXIL still needs DXC. The WGSL source also hid the composition of
  modules in string concatenation.
- **Slang.** It writes SPIR-V itself but needs DXC for DXIL, and it is a large C++ code base to build or fetch.
- **DXC.** It is a large C++ compiler and a pair of DLLs on Windows only. It is also the source of a bug we already worked around
  (the `discard` that WARP compiled wrongly).
- **Rewriting the SPIR-V's bindings in tools/shaders** to keep the old Vulkan layouts. That makes a table per shader, a binary
  pass on every blob, and a numbering that Direct3D 12 does not share. Adopting Shokado's numbering removes all three.
- **Linking Shokado's C library into tools/shaders.** See "tools/shaders runs Shokado's tools" above.
