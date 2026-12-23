class_name DemoCatalog
extends RefCounted
## Every demo the menu offers, in the order it shows them. To add one, add an entry here and its pictures in previews/
## (see tools/capture_previews.gd).

const PREVIEWS: String = "res://menu/previews"

## keys: pairs of key and what it does. Only the ones worth knowing before the demo opens.
const DEMOS: Array[Dictionary] = [
	{
		"id": "weather_fx", "name": "Weather effects", "kind": "Sky and weather",
		"scene": "weather_fx/demo/weather_showcase.tscn",
		"text": "Rain, snow that builds up, puddles, hail and lightning over a small village, all kept out by its roofs.",
		"keys": [["1 – 0", "Weather"], ["F1 – F6", "Views"], ["N", "Time of day"], ["L", "Lightning"]],
	},
	{
		"id": "clouds", "name": "Volumetric clouds", "kind": "Sky and weather",
		"scene": "volumetric_clouds/demo/volumetric_clouds_demo.tscn",
		"text": "Clouds with real depth over a curved planet. Fly under them, through them and out above.",
		"keys": [["1 – 6", "Views"], ["F1 – F7", "Weather"], ["Y", "Style"], ["W A S D", "Fly"]],
	},
	{
		"id": "weather", "name": "Wind and weather", "kind": "Sky and weather",
		"scene": "weather/demo/weather_demo.tscn",
		"text": "One wind and one weather that grass, trees, rain and clouds all follow, from a clear sky to a blizzard.",
		"keys": [["F1 – F7", "Weather"], ["X", "Shockwave"], ["V", "Whirlwind"]],
	},
	{
		"id": "coastal_cove", "name": "Coastal cove", "kind": "Fluid water",
		"scene": "fluid_water/demo/coastal_cove_demo.tscn",
		"text": "Surf, a waterfall and a river that are simulated, not animated. Go under the surface and look back up.",
		"keys": [["1 – 8", "Views"], ["Left drag", "Splash"], ["Right drag", "Orbit"]],
	},
	{
		"id": "waterfall_flume", "name": "Waterfall", "kind": "Fluid water",
		"scene": "fluid_water/demo/waterfall_flume_demo.tscn",
		"text": "Water leaves the surface as particles, falls, and joins the simulation again where it lands.",
		"keys": [["1 – 5", "Views"], ["Left drag", "Splash"], ["Right drag", "Orbit"]],
	},
	{
		"id": "lab_tank", "name": "Wave tank", "kind": "Fluid water",
		"scene": "fluid_water/demo/lab_tank_demo.tscn",
		"text": "A plain tank with two pillars and a beach, built to check that the waves behave like real ones.",
		"keys": [["1 – 6", "Views"], ["Left drag", "Splash"], ["Right drag", "Orbit"]],
	},
	{
		"id": "strand_hair", "name": "Strand hair", "kind": "Characters",
		"scene": "strand_hair/demo/strand_hair_demo.tscn",
		"text": "Every strand is simulated and drawn on the GPU. Nineteen hairstyles, beards, hats, and a hand to comb through it all.",
		"keys": [["← →", "Hairstyle"], ["G", "Hand"], ["C", "Crowd"], ["F", "Fan"]],
	},
	{
		"id": "anime", "name": "Anime characters", "kind": "Characters",
		"scene": "anime_shader/demo/anime_demo.tscn",
		"text": "Drawn light, real weather. She waits at a country bus stop through a summer day and a rainy night.",
		"keys": [["1 – 7", "Views"], ["N", "Time of day"], ["C", "Ordinary material"], ["V", "Send a car"]],
	},
	{
		"id": "active_ragdoll", "name": "Active ragdoll", "kind": "Characters",
		"scene": "active_ragdoll/demo/street_reactions_demo.tscn",
		"text": "People who stay on their feet with their own muscles. Shove them, trip them, throw a crate at them, and watch them try.",
		"keys": [["1 – 6", "Scenes"], ["Right click", "Shove"], ["F", "Crate"], ["T", "Slow motion"]],
	},
	{
		"id": "glass", "name": "Glass and rain", "kind": "Light and glass",
		"scene": "shader_experiments/glass/demo/glass_demo.tscn",
		"text": "Drops cling to the window until they are too heavy, then run, merge and leave beads behind.",
		"keys": [["1 – 6", "Views"], ["T", "Kind of glass"], ["V", "Wind"], ["C", "Wipe dry"]],
	},
	{
		"id": "bottle_liquid", "name": "Bottle liquid", "kind": "Light and glass",
		"scene": "bottle_liquid/demo/bottle_liquid_demo.tscn",
		"text": "Ray-traced glass filled with drinks that slosh, foam and keep their volume however you tip them.",
		"keys": [["Left drag", "Shake"], ["Q  E", "Tilt"], ["1 – 6", "Drinks"], ["F", "Drop a bottle"]],
	},
	{
		"id": "retroreflection", "name": "Retroreflection", "kind": "Light and glass",
		"scene": "shader_experiments/retroreflection/demo/retroreflection_demo.tscn",
		"text": "Road signs that light up only for whoever holds the lamp, and show a rainbow at one steep angle.",
		"keys": [["1 – 6", "Views"], ["F", "Flashlight"], ["R", "Effect"], ["W A S D", "Drive"]],
	},
	{
		"id": "grass", "name": "Grass", "kind": "Grass and trees",
		"scene": "vegetation_grass/demo/grass_demo.tscn",
		"text": "A meadow of real curved blades that bend in the wind and stay trampled where something has walked.",
		"keys": [["1 – 6", "Views"], ["F1 – F4", "Styles"], ["X", "Shockwave"], ["W A S D", "Fly"]],
	},
	{
		"id": "forest", "name": "Forest", "kind": "Grass and trees",
		"scene": "vegetation_grass/demo/forest_impostor_demo.tscn",
		"text": "A whole valley of trees. Most of them are two triangles each, and it is hard to tell which.",
		"keys": [["1 – 6", "Views"], ["R", "Orbit"], ["X", "Shockwave"], ["W A S D", "Fly"]],
	},
]


static func count() -> int:
	return DEMOS.size()


static func scene_path(index: int) -> String:
	return "res://experiments/" + (DEMOS[index]["scene"] as String)


static func picture_path(index: int, suffix: String = "") -> String:
	return PREVIEWS.path_join("%s%s.webp" % [DEMOS[index]["id"], suffix])
