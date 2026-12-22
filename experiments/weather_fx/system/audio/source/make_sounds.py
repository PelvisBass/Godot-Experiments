#!/usr/bin/env python3
"""Synthesises every sound of the weather_fx module. Needs numpy and ffmpeg.

Usage: make_sounds.py [output folder]

Nothing here is a recording. Loops are built on a circle, so they repeat without a click.
Thunder adds up the pressure pulses of a crooked lightning channel in the order they arrive.
"""
import os
import subprocess
import sys
import tempfile
import wave
from concurrent.futures import ProcessPoolExecutor

import numpy as np

RATE = 44100
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")


def shaped_noise(rng, seconds, points):
    """Looping noise with a spectrum given as (Hz, dB) points."""
    n = int(seconds * RATE)
    f = np.fft.rfftfreq(n, 1.0 / RATE)
    hz, db = zip(*points)
    gain = 10 ** (np.interp(np.log2(np.maximum(f, 1.0)), np.log2(hz), db) / 20.0)
    spectrum = gain * np.exp(2j * np.pi * rng.random(len(f)))
    spectrum[0] = 0
    x = np.fft.irfft(spectrum, n)
    return x / np.sqrt(np.mean(x ** 2))


def slow_wave(rng, seconds, fastest, low, high):
    """A looping random curve between low and high."""
    n = int(seconds * RATE)
    t = np.arange(n) / n * 2 * np.pi
    x = np.zeros(n)
    for k in range(1, max(2, int(fastest * seconds)) + 1):
        x += np.cos(k * t + rng.random() * 2 * np.pi) / np.sqrt(k)
    x = (x - x.min()) / (x.max() - x.min())
    return low + (high - low) * x


def scatter(rng, seconds, per_second, grains, spread_db=14.0):
    """Drops grains at random places on the loop."""
    n = int(seconds * RATE)
    out = np.zeros(n)
    for _ in range(int(seconds * per_second)):
        g = grains[rng.integers(len(grains))]
        at = rng.integers(n)
        level = 10 ** (-abs(rng.normal(0, spread_db / 2)) / 20.0)
        end = at + len(g)
        if end <= n:
            out[at:end] += g * level
        else:
            out[at:] += g[:n - at] * level
            out[:end - n] += g[n - at:] * level
    return out


def tick(rng, ms, low, high):
    """A tiny filtered noise burst: a drop on something hard."""
    n = int(RATE * ms / 1000 * 6)
    x = rng.normal(size=n) * np.exp(-np.arange(n) / (RATE * ms / 1000))
    s = np.fft.rfft(x)
    f = np.fft.rfftfreq(n, 1 / RATE)
    s *= 1 / (1 + (low / np.maximum(f, 1)) ** 4) / (1 + (f / high) ** 4)
    x = np.fft.irfft(s, n)
    return x / np.abs(x).max()


def bubble(rng, low, high):
    """The bubble a drop leaves in water rings at a rising pitch."""
    f0 = np.exp(rng.uniform(np.log(low), np.log(high)))
    decay = 0.13 / f0 ** 0.35 * rng.uniform(0.35, 1.0)
    n = int(RATE * decay * 5)
    t = np.arange(n) / RATE
    x = np.sin(2 * np.pi * f0 * (t + 0.6 * t * t / decay * 0.25)) * np.exp(-t / decay)
    x[:24] *= np.linspace(0, 1, 24)
    return x


def modal(rng, modes, decay, noise=0.15):
    """A struck plate: a few ringing modes and a click."""
    n = int(RATE * decay * 6)
    t = np.arange(n) / RATE
    x = np.zeros(n)
    detune = rng.uniform(0.85, 1.18)
    for f in modes:
        x += rng.uniform(0.2, 1.0) * np.sin(2 * np.pi * f * detune * t + rng.random() * 6) * np.exp(-t / (decay * rng.uniform(0.5, 1.2)) * (f / modes[0]) ** 0.4)
    x += noise * rng.normal(size=n) * np.exp(-t / 0.0015) * 3
    x[:12] *= np.linspace(0, 1, 12)
    return x / np.abs(x).max()


def level(x, rms_db, peak=0.94):
    x = x * 10 ** (rms_db / 20.0) / np.sqrt(np.mean(x ** 2))
    over = np.abs(x).max()
    if over > peak:  # soft knee, so that a rare loud drop does not decide the level
        x = np.tanh(x / peak) * peak
    return x


def rain_bed(seed, drops, hiss, rumble, seconds=14.0):
    channels = []
    base = np.random.default_rng(seed)
    grains = [tick(base, base.uniform(0.4, 1.6), 900, base.uniform(4000, 13000)) for _ in range(70)]
    grains += [bubble(base, 700, 4200) * 0.55 for _ in range(50)]
    for side in range(2):
        rng = np.random.default_rng(seed * 10 + side)
        x = scatter(rng, seconds, drops, grains)
        x /= np.sqrt(np.mean(x ** 2))
        wash = shaped_noise(rng, seconds, [(20, -60), (120, -26), (400, -14), (1200, -6), (3500, 0), (7000, -4), (12000, -13), (20000, -30)])
        low = shaped_noise(rng, seconds, [(20, -40), (70, -8), (180, 0), (420, -7), (1200, -26), (20000, -70)])
        channels.append(x + wash * hiss * slow_wave(rng, seconds, 0.4, 0.85, 1.1) + low * rumble)
    return np.stack(channels)


