// A demonstration: three meshing 3D gears drawn through the WebGPU subset.
//
// **What it is for.** It exercises 3D rendering on the processor back end of
// `modus:contract/webgpu_subset`: vertex buffers, index buffers, per-gear
// uniform buffers, a 24-bit depth buffer, directional Lambertian lighting,
// and an encoded command stream with three indexed draw calls per frame.
//
// **Start**: `start("gears")` in the console, or the bar of the desktop.
// The log has "gears: ok" after the first picture. Its row of
// `start_grant_sets` has no grant: a window is all that it needs.
//
// **How it computes**: three procedural spur gears (20, 10, and 10 teeth) are
// generated once at start into static vertex and index buffers using angles in
// turns. Each frame advances the driving angle from monotonic time, updates
// the three uniform buffers with meshing ratios 1.0x, -2.0x, and +2.0x, runs
// `webgpu_subset.software_3d_execute` into the BGRA8_Unorm pixel buffer and
// Depth24_Plus depth buffer, and presents the picture through `interface`.
package gears

import "internal:gears/gears_mesh"
import "modus:contract/byte_order"
import "modus:contract/webgpu_subset"
import "modus:display"
import "modus:graphics"
import "modus:interface"
import "modus:system"

WIDTH :: 320
HEIGHT :: 240
// The tool counts the module, its load, its stacks and its window at the largest scale.
MODULE_BUDGET :: system.Stated_Budget{window_width = WIDTH, window_height = HEIGHT}

// Plan value: frame pacing period of 33 ms (~30 Hz) so spin speed stays
// uniform across display refresh rates while sleeping between frames.
FRAME_PERIOD_MILLISECONDS :: 33

// Plan value: one full turn of the 20-tooth driving gear every 6 seconds
// (the 10-tooth meshing gears turn twice in the same period).
REVOLUTION_MILLISECONDS :: 6000

// Computed: maximum teeth among the three scene gears, sizing the scratch
// geometry arrays used once at start to populate the encoded vertex/index buffers.
MAX_SCENE_GEAR_TEETH :: 20

// Format property: clear color in linear light (gamma 2) producing dark slate.
CLEAR_RED_LINEAR :: f32(0.015)
CLEAR_GREEN_LINEAR :: f32(0.018)
CLEAR_BLUE_LINEAR :: f32(0.025)
CLEAR_ALPHA :: f32(1.0)

picture_pixels: [WIDTH * HEIGHT]graphics.Color
depth_values: [WIDTH * HEIGHT]u32
picture: graphics.Canvas
picture_memories: [1][]graphics.Color
records_now, records_before: [2]interface.Draw_Record
drawing: interface.Window_Drawing

// Static WebGPU backing buffers owned by this process (zero dynamic allocation).
scratch_vertices: [MAX_SCENE_GEAR_TEETH * gears_mesh.VERTICES_PER_TOOTH]webgpu_subset.Vertex_Lit_3D
scratch_indices: [MAX_SCENE_GEAR_TEETH * gears_mesh.INDICES_PER_TOOTH]u16
vertex_bytes: [gears_mesh.SCENE_TOTAL_VERTICES * size_of(webgpu_subset.Vertex_Lit_3D)]u8
index_bytes: [gears_mesh.SCENE_TOTAL_INDICES * 2]u8
uniform_bytes: [gears_mesh.SCENE_GEAR_COUNT][webgpu_subset.LIT_UNIFORM_3D_BYTES]u8
command_bytes: [webgpu_subset.COMMAND_RECORD_SIZE * 16]u8

