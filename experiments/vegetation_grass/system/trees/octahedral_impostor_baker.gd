class_name OctahedralImpostorBaker
extends RefCounted
## Bakes a tree scene into an octahedral impostor: N x N views over the upper hemisphere (and a little below
## the horizon) with colour, normal, depth, roughness and leaf mask.
##
## load_or_bake() keeps the result as a compressed resource file, which also loads in exported games.
## Ship that file: baking needs the Forward+ renderer and takes a few seconds.

const DEFAULT_GRID_SIZE: int = 12
const DEFAULT_CELL_RES: int = 192
const EXT_MIN_ELEV_RAD: float = -0.18 # about 10 degrees below the horizon
const BAKE_VERSION: int = 2 # raise when baked data changes; older files are baked again


## Encodes a unit local direction (-10.3 deg .. +90 deg) into extended-hemisphere octahedral UV in [0, 1]^2.
## Same as hemi_octa_encode() in octahedral_common.gdshaderinc.
static func hemi_octa_encode(dir: Vector3) -> Vector2:
	var d: Vector3 = dir.normalized()
	var half_pi: float = PI * 0.5
	var ext_elev: float = asin(clampf(d.y, EXT_MIN_ELEV_RAD, 1.0))
	var elev: float = clampf((ext_elev - EXT_MIN_ELEV_RAD) / (half_pi - EXT_MIN_ELEV_RAD), 0.0, 1.0) * half_pi
	var horiz := Vector2(d.x, d.z)
	horiz = horiz.normalized() if horiz.length_squared() > 1e-10 else Vector2(1.0, 0.0)
	var hemi := Vector3(horiz.x * cos(elev), maxf(sin(elev), 0.0001), horiz.y * cos(elev))
	hemi /= maxf(absf(hemi.x) + absf(hemi.y) + absf(hemi.z), 1e-4)
	return Vector2(
		clampf((hemi.x + hemi.z) * 0.5 + 0.5, 0.0, 1.0),
		clampf((hemi.x - hemi.z) * 0.5 + 0.5, 0.0, 1.0)
	)


## Decodes extended-hemisphere octahedral UV in [0, 1]^2 into unit local direction (-10.3 deg .. +90 deg).
## Same as hemi_octa_decode() in octahedral_common.gdshaderinc.
static func hemi_octa_decode(oct_uv: Vector2) -> Vector3:
	var e: Vector2 = oct_uv * 2.0 - Vector2.ONE
	var tx: float = (e.x + e.y) * 0.5
	var ty: float = (e.x - e.y) * 0.5
	var y_oct: float = maxf(1.0 - absf(tx) - absf(ty), 0.0)
	var hemi: Vector3 = Vector3(tx, y_oct, ty).normalized()
	var elev: float = asin(clampf(hemi.y, 0.0, 1.0))
	var ext_elev: float = lerpf(EXT_MIN_ELEV_RAD, PI * 0.5, elev / (PI * 0.5))
	var horiz := Vector2(hemi.x, hemi.z)
	if horiz.length_squared() > 1e-10:
		horiz = horiz.normalized()
	else:
		horiz = Vector2(1.0, 0.0)
	var ce: float = cos(ext_elev)
	return Vector3(horiz.x * ce, sin(ext_elev), horiz.y * ce).normalized()


## Builds the exact right-handed Camera3D basis looking from `dir` toward origin.
## Same as compute_frame_basis() in octahedral_common.gdshaderinc.
static func frame_basis(dir: Vector3) -> Basis:
	var d: Vector3 = dir.normalized()
	var up_ref: Vector3 = Vector3(0.0, 0.0, 1.0) if absf(d.y) > 0.999 else Vector3(0.0, 1.0, 0.0)
	var right: Vector3 = up_ref.cross(d).normalized()
	var up: Vector3 = d.cross(right).normalized()
	return Basis(right, up, d)


## Loads `cache_dir/<asset_name>_impostor.res` if it fits the request, otherwise bakes and saves it.
static func load_or_bake(
		host: Node,
		scene: PackedScene,
		asset_name: String,
		cache_dir: String = "",
		grid_size: int = DEFAULT_GRID_SIZE,
		cell_res: int = DEFAULT_CELL_RES,
		force_rebake: bool = false
) -> OctahedralImpostorData:
	var path: String = "" if cache_dir.is_empty() else cache_dir.path_join("%s_impostor.res" % asset_name)
	if not path.is_empty() and not force_rebake and ResourceLoader.exists(path):
		var cached: OctahedralImpostorData = load(path) as OctahedralImpostorData
		if (cached != null and cached.bake_version == BAKE_VERSION and cached.grid_size == grid_size
				and cached.cell_resolution == cell_res and cached.is_valid_impostor()):
			return cached

	var baked: OctahedralImpostorData = await bake_scene(host, scene, asset_name, grid_size, cell_res)
	if baked != null and not path.is_empty():
		DirAccess.make_dir_recursive_absolute(cache_dir)
		var error: Error = ResourceSaver.save(baked, path, ResourceSaver.FLAG_COMPRESS)
		if error != OK:
			push_warning("OctahedralImpostorBaker: could not save %s (%s)" % [path, error_string(error)])
	return baked


