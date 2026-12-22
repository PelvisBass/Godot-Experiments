#!/usr/bin/env python3
"""Draws the tiling textures of the weather showcase. Needs numpy and Pillow.
Per material: _albedo, _normal (OpenGL), _orm (occlusion, roughness, metallic), _height."""
import os
from concurrent.futures import ProcessPoolExecutor

import numpy as np
from PIL import Image

N = 1024
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
V, U = np.meshgrid((np.arange(N) + 0.5) / N, (np.arange(N) + 0.5) / N, indexing="ij")


def step(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def noise(rng, fx, fy=None, octaves=5, gain=0.5):
    """Tiling value noise, 0..1."""
    fy = fy or fx
    total, amp, out = 0.0, 1.0, np.zeros((N, N))
    for _ in range(octaves):
        g = rng.random((fy, fx))
        x, y = U * fx, V * fy
        i, j = np.floor(x).astype(int), np.floor(y).astype(int)
        a, b = x - i, y - j
        a, b = a * a * (3 - 2 * a), b * b * (3 - 2 * b)
        i0, i1, j0, j1 = i % fx, (i + 1) % fx, j % fy, (j + 1) % fy
        out += amp * ((g[j0, i0] * (1 - a) + g[j0, i1] * a) * (1 - b) + (g[j1, i0] * (1 - a) + g[j1, i1] * a) * b)
        total += amp
        amp *= gain
        fx, fy = min(fx * 2, N), min(fy * 2, N)
    return out / total


def cells(rng, nx, ny, jitter):
    """Rounded cells: distance to the border, and a random number for each cell."""
    jx, jy, ident = rng.random((ny, nx)), rng.random((ny, nx)), rng.random((ny, nx))
    x, y = U * nx, V * ny
    f1, f2, who = np.full((N, N), 9.0), np.full((N, N), 9.0), np.zeros((N, N))
    j0 = np.floor(y).astype(int)
    for dj in range(-2, 3):
        j = j0 + dj
        shift = 0.5 * (j % 2)
        i0 = np.floor(x - shift).astype(int)
        for di in range(-2, 3):
            i = i0 + di
            a, b = i % nx, j % ny
            px = i + shift + 0.5 + (jx[b, a] - 0.5) * jitter
            py = j + 0.5 + (jy[b, a] - 0.5) * jitter
            d = np.sqrt((x - px) ** 2 + (y - py) ** 2)
            closer = d < f1
            f2 = np.where(closer, f1, np.minimum(f2, d))
            who = np.where(closer, ident[b, a], who)
            f1 = np.where(closer, d, f1)
    return f2 - f1, f1, who


def lerp(a, b, t):
    return np.asarray(a) * (1 - t[..., None]) + np.asarray(b) * t[..., None]


def save(name, albedo, height, rough, metal=None, bump=6.0, ao=0.7):
    height = np.clip(height, 0, 1)
    gx = (np.roll(height, -1, 1) - np.roll(height, 1, 1)) * bump * N / 1024 * 8
    gy = (np.roll(height, -1, 0) - np.roll(height, 1, 0)) * bump * N / 1024 * 8
    n = np.stack([-gx, gy, np.ones_like(gx)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    blur = height.copy()
    for r in (3, 7, 15):
        blur = (blur + np.roll(blur, r, 0) + np.roll(blur, -r, 0) + np.roll(blur, r, 1) + np.roll(blur, -r, 1)) / 5
    occ = np.clip(1 - np.clip(blur - height, 0, 1) * 2.4 * ao, 0.25, 1)
    metal = np.zeros((N, N)) if metal is None else metal
    for tag, data in (("albedo", np.clip(albedo, 0, 1) ** (1 / 2.2)), ("normal", n * 0.5 + 0.5),
                      ("orm", np.stack([occ, np.clip(rough, 0, 1), metal], -1)), ("height", np.repeat(height[..., None], 3, -1))):
        path = os.path.join(OUT, f"{name}_{tag}.png")
        Image.fromarray((data * 255 + 0.5).astype(np.uint8)).save(path)
        if not os.path.exists(path + ".import"):
            with open(path + ".import", "w") as f:
                f.write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=2\ncompress/high_quality=false\n'
                        f'compress/normal_map={1 if tag == "normal" else 0}\nmipmaps/generate=true\ndetect_3d/compress_to=0\n')


def cobble():
    rng = np.random.default_rng(1)
    border, centre, who = cells(rng, 8, 9, 0.42)
    border = border + (noise(rng, 16) - 0.5) * 0.12
    stone = step(0.04, 0.26, border)
    grit = noise(rng, 64, octaves=4)
    height = stone * (0.62 + 0.26 * who + 0.12 * (1 - centre)) * (0.93 + 0.14 * noise(rng, 24)) + (1 - stone) * 0.10 * grit
    tone = lerp([0.085, 0.082, 0.080], [0.21, 0.195, 0.175], who)
    tone = tone * (0.72 + 0.56 * noise(rng, 20))[..., None] * (0.85 + 0.3 * grit)[..., None]
    warm = step(0.72, 0.9, who)
    tone = lerp(tone, tone * [1.25, 1.0, 0.8], warm)
    joint = lerp([0.045, 0.040, 0.032], [0.045, 0.060, 0.022], step(0.5, 0.68, noise(rng, 6)))
    save("cobble", lerp(joint * (0.7 + 0.6 * grit)[..., None], tone, stone), height, 0.92 - 0.18 * stone + 0.1 * (grit - 0.5), bump=1.6)


def planks():
    rng = np.random.default_rng(2)
    count = 7
    x = U * count
    i = np.floor(x).astype(int) % count
    f = x - np.floor(x)
    ident = rng.random(count)[i]
    gap = step(0.0, 0.035, f) * step(0.0, 0.035, 1 - f)
    grain = noise(rng, 96, 3, 4, 0.6)
    ring = 0.5 + 0.5 * np.sin((f * 5 + ident * 9 + 2.2 * noise(rng, 14, 2, 3)) * 9)
    height = gap * (0.68 + 0.18 * ident + 0.10 * grain + 0.05 * ring)
    tone = lerp([0.085, 0.052, 0.030], [0.20, 0.135, 0.085], np.clip(0.55 * grain + 0.25 * ring + 0.4 * (ident - 0.4), 0, 1))
    worn = lerp(tone, [0.17, 0.155, 0.135], step(0.5, 0.8, noise(rng, 10, 3)) * 0.55)
    save("planks", worn * (0.25 + 0.75 * gap)[..., None], height, 0.72 + 0.2 * grain, bump=1.1)


def shingles():
    rng = np.random.default_rng(3)
    rows, cols = 8, 7
    y = V * rows
    j = np.floor(y).astype(int) % rows
    fy = y - np.floor(y)
    x = U * cols + 0.5 * (j % 2) + (rng.random(rows)[j] - 0.5) * 0.2
    i = np.floor(x).astype(int) % cols
    fx = x - np.floor(x)
    ident = rng.random((rows, cols))[j, i]
    side = step(0.0, 0.05, fx) * step(0.0, 0.05, 1 - fx)
    low = step(0.0, 0.10, 1 - fy - 0.06 * (rng.random((rows, cols))[j, i]))
    height = side * low * (0.32 + 0.52 * fy + 0.12 * ident) + 0.03 * noise(rng, 40)
    grain = noise(rng, 90, 6, 4, 0.6)
    tone = lerp([0.050, 0.046, 0.048], [0.125, 0.105, 0.095], np.clip(ident * 0.75 + (grain - 0.5) * 0.6, 0, 1))
    moss = step(0.56, 0.72, noise(rng, 7)) * (1 - 0.6 * fy)
    tone = lerp(tone, [0.050, 0.068, 0.026], moss * 0.65)
    save("shingles", tone * (0.35 + 0.65 * side * low)[..., None], height, 0.82 + 0.12 * grain, bump=1.8)


def plaster():
    rng = np.random.default_rng(4)
    big, fine = noise(rng, 5), noise(rng, 48, octaves=5)
    chip = step(0.66, 0.71, noise(rng, 7, octaves=6, gain=0.58))
    height = (0.72 + 0.16 * big + 0.12 * fine) * (1 - 0.42 * chip)
    tone = lerp([0.38, 0.33, 0.25], [0.56, 0.50, 0.40], 0.55 * big + 0.45 * fine)
    tone = lerp(tone, [0.24, 0.185, 0.14], chip * 0.85)
    save("plaster", tone, height, 0.88 + 0.08 * fine, bump=0.8)


def corrugated():
    rng = np.random.default_rng(5)
    wave = 0.5 + 0.5 * np.cos(U * 2 * np.pi * 10)
    dents = noise(rng, 6)
    rust = step(0.50, 0.66, noise(rng, 6, octaves=6, gain=0.6) + 0.10 * (1 - wave))
    seam = step(0.0, 0.012, np.abs(V - 0.5) * 2 * 0.5) * 0.12
    height = 0.12 + 0.70 * wave + 0.10 * dents + seam - 0.05
    streaks = noise(rng, 70, 3, 4)
    tone = lerp([0.36, 0.38, 0.39], [0.50, 0.52, 0.53], streaks)
    tone = lerp(tone, lerp([0.13, 0.048, 0.020], [0.26, 0.115, 0.045], noise(rng, 40)), rust)
    save("corrugated", tone, height, 0.38 + 0.12 * streaks + 0.42 * rust, 1 - rust, bump=2.2, ao=0.3)


def turf():
    rng = np.random.default_rng(6)
    clump, fine, soil = noise(rng, 9), noise(rng, 120, octaves=3), step(0.55, 0.70, noise(rng, 5, octaves=6))
    height = 0.25 + 0.45 * clump * (1 - 0.6 * soil) + 0.3 * fine
    tone = lerp([0.030, 0.045, 0.014], [0.10, 0.125, 0.040], np.clip(0.5 * clump + 0.6 * fine - 0.1, 0, 1))
    tone = lerp(tone, lerp([0.055, 0.040, 0.026], [0.125, 0.095, 0.065], fine), soil)
    save("turf", tone, height, 0.93 + 0.05 * fine, bump=1.6)


def masonry():
    rng = np.random.default_rng(7)
    border, centre, who = cells(rng, 5, 8, 0.34)
    border = border + (noise(rng, 14) - 0.5) * 0.14
    stone = step(0.03, 0.15, border)
    grit = noise(rng, 40, octaves=5)
    height = stone * (0.68 + 0.2 * who + 0.12 * grit) + (1 - stone) * 0.18 * grit
    tone = lerp([0.13, 0.125, 0.115], [0.29, 0.27, 0.235], who) * (0.65 + 0.7 * grit)[..., None]
    save("masonry", lerp(np.array([0.10, 0.092, 0.078]) * (0.7 + 0.6 * grit)[..., None], tone, stone), height, 0.86 + 0.1 * grit, bump=1.5)


if __name__ == "__main__":
    with ProcessPoolExecutor(max_workers=4) as pool:
        for job in [pool.submit(f) for f in (cobble, planks, shingles, plaster, corrugated, turf, masonry)]:
            job.result()
