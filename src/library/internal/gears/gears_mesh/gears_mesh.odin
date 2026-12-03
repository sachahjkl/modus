// Procedural 3D spur-gear mesh generator for the gears demonstration module.
//
// Builds watertight, outward-wound spur gears (front and back annulus faces,
// front and back tooth faces, inner cylinder bore, and outer tooth tips,
// flanks, and valleys) directly into caller-supplied Vertex_Lit_3D and u16
// index buffers. Every angle is in turns through modus:trigonometry. This
// package allocates no memory and calls no kernel operation.
package gears_mesh

import "modus:contract/webgpu_subset"
import "modus:trigonometry"

// Format property: fewer than 3 teeth cannot form a closed gear polygon, and
// 128 teeth * 48 vertices = 6144 stays well below the 65535 ceiling of u16.
MIN_GEAR_TEETH :: u32(3)
MAX_GEAR_TEETH :: u32(128)

// Computed: each tooth emits 12 quads (3 front, 3 back, 4 outer, 2 inner),
// each quad uses 4 vertices and 6 triangle-list indices.
VERTICES_PER_TOOTH :: u32(48)
INDICES_PER_TOOTH :: u32(72)

// Plan value: three meshing spur gears (red 20 teeth, green 10 teeth, blue
// 10 teeth) forming the 3D demonstration assembly.
SCENE_GEAR_COUNT :: 3
SCENE_TOTAL_TEETH :: u32(20 + 10 + 10)
SCENE_TOTAL_VERTICES :: SCENE_TOTAL_TEETH * VERTICES_PER_TOOTH
SCENE_TOTAL_INDICES :: SCENE_TOTAL_TEETH * INDICES_PER_TOOTH

// Computed: bounding-box midpoint of the three-gear assembly so the camera
// frames all three gears symmetrically.
SCENE_CENTER_X :: f32(-0.95)
SCENE_CENTER_Y :: f32(-0.95)

// Geometric and linear-light material parameters for one procedural spur gear.
Gear_Spec :: struct {
	inner_radius: f32,
	outer_radius: f32,
	width:        f32,
	teeth:        u32,
	tooth_depth:  f32,
	color:        [4]f32, // Linear-light RGB (gamma 2) with straight alpha in [0, 1].
}

// Exact vertex and index counts required for one generated gear mesh.
Gear_Mesh_Counts :: struct {
	vertex_count: u32,
	index_count:  u32,
}

// Why gear_mesh_generate refused an input without writing to caller buffers.
Gear_Mesh_Refusal :: enum u8 {
	None = 0,
	Teeth_Out_Of_Range,
	Dimensions_Out_Of_Range,
	Color_Out_Of_Range,
	Vertex_Buffer_Too_Small,
	Index_Buffer_Too_Small,
}

// Placement and meshing kinematics of one gear in the three-gear scene.
Gear_Scene_Spec :: struct {
	spec:        Gear_Spec,
	center:      [3]f32,
	ratio:       f64, // Spin multiplier relative to the driving red gear.
	phase_turns: f64, // Initial phase offset in turns so teeth engage valleys.
}

// The three meshing spur gears of the demonstration:
// - Gear 0 (red, 20 teeth) drives Gear 1 (green, 10 teeth) along +X at -2.0x.
// - Gear 1 (green, 10 teeth) drives Gear 2 (blue, 10 teeth) along +Y at +2.0x.
@(rodata)
SCENE_GEARS := [SCENE_GEAR_COUNT]Gear_Scene_Spec{
	{
		spec = {
			inner_radius = 1.0,
			outer_radius = 4.0,
			width        = 1.0,
			teeth        = 20,
			tooth_depth  = 0.7,
			color        = {0.80, 0.04, 0.03, 1.0},
		},
		center      = {-3.0, -2.0, 0.0},
		ratio       = 1.0,
		phase_turns = 0.0,
	},
	{
		spec = {
			inner_radius = 0.5,
			outer_radius = 2.0,
			width        = 2.0,
			teeth        = 10,
			tooth_depth  = 0.7,
			color        = {0.03, 0.72, 0.05, 1.0},
		},
		center      = {3.1, -2.0, 0.0},
		ratio       = -2.0,
		phase_turns = -0.025,
	},
	{
		spec = {
			inner_radius = 1.3,
			outer_radius = 2.0,
			width        = 0.5,
			teeth        = 10,
			tooth_depth  = 0.7,
			color        = {0.06, 0.16, 0.85, 1.0},
		},
		center      = {3.1, 2.1, 0.0},
		ratio       = 2.0,
		phase_turns = 0.0,
	},
}

