"""Draws the shadow shapes on Shino's face that face_shadow_map.tres turns into textures/face_shadow.png.
White is lit, for light moving from 60 to 120 degrees off the front on the character's left. Needs numpy and Pillow."""
import os
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SIZE, STEPS = 1024, 7
v, u = np.mgrid[0:SIZE, 0:SIZE] / (SIZE - 1.0)


def bump(center_u, center_v, wide, high):
    return np.exp(-((u - center_u) / wide) ** 2 - ((v - center_v) / high) ** 2)


def row(center, high):
    return np.exp(-((v - center) / high) ** 2)


across = (u - 0.5) / 0.44                  # -1 at the right ear, 1 at the left one
across += 0.16 * row(0.33, 0.14)           # the forehead catches light longer
across -= 0.10 * row(0.52, 0.06)           # the eye sockets lose it earlier
across += 0.12 * row(0.66, 0.07)           # cheeks
across -= 0.35 * np.clip((v - 0.70) / 0.2, 0, 1)  # the chin turns away
lit_until = 0.5 + 0.5 * across
lit_until += 0.36 * bump(0.330, 0.640, 0.085, 0.055)   # the lit patch on the cheek that faces away
lit_until -= 0.30 * bump(0.462, 0.615, 0.034, 0.095)   # the shadow the nose throws beside itself

for i in range(STEPS):
    limit = i / (STEPS - 1.0) * 0.98 + 0.01
    picture = np.clip((lit_until - limit) * 120 + 0.5, 0, 1)
    Image.fromarray((picture * 255).astype(np.uint8)).resize((512, 512), Image.LANCZOS).save(
        os.path.join(HERE, "face_shadow_%d.png" % (i + 1)))