## Colour, texture, roughness and leaf flag of a tree material. Leaves are materials with transparency
## or with a telling name.
static func read_material(material: Material) -> Dictionary:
	var result: Dictionary = {"tint": Color.WHITE, "texture": null, "roughness": 0.75, "is_leaf": false}
	var base: BaseMaterial3D = material as BaseMaterial3D
	if base == null:
		return result
	result["tint"] = base.albedo_color
	result["texture"] = base.albedo_texture
	result["roughness"] = base.roughness
	var is_leaf: bool = base.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
	for word: String in ["leaf", "leaves", "twig", "needle", "foliage"]:
		is_leaf = is_leaf or base.resource_name.to_lower().contains(word)
	result["is_leaf"] = is_leaf
	return result


## Renders all views in a separate viewport, three passes each. Takes 3 x grid_size x grid_size frames.
static func bake_scene(
		host: Node,
		scene: PackedScene,
		asset_name: String,
		grid_size: int = DEFAULT_GRID_SIZE,
		cell_res: int = DEFAULT_CELL_RES
) -> OctahedralImpostorData:
	if host == null or scene == null or host.get_tree() == null:
		return null

	var shader_path: String = (OctahedralImpostorBaker as Script).resource_path.get_base_dir().path_join("shaders/impostor_bake_pass.gdshader")
	var bake_shader: Shader = load(shader_path) as Shader
	if bake_shader == null:
		push_error("OctahedralImpostorBaker: failed to load bake shader at " + shader_path)
		return null

	# Create completely isolated World3D SubViewport so main scene lighting/geometry never interferes
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.use_hdr_2d = true # Linear RGBA16F render target: exact linear Normals/Depth/ORM with zero gamma distortion!
	vp.msaa_3d = Viewport.MSAA_4X # Preserves fine sub-pixel leaf sprigs cleanly!
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	vp.size = Vector2i(cell_res, cell_res)
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	host.add_child(vp)

	# Neutral linear unshaded environment inside the bake viewport
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.0, 0.0, 0.0, 0.0)
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)

	var target_root: Node3D = scene.instantiate() as Node3D
	target_root.transform = Transform3D.IDENTITY
	vp.add_child(target_root)

	# Compute tight bounding sphere & replace materials with our 3-pass bake materials
	var meshes: Array[MeshInstance3D] = []
	_collect_meshes(target_root, meshes)
	var bounds: Dictionary = _compute_bounding_sphere(meshes)
	var b_center: Vector3 = bounds["center"]
	var b_radius: float = float(bounds["radius"])
	var tree_h: float = float(bounds["height"])

	var bake_mats: Array[ShaderMaterial] = _setup_bake_materials(meshes, bake_shader, b_center, b_radius)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = b_radius * 2.0
	cam.near = 0.05
	cam.far = b_radius * 6.0
	cam.current = true
	vp.add_child(cam)

	var atlas_dim: int = grid_size * cell_res
	var alb_atlas: Image = Image.create(atlas_dim, atlas_dim, false, Image.FORMAT_RGBA8)
	var nrm_atlas: Image = Image.create(atlas_dim, atlas_dim, false, Image.FORMAT_RGBA8)
	var surface_atlas: Image = Image.create(atlas_dim, atlas_dim, false, Image.FORMAT_RGBA8)

	var tree: SceneTree = host.get_tree()
	await tree.process_frame

	for iy: int in range(grid_size):
		var v_oct: float = float(iy) / float(maxi(grid_size - 1, 1))
		for ix: int in range(grid_size):
			var u_oct: float = float(ix) / float(maxi(grid_size - 1, 1))
			var dir: Vector3 = hemi_octa_decode(Vector2(u_oct, v_oct))
			var basis: Basis = frame_basis(dir)
			cam.global_transform = Transform3D(basis, b_center + dir * (b_radius * 2.4))

			for bm: ShaderMaterial in bake_mats:
				bm.set_shader_parameter("bake_cam_dir", dir)

			# Pass 0: Albedo + Alpha (convert HDR linear -> sRGB RGBA8 for exact albedo storage)
			for bm: ShaderMaterial in bake_mats:
				bm.set_shader_parameter("pass_mode", 0)
			vp.render_target_update_mode = SubViewport.UPDATE_ONCE
			await RenderingServer.frame_post_draw
			var img_alb: Image = vp.get_texture().get_image()
			img_alb.linear_to_srgb()
			if img_alb.get_format() != Image.FORMAT_RGBA8:
				img_alb.convert(Image.FORMAT_RGBA8)

			# Pass 1: Object-Space Normal (exact linear -> RGBA8, NO gamma curve!)
			for bm: ShaderMaterial in bake_mats:
				bm.set_shader_parameter("pass_mode", 1)
			vp.render_target_update_mode = SubViewport.UPDATE_ONCE
			await RenderingServer.frame_post_draw
			var img_nrm: Image = vp.get_texture().get_image()
			if img_nrm.get_format() != Image.FORMAT_RGBA8:
				img_nrm.convert(Image.FORMAT_RGBA8)

			# Pass 2: Depth (R), Roughness (G), Leaf SSS (B) (exact linear -> RGBA8, NO gamma curve!)
			for bm: ShaderMaterial in bake_mats:
				bm.set_shader_parameter("pass_mode", 2)
			vp.render_target_update_mode = SubViewport.UPDATE_ONCE
			await RenderingServer.frame_post_draw
			var img_d: Image = vp.get_texture().get_image()
			if img_d.get_format() != Image.FORMAT_RGBA8:
				img_d.convert(Image.FORMAT_RGBA8)

			var rect := Rect2i(0, 0, cell_res, cell_res)
			var corner := Vector2i(ix, iy) * cell_res
			alb_atlas.blit_rect(img_alb, rect, corner)
			nrm_atlas.blit_rect(img_nrm, rect, corner)
			surface_atlas.blit_rect(img_d, rect, corner)

	vp.queue_free()

	var atlases: Array[Image] = _finish_atlases(alb_atlas, nrm_atlas, surface_atlas, cell_res)
	if atlases.is_empty():
		return null

	var data := OctahedralImpostorData.new()
	data.bake_version = BAKE_VERSION
	data.asset_name = asset_name
	data.grid_size = grid_size
	data.cell_resolution = cell_res
	data.bounding_center = b_center
	data.bounding_radius = b_radius
	data.tree_height = tree_h
	data.albedo_alpha_texture = _to_texture(atlases[0], false)
	data.normal_depth_texture = _to_texture(atlases[1], true)
	data.orm_sss_texture = _to_texture(atlases[2], false)
	return data