@(private = "file")
float_is_finite :: #force_inline proc "contextless" (value: f32) -> bool {
	return (transmute(u32)value & 0x7F80_0000) != 0x7F80_0000
}

@(private = "file")
sqrt_positive_f32 :: proc "contextless" (value: f32) -> f32 {
	if value <= 0.0 {
		return 0.0
	}
	bits := transmute(u32)value
	guess := transmute(f32)((bits >> 1) + 0x1FC0_0000)
	guess = 0.5 * (guess + value / guess)
	guess = 0.5 * (guess + value / guess)
	guess = 0.5 * (guess + value / guess)
	guess = 0.5 * (guess + value / guess)
	return guess
}

// gear_mesh_counts returns the exact vertex and index counts needed for a gear
// with the given tooth count, or ok == false when teeth is out of range.
gear_mesh_counts :: proc "contextless" (teeth: u32) -> (counts: Gear_Mesh_Counts, ok: bool) {
	if teeth < MIN_GEAR_TEETH || teeth > MAX_GEAR_TEETH {
		return {}, false
	}
	return Gear_Mesh_Counts{
		vertex_count = teeth * VERTICES_PER_TOOTH,
		index_count  = teeth * INDICES_PER_TOOTH,
	}, true
}

@(private = "file")
Mesh_Writer :: struct {
	vertices:     []webgpu_subset.Vertex_Lit_3D,
	indices:      []u16,
	vertex_count: u32,
	index_count:  u32,
	color:        [4]f32,
}

@(private = "file")
emit_flat_quad :: proc "contextless" (
	writer: ^Mesh_Writer,
	p0, p1, p2, p3: [3]f32,
	normal: [3]f32,
) {
	base := u16(writer.vertex_count)
	c := writer.color
	writer.vertices[writer.vertex_count + 0] = {x = p0[0], y = p0[1], z = p0[2], nx = normal[0], ny = normal[1], nz = normal[2], r = c[0], g = c[1], b = c[2], a = c[3]}
	writer.vertices[writer.vertex_count + 1] = {x = p1[0], y = p1[1], z = p1[2], nx = normal[0], ny = normal[1], nz = normal[2], r = c[0], g = c[1], b = c[2], a = c[3]}
	writer.vertices[writer.vertex_count + 2] = {x = p2[0], y = p2[1], z = p2[2], nx = normal[0], ny = normal[1], nz = normal[2], r = c[0], g = c[1], b = c[2], a = c[3]}
	writer.vertices[writer.vertex_count + 3] = {x = p3[0], y = p3[1], z = p3[2], nx = normal[0], ny = normal[1], nz = normal[2], r = c[0], g = c[1], b = c[2], a = c[3]}
	writer.vertex_count += 4

	writer.indices[writer.index_count + 0] = base + 0
	writer.indices[writer.index_count + 1] = base + 1
	writer.indices[writer.index_count + 2] = base + 2
	writer.indices[writer.index_count + 3] = base + 0
	writer.indices[writer.index_count + 4] = base + 2
	writer.indices[writer.index_count + 5] = base + 3
	writer.index_count += 6
}

