#+build !freestanding
#+build !modus
package gears_mesh

import "core:math"
import "core:testing"
import "modus:contract/byte_order"
import "modus:contract/webgpu_subset"

@(test)
gear_mesh_refusals_leave_caller_buffers_untouched :: proc(t: ^testing.T) {
	nan_f32 := transmute(f32)u32(0x7FC0_0000)
	inf_f32 := transmute(f32)u32(0x7F80_0000)

	// Count bounds: edges 0, 1, 2, MIN_GEAR_TEETH, MAX_GEAR_TEETH, MAX+1, max(u32).
	for bad_teeth in ([?]u32{0, 1, 2, MAX_GEAR_TEETH + 1, max(u32)}) {
		_, ok := gear_mesh_counts(bad_teeth)
		testing.expect(t, !ok)
	}
	c_min, ok_min := gear_mesh_counts(MIN_GEAR_TEETH)
	testing.expect(t, ok_min && c_min.vertex_count == MIN_GEAR_TEETH * VERTICES_PER_TOOTH && c_min.index_count == MIN_GEAR_TEETH * INDICES_PER_TOOTH)
	c_max, ok_max := gear_mesh_counts(MAX_GEAR_TEETH)
	testing.expect(t, ok_max && c_max.vertex_count <= u32(max(u16)))

	// View-projection dimension refusals.
	_, vp_zero_w := scene_view_projection(0, 240)
	testing.expect(t, !vp_zero_w)
	_, vp_zero_h := scene_view_projection(320, 0)
	testing.expect(t, !vp_zero_h)

	sentinel_v := webgpu_subset.Vertex_Lit_3D{x = 99, y = -99, z = 42, nx = 0, ny = 1, nz = 0, r = 0.5, g = 0.5, b = 0.5, a = 1.0}
	vertices: [10 * VERTICES_PER_TOOTH]webgpu_subset.Vertex_Lit_3D
	indices: [10 * INDICES_PER_TOOTH]u16
	for &v in vertices { v = sentinel_v }
	for &idx in indices { idx = 0xBEEF }

	valid := Gear_Spec{
		inner_radius = 0.5,
		outer_radius = 2.0,
		width        = 1.0,
		teeth        = 10,
		tooth_depth  = 0.7,
		color        = {0.8, 0.2, 0.1, 1.0},
	}

	// Teeth out of range.
	for bad_teeth in ([?]u32{0, 2, MAX_GEAR_TEETH + 1}) {
		bad := valid
		bad.teeth = bad_teeth
		_, refusal := gear_mesh_generate(bad, vertices[:], indices[:])
		testing.expect_value(t, refusal, Gear_Mesh_Refusal.Teeth_Out_Of_Range)
	}

	// Dimensions out of range or non-finite.
	bad_dims := [?]Gear_Spec{
		{inner_radius = 0.0, outer_radius = 2.0, width = 1.0, teeth = 10, tooth_depth = 0.7, color = valid.color},
		{inner_radius = -1.0, outer_radius = 2.0, width = 1.0, teeth = 10, tooth_depth = 0.7, color = valid.color},
		{inner_radius = 0.5, outer_radius = 2.0, width = 0.0, teeth = 10, tooth_depth = 0.7, color = valid.color},
		{inner_radius = 0.5, outer_radius = 2.0, width = 1.0, teeth = 10, tooth_depth = 0.0, color = valid.color},
		{inner_radius = 1.7, outer_radius = 2.0, width = 1.0, teeth = 10, tooth_depth = 0.7, color = valid.color}, // root_radius 1.65 <= inner 1.7
		{inner_radius = nan_f32, outer_radius = 2.0, width = 1.0, teeth = 10, tooth_depth = 0.7, color = valid.color},
		{inner_radius = 0.5, outer_radius = inf_f32, width = 1.0, teeth = 10, tooth_depth = 0.7, color = valid.color},
	}
	for spec in bad_dims {
		_, refusal := gear_mesh_generate(spec, vertices[:], indices[:])
		testing.expect_value(t, refusal, Gear_Mesh_Refusal.Dimensions_Out_Of_Range)
	}

	// Color out of range or non-finite.
	bad_colors := [?][4]f32{
		{-0.01, 0.5, 0.5, 1.0},
		{0.5, 1.01, 0.5, 1.0},
		{0.5, 0.5, nan_f32, 1.0},
		{0.5, 0.5, 0.5, inf_f32},
	}
	for color in bad_colors {
		bad := valid
		bad.color = color
		_, refusal := gear_mesh_generate(bad, vertices[:], indices[:])
		testing.expect_value(t, refusal, Gear_Mesh_Refusal.Color_Out_Of_Range)
	}

	// Undersized vertex and index buffers (empty and one element short).
	_, ref_v0 := gear_mesh_generate(valid, vertices[:0], indices[:])
	testing.expect_value(t, ref_v0, Gear_Mesh_Refusal.Vertex_Buffer_Too_Small)
	_, ref_v1 := gear_mesh_generate(valid, vertices[:len(vertices) - 1], indices[:])
	testing.expect_value(t, ref_v1, Gear_Mesh_Refusal.Vertex_Buffer_Too_Small)
	_, ref_i0 := gear_mesh_generate(valid, vertices[:], indices[:0])
	testing.expect_value(t, ref_i0, Gear_Mesh_Refusal.Index_Buffer_Too_Small)
	_, ref_i1 := gear_mesh_generate(valid, vertices[:], indices[:len(indices) - 1])
	testing.expect_value(t, ref_i1, Gear_Mesh_Refusal.Index_Buffer_Too_Small)

	// Zero partial writes across every refusal.
	for v in vertices {
		testing.expect_value(t, v, sentinel_v)
	}
	for idx in indices {
		testing.expect_value(t, idx, u16(0xBEEF))
	}
}