def surface(kind, seconds=7.0):
    rng = np.random.default_rng(abs(hash_name(kind)))
    if kind == "metal":
        g = [modal(rng, [rng.uniform(420, 900), rng.uniform(1300, 2100), rng.uniform(2500, 3700), rng.uniform(4200, 6400)], rng.uniform(0.03, 0.10)) for _ in range(40)]
        x = scatter(rng, seconds, 46, g) + 0.05 * shaped_noise(rng, seconds, [(20, -60), (300, -12), (900, 0), (4000, -6), (20000, -40)])
    elif kind == "wood":
        g = [modal(rng, [rng.uniform(170, 330), rng.uniform(420, 700), rng.uniform(900, 1500)], rng.uniform(0.008, 0.022), 0.35) for _ in range(40)]
        x = scatter(rng, seconds, 60, g)
    elif kind == "leaves":
        g = [tick(rng, rng.uniform(1.2, 4.5), 700, rng.uniform(2600, 6500)) for _ in range(60)]
        x = scatter(rng, seconds, 130, g, 18) + 0.03 * shaped_noise(rng, seconds, [(20, -60), (800, -10), (3000, 0), (8000, -10), (20000, -40)])
    elif kind == "water":
        g = [bubble(rng, 420, 2600) for _ in range(80)]
        x = scatter(rng, seconds, 52, g, 16) + 0.25 * scatter(rng, seconds, 90, [tick(rng, 1.0, 1500, 7000) for _ in range(20)])
    elif kind == "stone":
        g = [tick(rng, rng.uniform(0.5, 1.8), 1200, rng.uniform(5000, 11000)) for _ in range(60)]
        x = scatter(rng, seconds, 110, g, 16)
    elif kind == "hail":
        g = [modal(rng, [rng.uniform(1200, 2400), rng.uniform(3000, 5200)], rng.uniform(0.004, 0.012), 0.6) for _ in range(50)]
        x = scatter(rng, seconds, 75, g, 16)
    elif kind == "roof":
        g = [modal(rng, [rng.uniform(90, 180), rng.uniform(230, 420), rng.uniform(520, 820)], rng.uniform(0.012, 0.035), 0.12) for _ in range(60)]
        x = scatter(rng, seconds, 240, g, 14)
        x = x / np.sqrt(np.mean(x ** 2)) + 0.55 * shaped_noise(rng, seconds, [(20, -30), (90, -4), (220, 0), (600, -9), (1500, -24), (20000, -70)])
    return x


def hash_name(name):
    value = 7
    for c in name:
        value = (value * 131 + ord(c)) % 1000003
    return value


def wind(seed, howl, seconds=18.0):
    channels = []
    for side in range(2):
        rng = np.random.default_rng(seed * 10 + side)
        swell = np.random.default_rng(seed)  # both ears swell together
        x = shaped_noise(rng, seconds, [(20, -22), (60, -3), (150, 0), (400, -8), (1000, -19), (4000, -36), (20000, -70)]) * slow_wave(swell, seconds, 0.35, 0.35, 1.0)
        if howl:
            for f in (310, 390, 470, 590, 760, 980):
                band = shaped_noise(rng, seconds, [(20, -90), (f / 1.12, -34), (f, 0), (f * 1.12, -34), (20000, -90)])
                x += band * slow_wave(swell, seconds, 0.55, 0.0, 1.0) ** 3 * 0.55
        else:
            x += shaped_noise(rng, seconds, [(20, -80), (900, -8), (2500, 0), (6000, -9), (20000, -50)]) * slow_wave(swell, seconds, 0.6, 0.0, 0.28)
        channels.append(x)
    return np.stack(channels)


