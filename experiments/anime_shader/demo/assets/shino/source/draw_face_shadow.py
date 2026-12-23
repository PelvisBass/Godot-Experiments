"""Draws the shadow shapes on Shino's face that face_shadow_map.tres turns into textures/face_shadow.exr.
White is lit. Seventeen drawings, for light from straight ahead (0 degrees) around her left side to straight behind (180).
The edge is a meridian of the head, as on a ball. Needs numpy and Pillow."""
import os
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SIZE, SCALE = 512, 4
N = SIZE * SCALE
v, u = np.mgrid[0:N, 0:N] / (N - 1.0)
side = u - 0.5
# Degrees around the head from the middle of the face, positive towards her left. Fitted to the model.
around = 214.0 * side - 80.0 * side ** 3
# Below the jaw the skin always lies in shadow, like the neck it runs into.
jaw = v < 0.862 - 0.45 * side ** 2


def triangle(points, size):
    """A triangle with slightly rounded corners, shrunk towards the foot of the nose. Corners go clockwise."""
    if size <= 0.0:
        return np.zeros_like(u, dtype=bool)
    foot = np.array((0.5, 0.688))
    points = [(np.array(p) - foot) * size + foot for p in points]
    rounding = 0.0015 * size
    total = 0.0
    for k in range(3):
        (ax, ay), (bx, by) = points[k], points[(k + 1) % 3]
        inside = ((bx - ax) * (v - ay) - (by - ay) * (u - ax)) / np.hypot(bx - ax, by - ay)
        total = total + np.exp(-np.clip(inside / rounding, -60, 60))
    return total < 1.0


NOSE_DARK = [(0.5005, 0.640), (0.5005, 0.690), (0.473, 0.686)]  # beside the nose, away from the light
NOSE_LIT = [(0.4995, 0.640), (0.527, 0.686), (0.4995, 0.690)]   # its flank towards the light

for i in range(17):
    angle = i * 11.25
    lit = around > angle - 90.0
    if angle > 90.0:
        lit |= triangle(NOSE_LIT, min(1.0, (163.0 - angle) / 60.0))
    if angle > 0.0:
        lit &= ~triangle(NOSE_DARK, min(1.0, 0.35 + angle / 90.0))
    lit &= jaw
    if angle == 180.0:
        lit[:] = False
    Image.fromarray((lit * 255).astype(np.uint8)).resize((SIZE, SIZE), Image.BOX).save(
        os.path.join(HERE, "face_shadow_%d.png" % (i + 1)))