// The entry of gears: builds the three gear meshes and the static WebGPU
// command stream once, then updates uniforms from monotonic time, executes
// the command stream on the processor back end, and shows each picture.
@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	window, ok := display.open(ctx, WIDTH, HEIGHT, "gears")
	if !ok {
		system.stop(.Failed)
	}

	view_projection, vp_ok := gears_mesh.scene_view_projection(WIDTH, HEIGHT)
	if !vp_ok {
		system.stop(.Failed)
	}

	// Build all three spur gears into the combined vertex and index byte buffers.
	gear_first_index: [gears_mesh.SCENE_GEAR_COUNT]u32
	gear_index_count: [gears_mesh.SCENE_GEAR_COUNT]u32
	gear_base_vertex: [gears_mesh.SCENE_GEAR_COUNT]i32

	vertex_cursor: u32 = 0
	index_cursor: u32 = 0
	for i in 0 ..< gears_mesh.SCENE_GEAR_COUNT {
		counts, mesh_refusal := gears_mesh.gear_mesh_generate(
			gears_mesh.SCENE_GEARS[i].spec,
			scratch_vertices[:],
			scratch_indices[:],
		)
		if mesh_refusal != .None {
			system.stop(.Failed)
		}
		for v in u32(0) ..< counts.vertex_count {
			encoded := webgpu_subset.vertex_lit_3d_encode(
				scratch_vertices[v],
				vertex_bytes[:],
				int(vertex_cursor + v) * size_of(webgpu_subset.Vertex_Lit_3D),
			)
			if !encoded {
				system.stop(.Failed)
			}
		}
		for idx in u32(0) ..< counts.index_count {
			byte_order.write_u16_little_endian(index_bytes[:], int(index_cursor + idx) * 2, scratch_indices[idx])
		}
		gear_first_index[i] = index_cursor
		gear_index_count[i] = counts.index_count
		gear_base_vertex[i] = i32(vertex_cursor)
		vertex_cursor += counts.vertex_count
		index_cursor += counts.index_count
	}

	// Encode one static WebGPU command stream: one render pass with three
	// Set_Bind_Group + Draw_Indexed pairs, one for each gear.
	encoder := webgpu_subset.encoder_init(command_bytes[:])
	clear_color := webgpu_subset.Clear_Color{
		r_bits = transmute(u32)CLEAR_RED_LINEAR,
		g_bits = transmute(u32)CLEAR_GREEN_LINEAR,
		b_bits = transmute(u32)CLEAR_BLUE_LINEAR,
		a_bits = transmute(u32)CLEAR_ALPHA,
	}
	if webgpu_subset.encode_begin_render_pass(&encoder, 1, 2, .Clear, .Store, clear_color) != .None ||
	   webgpu_subset.encode_set_pipeline(&encoder, 1) != .None ||
	   webgpu_subset.encode_set_vertex_buffer(&encoder, 0, 1, 0, u64(len(vertex_bytes))) != .None ||
	   webgpu_subset.encode_set_index_buffer(&encoder, 2, .Uint16, 0, u64(len(index_bytes))) != .None {
		system.stop(.Failed)
	}
	for i in 0 ..< gears_mesh.SCENE_GEAR_COUNT {
		if webgpu_subset.encode_set_bind_group(&encoder, 0, u32(i + 1)) != .None ||
		   webgpu_subset.encode_draw_indexed(&encoder, gear_index_count[i], 1, gear_first_index[i], gear_base_vertex[i], 0) != .None {
			system.stop(.Failed)
		}
	}
	if webgpu_subset.encode_end_render_pass(&encoder) != .None {
		system.stop(.Failed)
	}
	command_stream := webgpu_subset.encoder_finish(&encoder)

	buffers_desc := [?]webgpu_subset.Buffer_Desc{
		{size = u64(len(vertex_bytes)), usage = {.Vertex}},
		{size = u64(len(index_bytes)), usage = {.Index}},
		{size = webgpu_subset.LIT_UNIFORM_3D_BYTES, usage = {.Uniform}},
		{size = webgpu_subset.LIT_UNIFORM_3D_BYTES, usage = {.Uniform}},
		{size = webgpu_subset.LIT_UNIFORM_3D_BYTES, usage = {.Uniform}},
	}
	textures_desc := [?]webgpu_subset.Texture_Desc{
		{width = WIDTH, height = HEIGHT, format = .BGRA8_Unorm, usage = {.Render_Attachment}},
		{width = WIDTH, height = HEIGHT, format = .Depth24_Plus, usage = {.Render_Attachment}},
	}
	pipelines_desc := [?]webgpu_subset.Pipeline_Desc{
		{
			topology      = .Triangle_List,
			color_format  = .BGRA8_Unorm,
			src_blend     = .One,
			dst_blend     = .Zero,
			vertex_stride = webgpu_subset.VERTEX_LIT_3D_STRIDE,
		},
	}
	color_bytes := ([^]u8)(raw_data(picture_pixels[:]))[:WIDTH * HEIGHT * 4]
	backing_buffers := [?][]u8{
		vertex_bytes[:],
		index_bytes[:],
		uniform_bytes[0][:],
		uniform_bytes[1][:],
		uniform_bytes[2][:],
	}
	backing_textures := [?]webgpu_subset.Software_Texture_Memory{
		{color_bytes = color_bytes},
		{depth_values = depth_values[:]},
	}
	pipeline_shaders := [?]webgpu_subset.Software_Shader_Mode{.Lit_Mesh_3D}
	bind_group_uniforms := [?]u32{3, 4, 5}
	device := webgpu_subset.Software_Device{
		resources = webgpu_subset.Resource_Registry{
			buffers          = buffers_desc[:],
			textures         = textures_desc[:],
			pipelines        = pipelines_desc[:],
			bind_group_count = gears_mesh.SCENE_GEAR_COUNT,
		},
		buffers             = backing_buffers[:],
		textures            = backing_textures[:],
		pipeline_shaders    = pipeline_shaders[:],
		bind_group_uniforms = bind_group_uniforms[:],
	}

	picture = {pixels = raw_data(picture_pixels[:]), width = WIDTH, height = HEIGHT, stride = WIDTH}
	picture_memories[0] = picture_pixels[:]
	drawing = interface.window_drawing_of_picture(records_now[:], records_before[:], picture_memories[:])

	light_direction := gears_mesh.scene_light_direction()
	frame: u64
	start_ms := system.time()
	last_phase: u64
	for {
		for _ in interface.window_next_event(&drawing, &window) {}
		now := system.time()
		elapsed_ms := now - start_ms
		phase := elapsed_ms / FRAME_PERIOD_MILLISECONDS
		if frame > 0 && phase == last_phase && !display.picture_owed(&window) {
			_ = display.wait(&window, start_ms + (phase + 1) * FRAME_PERIOD_MILLISECONDS)
			continue
		}
		if !display.canvas_wait(&window) {
			_ = display.wait(&window, system.time() + FRAME_PERIOD_MILLISECONDS)
			continue
		}

		angle_turns := f64(elapsed_ms) / f64(REVOLUTION_MILLISECONDS)
		scene_tilt := gears_mesh.scene_tilt_matrix(angle_turns)
		for i in 0 ..< gears_mesh.SCENE_GEAR_COUNT {
			uniform := gears_mesh.gear_uniform_for_angle(
				gears_mesh.SCENE_GEARS[i],
				angle_turns,
				view_projection,
				scene_tilt,
				light_direction,
			)
			_ = webgpu_subset.lit_uniform_3d_encode(uniform, uniform_bytes[i][:], 0)
		}

		_, exec_refusal := webgpu_subset.software_3d_execute(command_stream, device)
		if exec_refusal != .None {
			system.stop(.Failed)
		}

		interface.show_picture(&drawing, &window, picture, u32(frame) + 1)
		if frame == 0 {
			system.log_fact(.Info, Running{})
		}
		last_phase = phase
		frame += 1
		_ = display.wait(&window, start_ms + (phase + 1) * FRAME_PERIOD_MILLISECONDS)
	}
}