@(private = "file")
emit_outer_wall :: proc "contextless" (
	writer: ^Mesh_Writer,
	ax, ay, bx, by: f32,
	half_width: f32,
) {
	dx := bx - ax
	dy := by - ay
	// Outward normal for a counter-clockwise XY segment is (dy, -dx, 0).
	len_sq := dx * dx + dy * dy
	inv_len := len_sq > 1e-12 ? 1.0 / sqrt_positive_f32(len_sq) : 0.0
	normal := [3]f32{dy * inv_len, -dx * inv_len, 0.0}
	emit_flat_quad(
		writer,
		{ax, ay, -half_width},
		{bx, by, -half_width},
		{bx, by, half_width},
		{ax, ay, half_width},
		normal,
	)
}

@(private = "file")
emit_inner_wall :: proc "contextless" (
	writer: ^Mesh_Writer,
	a, b: [2]f32,
	na, nb: [2]f32,
	half_width: f32,
) {
	base := u16(writer.vertex_count)
	c := writer.color
	// Reverse winding relative to outer walls so normals point inward into the bore.
	writer.vertices[writer.vertex_count + 0] = {x = a[0], y = a[1], z = -half_width, nx = na[0], ny = na[1], nz = 0.0, r = c[0], g = c[1], b = c[2], a = c[3]}
	writer.vertices[writer.vertex_count + 1] = {x = a[0], y = a[1], z = half_width, nx = na[0], ny = na[1], nz = 0.0, r = c[0], g = c[1], b = c[2], a = c[3]}
	writer.vertices[writer.vertex_count + 2] = {x = b[0], y = b[1], z = half_width, nx = nb[0], ny = nb[1], nz = 0.0, r = c[0], g = c[1], b = c[2], a = c[3]}
	writer.vertices[writer.vertex_count + 3] = {x = b[0], y = b[1], z = -half_width, nx = nb[0], ny = nb[1], nz = 0.0, r = c[0], g = c[1], b = c[2], a = c[3]}
	writer.vertex_count += 4

	writer.indices[writer.index_count + 0] = base + 0
	writer.indices[writer.index_count + 1] = base + 1
	writer.indices[writer.index_count + 2] = base + 2
	writer.indices[writer.index_count + 3] = base + 0
	writer.indices[writer.index_count + 4] = base + 2
	writer.indices[writer.index_count + 5] = base + 3
	writer.index_count += 6
}

