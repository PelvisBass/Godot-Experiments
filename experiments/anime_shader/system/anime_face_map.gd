@tool
class_name AnimeFaceMap
extends Resource
## Makes a face shadow map from drawings. Paint black and white pictures on the layout of the face texture, white where
## the face is lit, for a light that moves from the front of the face around the character's left side to the back. Put
## them in here in that order, evenly spaced, and press the button. The result goes into `face_shadow_tex` of the face
## material, with `face_shadow_mirrored` on.
##
## Every spot gets the moment at which the edge of the shadow passes it, measured between the drawings by the distance
## to their edges. The lit part has to shrink from one drawing to the next.

## From light straight ahead to light straight behind. Nine drawings are 22.5 degrees apart. Keep hard edges.
@export var drawings: Array[Texture2D] = []
## Width and height of the finished map.
@export_range(64, 1024, 1) var size: int = 512
## An .exr keeps edges clean. A .png has too few steps for hard shadows.
@export_global_file("*.exr", "*.png") var save_to: String = ""
@export_tool_button("Make the map") var _button: Callable = make


func make() -> void:
	var pictures: Array[Image] = []
	for drawing: Texture2D in drawings:
		if drawing != null:
			pictures.append(drawing.get_image())
	if pictures.size() < 2 or save_to.is_empty():
		push_warning("AnimeFaceMap: needs at least two drawings and a place to save to")
		return
	var map: Image = from_drawings(pictures, size)
	var error: Error = OK
	if save_to.get_extension().to_lower() == "exr":
		map.convert(Image.FORMAT_RH)
		error = map.save_exr(save_to, true)
	else:
		map.convert(Image.FORMAT_L8)
		error = map.save_png(save_to)
	if error != OK:
		push_error("AnimeFaceMap: could not save %s: %s" % [save_to, error_string(error)])
		return
	print("Face shadow map saved: ", save_to)
	if Engine.is_editor_hint():
		var files: Object = Engine.get_singleton(&"EditorInterface").call(&"get_resource_filesystem")
		files.call(&"scan")


## A grey map: 0 is the first part of the face to fall into shadow, 1 the last.
static func from_drawings(pictures: Array[Image], wide: int = 512) -> Image:
	var fields: Array[PackedFloat32Array] = []
	for picture: Image in pictures:
		fields.append(_edge_distance(picture, wide))
	_fill_blanks(fields)
	var steps: float = float(pictures.size() - 1)
	var values := PackedFloat32Array()
	values.resize(wide * wide)
	for i: int in wide * wide:
		var value: float = 1.0
		for k: int in fields.size():
			var here: float = fields[k][i]
			if here <= 0.0: # dark from this drawing on
				if k == 0:
					value = 0.0
				else:
					var before: float = fields[k - 1][i]
					value = (k - 1 + before / (before - here)) / steps
				break
		values[i] = value
	return Image.create_from_data(wide, wide, false, Image.FORMAT_RF, values.to_byte_array())


## A drawing that is all white or all black has no edge to measure from. The edge then enters at the spot furthest from
## the one in the neighbouring drawing.
static func _fill_blanks(fields: Array[PackedFloat32Array]) -> void:
	for k: int in fields.size():
		if absf(fields[k][0]) < 1e4:
			continue
		var white: bool = fields[k][0] > 0.0
		var beside: PackedFloat32Array = fields[clampi(k + 1 if white else k - 1, 0, fields.size() - 1)]
		if absf(beside[0]) >= 1e4:
			continue
		var most: float = 0.0
		for value: float in beside:
			most = maxf(most, -value if white else value)
		for i: int in beside.size():
			fields[k][i] = most + beside[i] if white else beside[i] - most


## Distance to the edge of the drawing in pixels, positive on the white side.
static func _edge_distance(picture: Image, wide: int) -> PackedFloat32Array:
	var small: Image = picture.duplicate() as Image
	if small.is_compressed():
		small.decompress()
	small.convert(Image.FORMAT_L8)
	small.resize(wide, wide, Image.INTERPOLATE_BILINEAR)
	var bytes: PackedByteArray = small.get_data()
	var to_black := PackedFloat32Array()
	var to_white := PackedFloat32Array()
	to_black.resize(wide * wide)
	to_white.resize(wide * wide)
	for i: int in wide * wide:
		var white: bool = bytes[i] > 127
		to_black[i] = 1e9 if white else 0.0
		to_white[i] = 0.0 if white else 1e9
	_spread(to_black, wide)
	_spread(to_white, wide)
	for i: int in wide * wide: # half a pixel, because the edge runs between two of them
		to_black[i] = sqrt(to_black[i]) - 0.5 if to_black[i] > 0.0 else 0.5 - sqrt(to_white[i])
	return to_black


## Exact squared distance to the nearest zero: lower envelope of parabolas, along the rows and then the columns.
static func _spread(field: PackedFloat32Array, wide: int) -> void:
	var line := PackedFloat32Array()
	line.resize(wide)
	var centers := PackedInt32Array()
	centers.resize(wide)
	var starts := PackedFloat32Array()
	starts.resize(wide + 1)
	for turn: int in 2:
		var step: int = 1 if turn == 0 else wide
		var next: int = wide if turn == 0 else 1
		for row: int in wide:
			var first: int = row * next
			for i: int in wide:
				line[i] = field[first + i * step]
			var last: int = 0
			centers[0] = 0
			starts[0] = -INF
			starts[1] = INF
			for i: int in range(1, wide):
				var cross: float = 0.0
				while true:
					var c: int = centers[last]
					cross = ((line[i] + i * i) - (line[c] + c * c)) / (2.0 * (i - c))
					if cross > starts[last]:
						break
					last -= 1
				last += 1
				centers[last] = i
				starts[last] = cross
				starts[last + 1] = INF
			var at: int = 0
			for i: int in wide:
				while starts[at + 1] < i:
					at += 1
				var c: int = centers[at]
				field[first + i * step] = (i - c) * (i - c) + line[c]