static func _to_texture(image: Image, keep_exact: bool) -> Texture2D:
	image.generate_mipmaps()
	var texture := PortableCompressedTexture2D.new()
	texture.keep_compressed_buffer = true
	var mode := PortableCompressedTexture2D.COMPRESSION_MODE_LOSSLESS if keep_exact else PortableCompressedTexture2D.COMPRESSION_MODE_BPTC
	texture.create_from_image(image, mode)
	return texture


## Runs impostor_finish.glsl on its own rendering device. Returns colour, normal + depth, and
## occlusion + roughness + leaf atlases, or nothing on failure.
static func _finish_atlases(albedo: Image, normal: Image, surface: Image, cell_res: int) -> Array[Image]:
	var path: String = (OctahedralImpostorBaker as Script).resource_path.get_base_dir().path_join("shaders/impostor_finish.glsl")
	var file: RDShaderFile = load(path) as RDShaderFile
	var rd: RenderingDevice = RenderingServer.create_local_rendering_device()
	if file == null or rd == null:
		push_error("OctahedralImpostorBaker: baking needs " + path + " and a RenderingDevice renderer")
		return []
	var shader: RID = rd.shader_create_from_spirv(file.get_spirv())
	var pipeline: RID = rd.compute_pipeline_create(shader)
	var size: Vector2i = albedo.get_size()

	var format := RDTextureFormat.new()
	format.width = size.x
	format.height = size.y
	format.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	format.usage_bits = (RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
			| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT)
	var textures: Array[RID] = []
	for image: Image in [albedo, normal, surface, surface]:
		textures.append(rd.texture_create(format, RDTextureView.new(), [image.get_data()]))
	format.format = RenderingDevice.DATA_FORMAT_R16G16_SINT
	var nearest: Array[RID] = [rd.texture_create(format, RDTextureView.new()), rd.texture_create(format, RDTextureView.new())]

	var sets: Array[RID] = []
	for i: int in 2:
		var uniforms: Array[RDUniform] = []
		var bound: Array[RID] = textures + ([nearest[i], nearest[1 - i]] as Array[RID])
		for binding: int in bound.size():
			var uniform := RDUniform.new()
			uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
			uniform.binding = binding
			uniform.add_id(bound[binding])
			uniforms.append(uniform)
		sets.append(rd.uniform_set_create(uniforms, shader, 0))

	var steps: Array[Vector2i] = [Vector2i(0, 0)] # stage, stride
	var stride: int = nearest_po2(cell_res) >> 1
	while stride > 0:
		steps.append(Vector2i(1, stride))
		stride >>= 1
	steps.append(Vector2i(2, 0))
	var list: int = rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list, pipeline)
	for i: int in steps.size():
		rd.compute_list_bind_uniform_set(list, sets[i % 2], 0)
		var push := PackedInt32Array([steps[i].x, steps[i].y, cell_res, 0]).to_byte_array()
		rd.compute_list_set_push_constant(list, push, push.size())
		rd.compute_list_dispatch(list, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)
		rd.compute_list_add_barrier(list)
	rd.compute_list_end()
	rd.submit()
	rd.sync()

	var results: Array[Image] = []
	for texture: RID in [textures[0], textures[1], textures[3]]:
		results.append(Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, rd.texture_get_data(texture, 0)))
	for rid: RID in sets + textures + nearest + ([pipeline, shader] as Array[RID]):
		rd.free_rid(rid)
	rd.free()
	return results


