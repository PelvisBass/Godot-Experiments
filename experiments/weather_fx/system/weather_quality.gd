class_name WeatherQuality
extends Resource
## How much WeatherFX may spend. Use from_tier() or fill in your own.

enum Tier { LOW, MEDIUM, HIGH, ULTRA }

@export_group("Maps around the camera")
## Side of the square of ground that remembers rain, snow and prints (m).
@export_range(32.0, 160.0, 1.0) var map_extent: float = 80.0
@export var map_size: int = 1024
## Frames between two captures of the scene from above. Moving objects cover the ground this late.
@export_range(3, 30) var capture_interval: int = 3

@export_group("In the air")
@export var drops: int = 16000
@export var tufts: int = 2600
@export var curtains: int = 420
@export var flakes: int = 14000
@export var flake_cards: int = 1500
@export var hailstones: int = 1500
## Loose snow in the wind: skipping grains, ribbons along the ground, veils in the air.
@export var grains: int = 9000
@export var ribbons: int = 420
@export var veils: int = 110
@export var splashes: int = 5000

@export_group("On surfaces")
@export var drips_per_block: int = 3
@export var icicles_per_block: int = 5
## Rings of the snow surface. Each doubles the cell size of the one inside it.
@export_range(2, 6) var snow_rings: int = 5
@export var snow_ring_cells: int = 128
@export var ripples: bool = true


static func from_tier(tier: Tier) -> WeatherQuality:
	var q := WeatherQuality.new()
	match tier:
		Tier.LOW:
			q.map_extent = 64.0; q.map_size = 512; q.capture_interval = 8
			q.drops = 5000; q.tufts = 900; q.curtains = 160; q.flakes = 4500; q.flake_cards = 500
			q.hailstones = 500; q.grains = 2500; q.ribbons = 120; q.veils = 40; q.splashes = 1200; q.drips_per_block = 1; q.icicles_per_block = 2
			q.snow_rings = 4; q.snow_ring_cells = 64
		Tier.MEDIUM:
			q.map_extent = 64.0; q.map_size = 768; q.capture_interval = 5
			q.drops = 10000; q.tufts = 1700; q.curtains = 280; q.flakes = 9000; q.flake_cards = 1000
			q.hailstones = 1000; q.grains = 5000; q.ribbons = 240; q.veils = 70; q.splashes = 2800; q.drips_per_block = 2; q.icicles_per_block = 3
			q.snow_ring_cells = 96
		Tier.ULTRA:
			q.map_extent = 80.0; q.map_size = 2048
			q.drops = 30000; q.tufts = 4500; q.curtains = 700; q.flakes = 26000; q.flake_cards = 2600
			q.hailstones = 3000; q.grains = 18000; q.ribbons = 650; q.veils = 180; q.splashes = 9000; q.drips_per_block = 5; q.icicles_per_block = 7
			q.snow_ring_cells = 192
	return q