def thunder(seed, distance):
    """Pressure at one place from every piece of a crooked channel (after Ribner and Roy, 1982)."""
    rng = np.random.default_rng(seed)
    seconds = 7.0 + min(distance / 450.0, 7.0)
    n = int(seconds * RATE)
    out = np.zeros((2, n + RATE))
    start = np.array([distance, 0.0, 0.0])
    paths = [(start, np.array([rng.normal(0, 0.25), rng.normal(0, 0.25), 1.0]), 4200.0, 1.0)]
    for _ in range(5):
        paths.append((start + np.array([rng.normal(0, 160), rng.normal(0, 160), rng.uniform(500, 3000)]),
                      np.array([rng.normal(), rng.normal(), rng.uniform(-0.4, 0.3)]), rng.uniform(400, 1900), rng.uniform(0.25, 0.6)))
    first = None
    for origin, heading, length, strength in paths:
        steps = int(length / 4.0)
        heading = heading / np.linalg.norm(heading)
        # Crooked on several scales: long bends give rumble its claps, short ones its texture.
        bend = np.cumsum(rng.normal(0, 0.10, (steps, 3)), axis=0)
        bend -= np.linspace(0, 1, steps)[:, None] * bend[-1]
        directions = heading + bend * 0.35 + rng.normal(0, 0.55, (steps, 3))
        directions /= np.linalg.norm(directions, axis=1)[:, None]
        points = origin + np.cumsum(directions * 4.0, axis=0)
        for side, ear in enumerate((np.array([0, -9.0, 1.6]), np.array([0, 9.0, 1.6]))):
            to = points - ear
            r = np.linalg.norm(to, axis=1)
            if first is None:
                first = r.min() / 343.0
            # A piece of channel is loud broadside and weak along its axis.
            broadside = 1.0 - np.abs(np.sum(directions * to, axis=1) / r) * 0.85
            at = ((r / 343.0 - first) * RATE + 0.05 * RATE).astype(int)
            good = (at >= 0) & (at < n)
            np.add.at(out[side], at[good], (strength * broadside / (r / 100.0) * rng.uniform(0.3, 1.0, steps))[good])
    # Every piece sends an N-wave; it stretches and loses its edge on the way.
    width = int(RATE * (0.0032 + 0.0030 * (distance / 1000.0) ** 0.5))
    pulse = np.linspace(1, -1, width)
    f = np.fft.rfftfreq(2 * n, 1 / RATE)
    air = np.exp(-(f / 1000.0) ** 1.6 * distance / 1000.0 * 1.15)
    ground = 1.0 / (1.0 + (28.0 / np.maximum(f, 1)) ** 4)
    tail_n = int(3.2 * RATE)
    result = []
    for side in range(2):
        x = np.fft.irfft(np.fft.rfft(out[side][:n], 2 * n) * np.fft.rfft(pulse, 2 * n) * air * ground, 2 * n)
        # Hills and clouds send it back, late and dull.
        echo = np.random.default_rng(seed * 7 + side).normal(size=tail_n) * np.exp(-np.arange(tail_n) / (0.95 * RATE))
        echo[:int(0.06 * RATE)] = 0
        back = np.fft.irfft(np.fft.rfft(x[:n], 2 * n) * np.fft.rfft(echo, 2 * n) / (1 + (f / 260.0) ** 2), 2 * n)
        x = x / np.abs(x).max() + back / np.abs(back).max() * (0.35 + 0.35 * min(distance / 2500.0, 1.0))
        result.append(x[:n])
    x = np.stack(result)
    fade = np.ones(n)
    fade[-int(1.8 * RATE):] = np.cos(np.linspace(0, np.pi / 2, int(1.8 * RATE))) ** 2
    x *= fade
    x = np.tanh(x / np.abs(x).max() * (2.4 if distance < 500 else 1.7))
    return x / np.abs(x).max() * 0.92


JOBS = {
    "rain_light": lambda: level(rain_bed(1, 170, 0.12, 0.0), -27),
    "rain_steady": lambda: level(rain_bed(2, 900, 0.75, 0.10), -22),
    "rain_heavy": lambda: level(rain_bed(3, 2200, 1.7, 0.75), -18),
    "on_metal": lambda: level(surface("metal"), -23),
    "on_wood": lambda: level(surface("wood"), -23),
    "on_leaves": lambda: level(surface("leaves"), -25),
    "on_water": lambda: level(surface("water"), -24),
    "on_stone": lambda: level(surface("stone"), -26),
    "hail": lambda: level(surface("hail"), -23),
    "under_roof": lambda: level(surface("roof", 11.0), -22),
    "wind_soft": lambda: level(wind(5, False), -23),
    "wind_howl": lambda: level(wind(6, True), -21),
}
for index, metres in enumerate((160, 210, 260)):
    JOBS[f"thunder_near_{index}"] = lambda i=index, d=metres: thunder(20 + i, d)
for index, metres in enumerate((1100, 1500, 1900)):
    JOBS[f"thunder_mid_{index}"] = lambda i=index, d=metres: thunder(30 + i, d)
for index, metres in enumerate((4200, 5200, 6500)):
    JOBS[f"thunder_far_{index}"] = lambda i=index, d=metres: thunder(40 + i, d)


def make(name):
    x = np.atleast_2d(JOBS[name]())
    data = (np.clip(x.T, -1, 1) * 32767).astype("<i2")
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, "x.wav")
        with wave.open(path, "wb") as w:
            w.setnchannels(x.shape[0])
            w.setsampwidth(2)
            w.setframerate(RATE)
            w.writeframes(data.tobytes())
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", path, "-c:a", "libvorbis", "-q:a", "5",
                        os.path.join(OUT, name + ".ogg")], check=True)
    rms = 20 * np.log10(np.sqrt(np.mean(x ** 2)))
    return f"{name:16s} {x.shape[1] / RATE:5.1f} s  rms {rms:6.1f} dB  peak {np.abs(x).max():.2f}"


if __name__ == "__main__":
    with ProcessPoolExecutor(max_workers=6) as pool:
        for line in pool.map(make, JOBS):
            print(line)