static func _collect_meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D:
		out.append(node as MeshInstance3D)
	for c: Node in node.get_children():
		_collect_meshes(c, out)


static func _compute_bounding_sphere(meshes: Array[MeshInstance3D]) -> Dictionary:
	var min_v := Vector3(1e9, 1e9, 1e9)
	var max_v := Vector3(-1e9, -1e9, -1e9)
	for mi: MeshInstance3D in meshes:
		if mi.mesh == null:
			continue
		var xf: Transform3D = mi.global_transform
		var aabb: AABB = mi.mesh.get_aabb()
		for k: int in range(8):
			var c: Vector3 = xf * aabb.get_endpoint(k)
			min_v = min_v.min(c)
			max_v = max_v.max(c)

	var center: Vector3 = (min_v + max_v) * 0.5
	var max_r2: float = 0.01
	for mi: MeshInstance3D in meshes:
		if mi.mesh == null:
			continue
		var xf: Transform3D = mi.global_transform
		for s: int in range(mi.mesh.get_surface_count()):
			var arr: Array = mi.mesh.surface_get_arrays(s)
			if arr.size() <= Mesh.ARRAY_VERTEX or arr[Mesh.ARRAY_VERTEX] == null:
				continue
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			for v: Vector3 in verts:
				var p: Vector3 = xf * v
				var d2: float = p.distance_squared_to(center)
				if d2 > max_r2:
					max_r2 = d2

	# Add small 4% padding so silhouettes never clip cell borders
	return {
		"center": center,
		"radius": sqrt(max_r2) * 1.04,
		"height": maxf(max_v.y - min_v.y, 0.5),
	}


static func _setup_bake_materials(
		meshes: Array[MeshInstance3D],
		bake_shader: Shader,
		b_center: Vector3,
		b_radius: float
) -> Array[ShaderMaterial]:
	var created: Array[ShaderMaterial] = []
	for mi: MeshInstance3D in meshes:
		if mi.mesh == null:
			continue
		for s: int in range(mi.mesh.get_surface_count()):
			var orig_mat: Material = mi.get_active_material(s)
			var bm := ShaderMaterial.new()
			bm.shader = bake_shader
			bm.set_shader_parameter("bake_bounds_center", b_center)
			bm.set_shader_parameter("bake_bounds_radius", b_radius)

			var info: Dictionary = read_material(orig_mat)
			var is_leaf: bool = info["is_leaf"]
			bm.set_shader_parameter("albedo_tint", info["tint"])
			if info["texture"] != null:
				bm.set_shader_parameter("albedo_tex", info["texture"])
			bm.set_shader_parameter("use_albedo_tex", 1.0 if info["texture"] != null else 0.0)
			bm.set_shader_parameter("use_alpha_scissor", 1.0 if is_leaf else 0.0)
			bm.set_shader_parameter("alpha_scissor", 0.18)
			bm.set_shader_parameter("roughness_val", info["roughness"])
			bm.set_shader_parameter("sss_mask_val", 1.0 if is_leaf else 0.0)

			mi.set_surface_override_material(s, bm)
			created.append(bm)
	return created
