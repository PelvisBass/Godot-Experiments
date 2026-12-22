# Menu

The start screen (`menu/demo_menu.tscn`, the project's main scene). The chosen demo fills the screen, the others wait in a
row, and everything you can press is liquid glass.

![The menu](../images/menu.jpg)

| Where | Input |
| :--- | :--- |
| Menu | `←` `→`, mouse wheel or a click choose; `Enter`, **Open demo** or a click on the chosen card open |
| Demo | `Esc` pauses and opens the panel: previous, all demos, resume, next. `Esc` or `Enter` resumes |
| Both | `F11` full screen |

## How it works

- **Glass** (`menu_glass.gd`, `liquid_glass.gdshader`). One pass draws all shapes of a layer over the screen texture. The
  shapes are rounded boxes whose distances are blended, so neighbours run together. The rim bends what lies behind it,
  each colour by a different amount; the inside magnifies or frosts it. In a demo the glass bends the running 3D picture.
  This is a look, not a simulation: the bend is a curve over the rim, not traced rays.
- **Backdrop** (`menu_backdrop.gd`, `backdrop.gdshader`). A still picture and a depth map per demo. The depth map shifts near
  things more than far ones as the pointer moves. Rain and clouds are not in the depth map, so theirs are blurred heavily.
- **Motion** (`menu_spring.gd`). Damped springs, so any movement can be redirected halfway.
- **Shell** (`demo_shell.gd`). A layer that the menu adds to the root, not an autoload. It covers the screen with the demo's
  picture while the scene loads, shows the panel, and on leaving restores what demos change outside their scene:
  anti-aliasing, time scale, physics ticks, mute and mouse mode. A demo started with **F6** never meets it.

## Adding a demo

1. Add an entry to `menu/demo_catalog.gd`.
2. Add a line to `SHOTS` in `menu/tools/capture_previews.gd`, and a pose if the opening view is not the best one.
3. Take and pack the pictures (needs Python with Pillow):

```bash
godot --path . --resolution 3200x1350 -s res://menu/tools/capture_previews.gd -- out=/tmp/captures only=<id>
python3 menu/tools/pack_previews.py /tmp/captures
```

4. In the import settings, set `<id>.webp` to VRAM Compressed with High Quality, and turn on mipmaps for `<id>_card.webp`.

## Measured

RTX 5070, December 2026, the menu at rest: 0.11 ms of GPU time at 1280 × 720, 0.21 ms at 1920 × 1080 and 0.63 ms at
5120 × 1440.

## Limits

- The pictures are 3200 × 1350, so on a 5120 × 1440 screen they are scaled up and look slightly soft.
- While a demo builds its scene the cover stands still, for up to a second or two.