@(test)
gear_mesh_geometry_is_finite_unit_normal_and_non_degenerate :: proc(t: ^testing.T) {
	specs := [?]Gear_Spec{
		{inner_radius = 0.4, outer_radius = 1.5, width = 0.6, teeth = MIN_GEAR_TEETH, tooth_depth = 0.4, color = {0.7, 0.7, 0.7, 1.0}},
		SCENE_GEARS[0].spec,
		SCENE_GEARS[1].spec,
		SCENE_GEARS[2].spec,
	}

	vertices: [20 * VERTICES_PER_TOOTH]webgpu_subset.Vertex_Lit_3D
	indices: [20 * INDICES_PER_TOOTH]u16

	for spec in specs {
		counts, refusal := gear_mesh_generate(spec, vertices[:], indices[:])
		testing.expect_value(t, refusal, Gear_Mesh_Refusal.None)
		testing.expect_value(t, counts.vertex_count, spec.teeth * VERTICES_PER_TOOTH)
		testing.expect_value(t, counts.index_count, spec.teeth * INDICES_PER_TOOTH)
		testing.expect_value(t, counts.index_count % 3, u32(0))

		for i in u32(0) ..< counts.vertex_count {
			v := vertices[i]
			testing.expect(t, !math.is_nan(v.x) && !math.is_inf(v.x, 0))
			testing.expect(t, !math.is_nan(v.y) && !math.is_inf(v.y, 0))
			testing.expect(t, !math.is_nan(v.z) && !math.is_inf(v.z, 0))
			nlen := math.sqrt(v.nx * v.nx + v.ny * v.ny + v.nz * v.nz)
			testing.expect(t, abs(nlen - 1.0) < 1e-4, "vertex normal must be unit length")
		}

		// Check every index is in bounds, every triangle has positive area,
		// and geometric winding agrees with vertex normals.
		for base := u32(0); base < counts.index_count; base += 3 {
			i0 := indices[base + 0]
			i1 := indices[base + 1]
			i2 := indices[base + 2]
			testing.expect(t, u32(i0) < counts.vertex_count)
			testing.expect(t, u32(i1) < counts.vertex_count)
			testing.expect(t, u32(i2) < counts.vertex_count)

			v0 := vertices[i0]
			v1 := vertices[i1]
			v2 := vertices[i2]
			e1x, e1y, e1z := v1.x - v0.x, v1.y - v0.y, v1.z - v0.z
			e2x, e2y, e2z := v2.x - v0.x, v2.y - v0.y, v2.z - v0.z
			cx := e1y * e2z - e1z * e2y
			cy := e1z * e2x - e1x * e2z
			cz := e1x * e2y - e1y * e2x
			twice_area := math.sqrt(cx * cx + cy * cy + cz * cz)
			testing.expect(t, twice_area > 1e-5, "triangle must be non-degenerate")
			dot := cx * v0.nx + cy * v0.ny + cz * v0.nz
			testing.expect(t, dot > 0.0, "triangle winding must face outward along vertex normal")
		}
	}
}

