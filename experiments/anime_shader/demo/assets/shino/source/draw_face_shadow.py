"""Draws the shadow shapes on Shino's face that face_shadow_map.tres turns into textures/face_shadow.exr.
White is lit. Seventeen drawings, for light from straight ahead (0 degrees) around her left side to straight behind (180).
The edge is a meridian of the head, as on a ball. Needs numpy and Pillow."""
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
SIZE, SCALE = 512, 4
N = SIZE * SCALE
v, u = np.mgrid[0:N, 0:N] / (N - 1.0)
side = u - 0.5
# Degrees around the head from the middle of the face, positive towards her left. Fitted to the model.
around = 214.0 * side - 80.0 * side ** 3
# Below the jaw the skin always lies in shadow, like the neck it runs into.
jaw = v < 0.862 - 0.45 * side ** 2


def shape(points, grow=1.0):
    """A filled polygon with rounded corners, scaled around its middle."""
    middle = np.mean(points, axis=0)
    points = [tuple(((np.array(p) - middle) * grow + middle) * N) for p in points]
    picture = Image.new("L", (N, N), 0)
    if grow > 0.0:
        ImageDraw.Draw(picture).polygon(points, fill=255)
    return np.asarray(picture.filter(ImageFilter.GaussianBlur(0.006 * N))) > 127


NOSE_DARK = [(0.4985, 0.632), (0.4985, 0.688), (0.460, 0.682)]                       # beside the nose, away from the light
NOSE_LIT = [(0.5015, 0.628), (0.5015, 0.684), (0.526, 0.680)]                        # its flank towards the light
CHEEK = [(0.268, 0.632), (0.330, 0.648), (0.400, 0.636), (0.392, 0.668), (0.345, 0.712), (0.300, 0.680)]  # below the far eye

for i in range(17):
    angle = i * 11.25
    lit = around > angle - 90.0
    if angle <= 90.0:  # the patch stays lit after the edge has passed it
        lit |= shape(CHEEK)
    if 90.0 < angle < 160.0:
        lit |= shape(NOSE_LIT, 1.0 - (angle - 90.0) / 100.0)
    if angle > 0.0:
        lit &= ~shape(NOSE_DARK, min(0.8, 0.4 + angle / 170.0))
    lit &= jaw
    if angle == 180.0:
        lit[:] = False
    Image.fromarray((lit * 255).astype(np.uint8)).resize((SIZE, SIZE), Image.BOX).save(
        os.path.join(HERE, "face_shadow_%d.png" % (i + 1)))
