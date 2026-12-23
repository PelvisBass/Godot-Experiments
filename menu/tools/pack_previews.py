"""Turns the captures of capture_previews.gd into the files the menu loads.

    python3 menu/tools/pack_previews.py <folder with the captures>

Needs Pillow. For every demo: <id>.webp (backdrop), <id>_depth.webp and <id>_card.webp.
"""
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image, ImageFilter, ImageOps

OUT = Path(__file__).resolve().parent.parent / "previews"
# How far right the middle of the card picture sits, as a share of the spare width.
CARD_FOCUS = {"strand_hair": 0.95, "retroreflection": 0.8, "active_ragdoll": 0.75, "bottle_liquid": 0.75, "coastal_cove": 0.6, "anime": 0.85}

# Rain and clouds are not in the depth map. A soft one bends them gently instead of breaking them at every roof edge.
DEPTH_BLUR = {"weather_fx": 45, "glass": 45, "clouds": 30, "anime": 20}


def pack(source: Path) -> None:
    name = source.stem
    picture = Image.open(source).convert("RGB")
    picture.save(OUT / f"{name}.webp", quality=84, method=5)
    card = ImageOps.fit(picture, (512, 288), Image.LANCZOS, centering=(CARD_FOCUS.get(name, 0.5), 0.5))
    if name in ("retroreflection", "strand_hair"):  # small subjects: go closer
        width, height = picture.size
        box = (0.55, 0.2, 0.85, 0.2 + 0.3 * width / height * 9 / 16) if name == "retroreflection" else (0.5, 0.08, 0.96, 0.08 + 0.46 * width / height * 9 / 16)
        card = picture.crop((int(box[0] * width), int(box[1] * height), int(box[2] * width), int(box[3] * height))).resize((512, 288), Image.LANCZOS)
    card.save(OUT / f"{name}_card.webp", quality=86, method=5)
    # Near things are widened a little and the steps softened, so the parallax stretches the background, not the subject.
    depth = Image.open(source.with_name(f"{name}_depth.png")).convert("L").resize((1024, 432), Image.LANCZOS)
    depth = ImageOps.autocontrast(depth.filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.GaussianBlur(DEPTH_BLUR.get(name, 3))), cutoff=0.5)
    depth.save(OUT / f"{name}_depth.webp", quality=90, method=5)


if __name__ == "__main__":
    sources = [p for p in sorted(Path(sys.argv[1]).glob("*.png")) if not p.stem.endswith("_depth")]
    with ThreadPoolExecutor(6) as pool:
        list(pool.map(pack, sources))
    print(f"{len(sources)} demos, {sum(p.stat().st_size for p in OUT.glob('*.webp')) / 1e6:.1f} MB")