@(test)
gear_mesh_meshing_phase_aligns_teeth_and_valleys :: proc(t: ^testing.T) {
	// Wrap angle in turns into [0, period).
	wrap_period :: proc(angle_turns, period: f64) -> f64 {
		q := math.floor(angle_turns / period)
		r := angle_turns - q * period
		if r < 0 {
			r += period
		}
		return r
	}

	g0 := SCENE_GEARS[0] // Red, 20 teeth, ratio +1.0
	g1 := SCENE_GEARS[1] // Green, 10 teeth, ratio -2.0
	g2 := SCENE_GEARS[2] // Blue, 10 teeth, ratio +2.0
	p0 := 1.0 / f64(g0.spec.teeth)
	p1 := 1.0 / f64(g1.spec.teeth)
	p2 := 1.0 / f64(g2.spec.teeth)

	// In one tooth period [0, 1/T): tooth center is at 0.375/T, valley center is at 0.875/T.
	// Mesh 0-1: whenever Gear 0 puts tooth k center at contact direction 0.0 turns (+X),
	// Gear 1 must put a valley center at contact direction 0.5 turns (-X).
	for k in 0 ..< 20 {
		driver_angle := -(f64(k) + 0.375) * p0
		g1_local := wrap_period(0.5 - gear_angle_turns(g1, driver_angle), p1)
		expected_valley := 0.875 * p1
		testing.expect(t, abs(g1_local - expected_valley) < 1e-9, "Gear 1 valley must meet Gear 0 tooth")
	}

	// Mesh 1-2: whenever Gear 1 puts tooth k center at contact direction 0.25 turns (+Y),
	// Gear 2 must put a valley center at contact direction 0.75 turns (-Y).
	for k in 0 ..< 10 {
		g1_angle := 0.25 - (f64(k) + 0.375) * p1
		driver_angle := (g1_angle - g1.phase_turns) / g1.ratio
		g2_local := wrap_period(0.75 - gear_angle_turns(g2, driver_angle), p2)
		expected_valley := 0.875 * p2
		testing.expect(t, abs(g2_local - expected_valley) < 1e-9, "Gear 2 valley must meet Gear 1 tooth")
	}
}