// gear_mesh_generate writes one complete lit spur-gear mesh into caller-owned
// vertex and index slices. Validates all parameters and buffer capacities first
// so a refusal writes zero elements.
gear_mesh_generate :: proc "contextless" (
	spec: Gear_Spec,
	vertices: []webgpu_subset.Vertex_Lit_3D,
	indices: []u16,
) -> (
	counts: Gear_Mesh_Counts,
	refusal: Gear_Mesh_Refusal,
) {
	needed, teeth_ok := gear_mesh_counts(spec.teeth)
	if !teeth_ok {
		return {}, .Teeth_Out_Of_Range
	}
	if !float_is_finite(spec.inner_radius) || !float_is_finite(spec.outer_radius) ||
	   !float_is_finite(spec.width) || !float_is_finite(spec.tooth_depth) {
		return {}, .Dimensions_Out_Of_Range
	}
	if spec.inner_radius <= 0.0 || spec.width <= 0.0 || spec.tooth_depth <= 0.0 {
		return {}, .Dimensions_Out_Of_Range
	}
	root_radius := spec.outer_radius - spec.tooth_depth * 0.5
	tip_radius := spec.outer_radius + spec.tooth_depth * 0.5
	if root_radius <= spec.inner_radius || tip_radius <= root_radius {
		return {}, .Dimensions_Out_Of_Range
	}
	for channel in spec.color {
		if !float_is_finite(channel) || channel < 0.0 || channel > 1.0 {
			return {}, .Color_Out_Of_Range
		}
	}
	if u32(len(vertices)) < needed.vertex_count {
		return {}, .Vertex_Buffer_Too_Small
	}
	if u32(len(indices)) < needed.index_count {
		return {}, .Index_Buffer_Too_Small
	}

	writer := Mesh_Writer{
		vertices = vertices,
		indices  = indices,
		color    = spec.color,
	}

	inner_radius := spec.inner_radius
	half_width := spec.width * 0.5
	teeth_f := f64(spec.teeth)
	front_normal := [3]f32{0.0, 0.0, 1.0}
	back_normal := [3]f32{0.0, 0.0, -1.0}

	for tooth in u32(0) ..< spec.teeth {
		// Five profile angles in turns across one tooth period:
		// a0..a1 rising flank, a1..a2 tooth tip, a2..a3 falling flank, a3..a4 valley.
		a0_turns := f64(tooth) / teeth_f
		a1_turns := (f64(tooth) + 0.25) / teeth_f
		a2_turns := (f64(tooth) + 0.50) / teeth_f
		a3_turns := (f64(tooth) + 0.75) / teeth_f
		a4_turns := f64(tooth + 1) / teeth_f

		c0 := f32(trigonometry.cosine(a0_turns))
		s0 := f32(trigonometry.sine(a0_turns))
		c1 := f32(trigonometry.cosine(a1_turns))
		s1 := f32(trigonometry.sine(a1_turns))
		c2 := f32(trigonometry.cosine(a2_turns))
		s2 := f32(trigonometry.sine(a2_turns))
		c3 := f32(trigonometry.cosine(a3_turns))
		s3 := f32(trigonometry.sine(a3_turns))
		c4 := f32(trigonometry.cosine(a4_turns))
		s4 := f32(trigonometry.sine(a4_turns))

		in0_x, in0_y := inner_radius * c0, inner_radius * s0
		in3_x, in3_y := inner_radius * c3, inner_radius * s3
		in4_x, in4_y := inner_radius * c4, inner_radius * s4

		rt0_x, rt0_y := root_radius * c0, root_radius * s0
		rt3_x, rt3_y := root_radius * c3, root_radius * s3
		rt4_x, rt4_y := root_radius * c4, root_radius * s4

		tp1_x, tp1_y := tip_radius * c1, tip_radius * s1
		tp2_x, tp2_y := tip_radius * c2, tip_radius * s2

		// Front face (z = +half_width): annulus under tooth, annulus under valley, tooth face.
		emit_flat_quad(&writer, {in0_x, in0_y, half_width}, {rt0_x, rt0_y, half_width}, {rt3_x, rt3_y, half_width}, {in3_x, in3_y, half_width}, front_normal)
		emit_flat_quad(&writer, {in3_x, in3_y, half_width}, {rt3_x, rt3_y, half_width}, {rt4_x, rt4_y, half_width}, {in4_x, in4_y, half_width}, front_normal)
		emit_flat_quad(&writer, {rt0_x, rt0_y, half_width}, {tp1_x, tp1_y, half_width}, {tp2_x, tp2_y, half_width}, {rt3_x, rt3_y, half_width}, front_normal)

		// Back face (z = -half_width): reverse winding so outward normal is -Z.
		emit_flat_quad(&writer, {in0_x, in0_y, -half_width}, {in3_x, in3_y, -half_width}, {rt3_x, rt3_y, -half_width}, {rt0_x, rt0_y, -half_width}, back_normal)
		emit_flat_quad(&writer, {in3_x, in3_y, -half_width}, {in4_x, in4_y, -half_width}, {rt4_x, rt4_y, -half_width}, {rt3_x, rt3_y, -half_width}, back_normal)
		emit_flat_quad(&writer, {rt0_x, rt0_y, -half_width}, {rt3_x, rt3_y, -half_width}, {tp2_x, tp2_y, -half_width}, {tp1_x, tp1_y, -half_width}, back_normal)

		// Outer tooth profile: rising flank, tip, falling flank, valley floor.
		emit_outer_wall(&writer, rt0_x, rt0_y, tp1_x, tp1_y, half_width)
		emit_outer_wall(&writer, tp1_x, tp1_y, tp2_x, tp2_y, half_width)
		emit_outer_wall(&writer, tp2_x, tp2_y, rt3_x, rt3_y, half_width)
		emit_outer_wall(&writer, rt3_x, rt3_y, rt4_x, rt4_y, half_width)

		// Inner cylinder bore with smooth inward radial normals, split at a3 to match annulus faces.
		emit_inner_wall(&writer, {in0_x, in0_y}, {in3_x, in3_y}, {-c0, -s0}, {-c3, -s3}, half_width)
		emit_inner_wall(&writer, {in3_x, in3_y}, {in4_x, in4_y}, {-c3, -s3}, {-c4, -s4}, half_width)
	}

	return Gear_Mesh_Counts{
		vertex_count = writer.vertex_count,
		index_count  = writer.index_count,
	}, .None
}

