@tool
class_name RetroreflectiveMaterial
extends ShaderMaterial
## Reflective sheeting that sends light back to the lamp it came from. Assign it like any other material and
## pick a grade; every value the grade sets can be edited afterwards as a shader parameter.

enum Grade {
	PRISMATIC_LONG_RANGE, ## Bright, narrow return. Matches the US rail rule 49 CFR 224.
	PRISMATIC_WIDE, ## Same rated brightness, wider beam: modern signs seen from trucks and up close.
	GLASS_BEAD, ## Older signs. Dimmer, no rainbow, keeps working at steep angles.
	FABRIC_TAPE, ## Silver tape on high-visibility clothing.
	MOULDED_REFLECTOR, ## Plastic road studs, posts and bicycle reflectors with visible prisms.
	ROAD_PAINT, ## Lane markings with beads, seen almost edge on.
}

const GRADES: Dictionary[Grade, Dictionary] = {
	Grade.PRISMATIC_LONG_RANGE: {
		&"coefficient": 600.0, &"lobe_width": 0.00375, &"entrance_limit_degrees": 65.5, &"leak_sensitivity": 0.3,
		&"dispersion": 0.35, &"cell_size": 0.004, &"seam_width": 0.1, &"cell_tilt": 0.006,
		&"roughness": 0.35, &"water_loss": 0.1,
	},
	Grade.PRISMATIC_WIDE: {
		&"coefficient": 580.0, &"lobe_width": 0.0085, &"entrance_limit_degrees": 65.5, &"leak_sensitivity": 0.3,
		&"dispersion": 0.35, &"cell_size": 0.004, &"seam_width": 0.1, &"cell_tilt": 0.006,
		&"roughness": 0.35, &"water_loss": 0.1,
	},
	Grade.GLASS_BEAD: {
		&"coefficient": 70.0, &"lobe_width": 0.008, &"entrance_limit_degrees": 80.0, &"leak_sensitivity": 0.0,
		&"dispersion": 0.0, &"cell_size": 0.0, &"seam_width": 0.0, &"cell_tilt": 0.0,
		&"roughness": 0.4, &"water_loss": 0.1,
	},
	Grade.FABRIC_TAPE: {
		&"coefficient": 400.0, &"lobe_width": 0.007, &"entrance_limit_degrees": 85.0, &"leak_sensitivity": 0.0,
		&"dispersion": 0.0, &"cell_size": 0.0, &"seam_width": 0.0, &"cell_tilt": 0.0,
		&"roughness": 0.6, &"water_loss": 0.75,
	},
	Grade.MOULDED_REFLECTOR: {
		&"coefficient": 1500.0, &"lobe_width": 0.004, &"entrance_limit_degrees": 65.5, &"leak_sensitivity": 0.5,
		&"dispersion": 0.6, &"cell_size": 0.0025, &"seam_width": 0.05, &"cell_tilt": 0.012,
		&"roughness": 0.15, &"water_loss": 0.05,
	},
	Grade.ROAD_PAINT: {
		&"coefficient": 0.03, &"lobe_width": 0.02, &"entrance_limit_degrees": 90.0, &"leak_sensitivity": 0.0,
		&"dispersion": 0.0, &"cell_size": 0.0, &"seam_width": 0.0, &"cell_tilt": 0.0,
		&"roughness": 0.8, &"water_loss": 0.9,
	},
}

@export var grade: Grade = Grade.PRISMATIC_LONG_RANGE:
	set(value):
		grade = value
		apply_grade()

## Values that differ from the grade. Declared after it so that loading or duplicating a material puts them back
## once the grade has been applied.
@warning_ignore("unused_private_class_variable")
@export_storage var _overrides: Dictionary:
	get:
		var edited: Dictionary = {}
		var values: Dictionary = GRADES[grade]
		for key: StringName in values:
			var current: Variant = get_shader_parameter(key)
			if current != null and not is_equal_approx(current as float, values[key] as float):
				edited[key] = current
		return edited
	set(value):
		for key: StringName in value:
			set_shader_parameter(key, value[key])


func _init() -> void:
	if shader == null:
		var base_dir: String = (get_script() as Script).resource_path.get_base_dir()
		shader = load(base_dir.path_join("shaders/retro_sheeting.gdshader")) as Shader
		apply_grade()


## Resets every parameter the grade defines. Colour, textures and viewer spread are left alone.
func apply_grade() -> void:
	var values: Dictionary = GRADES[grade]
	for key: StringName in values:
		set_shader_parameter(key, values[key])


static func create(p_grade: Grade, color: Color = Color.WHITE, size: Vector2 = Vector2(0.75, 0.75)) -> RetroreflectiveMaterial:
	var material := RetroreflectiveMaterial.new()
	material.grade = p_grade
	material.set_shader_parameter(&"albedo", color)
	material.set_shader_parameter(&"surface_size", size)
	return material