@(test)
gear_scene_executes_through_webgpu_subset_deterministically :: proc(t: ^testing.T) {
	W :: 160
	H :: 120

	all_vertices: [SCENE_TOTAL_VERTICES]webgpu_subset.Vertex_Lit_3D
	all_indices: [SCENE_TOTAL_INDICES]u16
	gear_first_index: [SCENE_GEAR_COUNT]u32
	gear_index_count: [SCENE_GEAR_COUNT]u32
	gear_base_vertex: [SCENE_GEAR_COUNT]i32

	v_cursor: u32 = 0
	i_cursor: u32 = 0
	for i in 0 ..< SCENE_GEAR_COUNT {
		counts, refusal := gear_mesh_generate(SCENE_GEARS[i].spec, all_vertices[v_cursor:], all_indices[i_cursor:])
		testing.expect_value(t, refusal, Gear_Mesh_Refusal.None)
		gear_first_index[i] = i_cursor
		gear_index_count[i] = counts.index_count
		gear_base_vertex[i] = i32(v_cursor)
		v_cursor += counts.vertex_count
		i_cursor += counts.index_count
	}
	testing.expect_value(t, v_cursor, SCENE_TOTAL_VERTICES)
	testing.expect_value(t, i_cursor, SCENE_TOTAL_INDICES)

	vertex_bytes: [SCENE_TOTAL_VERTICES * size_of(webgpu_subset.Vertex_Lit_3D)]u8
	for v, idx in all_vertices {
		testing.expect(t, webgpu_subset.vertex_lit_3d_encode(v, vertex_bytes[:], idx * size_of(webgpu_subset.Vertex_Lit_3D)))
	}
	index_bytes: [SCENE_TOTAL_INDICES * 2]u8
	for idx_val, idx in all_indices {
		byte_order.write_u16_little_endian(index_bytes[:], idx * 2, idx_val)
	}

	command_bytes: [webgpu_subset.COMMAND_RECORD_SIZE * 16]u8
	enc := webgpu_subset.encoder_init(command_bytes[:])
	clear := webgpu_subset.Clear_Color{
		r_bits = transmute(u32)f32(0.01),
		g_bits = transmute(u32)f32(0.01),
		b_bits = transmute(u32)f32(0.02),
		a_bits = transmute(u32)f32(1.0),
	}
	testing.expect_value(t, webgpu_subset.encode_begin_render_pass(&enc, 1, 2, .Clear, .Store, clear), webgpu_subset.Gpu_Refusal.None)
	testing.expect_value(t, webgpu_subset.encode_set_pipeline(&enc, 1), webgpu_subset.Gpu_Refusal.None)
	testing.expect_value(t, webgpu_subset.encode_set_vertex_buffer(&enc, 0, 1, 0, u64(len(vertex_bytes))), webgpu_subset.Gpu_Refusal.None)
	testing.expect_value(t, webgpu_subset.encode_set_index_buffer(&enc, 2, .Uint16, 0, u64(len(index_bytes))), webgpu_subset.Gpu_Refusal.None)
	for i in 0 ..< SCENE_GEAR_COUNT {
		testing.expect_value(t, webgpu_subset.encode_set_bind_group(&enc, 0, u32(i + 1)), webgpu_subset.Gpu_Refusal.None)
		testing.expect_value(t, webgpu_subset.encode_draw_indexed(&enc, gear_index_count[i], 1, gear_first_index[i], gear_base_vertex[i], 0), webgpu_subset.Gpu_Refusal.None)
	}
	testing.expect_value(t, webgpu_subset.encode_end_render_pass(&enc), webgpu_subset.Gpu_Refusal.None)
	stream := webgpu_subset.encoder_finish(&enc)

	view_proj, vp_ok := scene_view_projection(W, H)
	testing.expect(t, vp_ok)

	render_at_angle :: proc(
		t: ^testing.T,
		angle_turns: f64,
		view_proj: webgpu_subset.Matrix_4x4,
		vertex_bytes, index_bytes: []u8,
		stream: webgpu_subset.Gpu_Command_Stream,
		color_out: []u8,
		depth_out: []u32,
	) -> webgpu_subset.Software_Execution_Summary {
		uniforms: [SCENE_GEAR_COUNT][webgpu_subset.LIT_UNIFORM_3D_BYTES]u8
		tilt := scene_tilt_matrix(angle_turns)
		light := scene_light_direction()
		for i in 0 ..< SCENE_GEAR_COUNT {
			u := gear_uniform_for_angle(SCENE_GEARS[i], angle_turns, view_proj, tilt, light)
			testing.expect(t, webgpu_subset.lit_uniform_3d_encode(u, uniforms[i][:], 0))
		}
		buffers_desc := [?]webgpu_subset.Buffer_Desc{
			{size = u64(len(vertex_bytes)), usage = {.Vertex}},
			{size = u64(len(index_bytes)), usage = {.Index}},
			{size = webgpu_subset.LIT_UNIFORM_3D_BYTES, usage = {.Uniform}},
			{size = webgpu_subset.LIT_UNIFORM_3D_BYTES, usage = {.Uniform}},
			{size = webgpu_subset.LIT_UNIFORM_3D_BYTES, usage = {.Uniform}},
		}
		textures_desc := [?]webgpu_subset.Texture_Desc{
			{width = W, height = H, format = .BGRA8_Unorm, usage = {.Render_Attachment}},
			{width = W, height = H, format = .Depth24_Plus, usage = {.Render_Attachment}},
		}
		pipelines_desc := [?]webgpu_subset.Pipeline_Desc{
			{topology = .Triangle_List, color_format = .BGRA8_Unorm, src_blend = .One, dst_blend = .Zero, vertex_stride = webgpu_subset.VERTEX_LIT_3D_STRIDE},
		}
		backing_bufs := [?][]u8{vertex_bytes, index_bytes, uniforms[0][:], uniforms[1][:], uniforms[2][:]}
		backing_tex := [?]webgpu_subset.Software_Texture_Memory{{color_bytes = color_out}, {depth_values = depth_out}}
		shaders := [?]webgpu_subset.Software_Shader_Mode{.Lit_Mesh_3D}
		bg_uniforms := [?]u32{3, 4, 5}
		summary, refusal := webgpu_subset.software_3d_execute(stream, webgpu_subset.Software_Device{
			resources           = webgpu_subset.Resource_Registry{buffers = buffers_desc[:], textures = textures_desc[:], pipelines = pipelines_desc[:], bind_group_count = SCENE_GEAR_COUNT},
			buffers             = backing_bufs[:],
			textures            = backing_tex[:],
			pipeline_shaders    = shaders[:],
			bind_group_uniforms = bg_uniforms[:],
		})
		testing.expect_value(t, refusal, webgpu_subset.Gpu_Refusal.None)
		return summary
	}

	color_a: [W * H * 4]u8
	depth_a: [W * H]u32
	color_repeat: [W * H * 4]u8
	depth_repeat: [W * H]u32
	color_b: [W * H * 4]u8
	depth_b: [W * H]u32

	sum_a := render_at_angle(t, 0.0, view_proj, vertex_bytes[:], index_bytes[:], stream, color_a[:], depth_a[:])
	sum_repeat := render_at_angle(t, 0.0, view_proj, vertex_bytes[:], index_bytes[:], stream, color_repeat[:], depth_repeat[:])
	sum_b := render_at_angle(t, 0.125, view_proj, vertex_bytes[:], index_bytes[:], stream, color_b[:], depth_b[:])

	testing.expect(t, sum_a.triangles_rasterized > 400, "all three gears must rasterize triangles")
	testing.expect(t, sum_a.pixels_shaded > 1000, "gears must cover a substantial area")
	testing.expect_value(t, sum_repeat, sum_a)

	// Determinism: identical angle produces bit-identical color and depth buffers.
	for i in 0 ..< len(color_a) {
		testing.expect_value(t, color_repeat[i], color_a[i])
	}
	for i in 0 ..< len(depth_a) {
		testing.expect_value(t, depth_repeat[i], depth_a[i])
	}

	// Non-empty depth buffer and all three gear hues present in BGRA8_Unorm output.
	depth_written := 0
	red_pixels := 0
	green_pixels := 0
	blue_pixels := 0
	for p in 0 ..< W * H {
		if depth_a[p] < webgpu_subset.DEPTH24_MAX {
			depth_written += 1
		}
		b := color_a[p * 4 + 0]
		g := color_a[p * 4 + 1]
		r := color_a[p * 4 + 2]
		if r > 120 && r > g + 50 && r > b + 50 {
			red_pixels += 1
		}
		if g > 120 && g > r + 50 && g > b + 50 {
			green_pixels += 1
		}
		if b > 120 && b > r + 50 && b > g + 40 {
			blue_pixels += 1
		}
	}
	testing.expect(t, depth_written > 1000, "depth buffer must record gear surfaces")
	testing.expect(t, red_pixels > 200, "red gear must be visible")
	testing.expect(t, green_pixels > 100, "green gear must be visible")
	testing.expect(t, blue_pixels > 100, "blue gear must be visible")

	// Rotation changes the rendered pixels.
	diff_bytes := 0
	for i in 0 ..< len(color_a) {
		if color_a[i] != color_b[i] {
			diff_bytes += 1
		}
	}
	testing.expect(t, diff_bytes > 500 && sum_b.pixels_shaded > 1000, "rotating gears must change the rendered frame")
}