// scene_view_projection builds the right-handed WebGPU view-projection matrix
// framing the three-gear assembly for a viewport of width by height pixels.
scene_view_projection :: proc "contextless" (width, height: u32) -> (transform: webgpu_subset.Matrix_4x4, ok: bool) {
	if width == 0 || height == 0 {
		return {}, false
	}
	aspect := f32(width) / f32(height)
	projection, proj_ok := webgpu_subset.matrix_4x4_perspective_turns(0.125, aspect, 1.0, 60.0)
	if !proj_ok {
		return {}, false
	}
	view, view_ok := webgpu_subset.matrix_4x4_look_at({0.0, 0.0, 16.5}, {0.0, 0.0, 0.0}, {0.0, 1.0, 0.0})
	if !view_ok {
		return {}, false
	}
	return webgpu_subset.matrix_4x4_multiply(projection, view), true
}

// scene_tilt_matrix returns the 3D viewing tilt (in turns) so gear depth,
// inner bores, and tooth flanks are visible while spinning.
scene_tilt_matrix :: proc "contextless" (angle_turns: f64) -> webgpu_subset.Matrix_4x4 {
	// Gentle oblique angle around X and Y plus subtle slow oscillation around Y.
	tilt_x := webgpu_subset.matrix_4x4_rotate_x(0.06)
	tilt_y := webgpu_subset.matrix_4x4_rotate_y(0.08 + 0.03 * trigonometry.sine(angle_turns * 0.25))
	return webgpu_subset.matrix_4x4_multiply(tilt_x, tilt_y)
}

// scene_light_direction returns the directional light vector and linear ambient
// level (in w) used to shade the gears.
scene_light_direction :: proc "contextless" () -> [4]f32 {
	return {5.0, 5.0, 10.0, 0.22}
}

// gear_angle_turns computes the spin angle in turns of scene_gear from the
// driving red gear angle.
gear_angle_turns :: proc "contextless" (scene_gear: Gear_Scene_Spec, driver_angle_turns: f64) -> f64 {
	return scene_gear.ratio * driver_angle_turns + scene_gear.phase_turns
}

// gear_uniform_for_angle computes the 144-byte Lit_Uniform_3D record for one
// gear in the three-gear assembly at driver_angle_turns.
gear_uniform_for_angle :: proc "contextless" (
	scene_gear: Gear_Scene_Spec,
	driver_angle_turns: f64,
	view_projection: webgpu_subset.Matrix_4x4,
	scene_tilt: webgpu_subset.Matrix_4x4,
	light_dir: [4]f32,
) -> webgpu_subset.Lit_Uniform_3D {
	spin := webgpu_subset.matrix_4x4_rotate_z(gear_angle_turns(scene_gear, driver_angle_turns))
	place := webgpu_subset.matrix_4x4_translate(
		scene_gear.center[0] - SCENE_CENTER_X,
		scene_gear.center[1] - SCENE_CENTER_Y,
		scene_gear.center[2],
	)
	model := webgpu_subset.matrix_4x4_multiply(scene_tilt, webgpu_subset.matrix_4x4_multiply(place, spin))
	model_rot := webgpu_subset.matrix_4x4_multiply(scene_tilt, spin)
	return webgpu_subset.Lit_Uniform_3D{
		mvp       = webgpu_subset.matrix_4x4_multiply(view_projection, model),
		model_rot = model_rot,
		light_dir = light_dir,
	}
}
