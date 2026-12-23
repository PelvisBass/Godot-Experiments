"""Paints the signs, the timetable and the poster of the bus stop. Needs Pillow and Noto Sans CJK (SIL OFL)."""
import glob
import math
import random
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

OUT = Path(__file__).resolve().parent.parent / "textures"
FONT = next(p for w in ("Bold", "Medium", "Regular") for p in glob.glob(f"/usr/share/fonts/**/NotoSansCJK-{w}.ttc", recursive=True))


def font(size):
    return ImageFont.truetype(FONT, size, index=0)


def text(d, at, words, size, fill, anchor="mm"):
    d.text(at, words, font=font(size), fill=fill, anchor=anchor)


def bus(d, x, y, s, body, glass):
    d.rounded_rectangle((x - s, y - s * 0.55, x + s, y + s * 0.42), s * 0.16, fill=body)
    for i in range(4):
        left = x - s * 0.86 + i * s * 0.44
        d.rounded_rectangle((left, y - s * 0.38, left + s * 0.36, y - s * 0.02), s * 0.05, fill=glass)
    for side in (-0.52, 0.52):
        d.ellipse((x + side * s - s * 0.2, y + s * 0.22, x + side * s + s * 0.2, y + s * 0.62), fill=body, outline=glass, width=int(s * 0.06))


def disc():
    im = Image.new("RGB", (1024, 1024), "white")
    d = ImageDraw.Draw(im)
    d.ellipse((14, 14, 1010, 1010), fill=(214, 40, 48))
    d.ellipse((72, 72, 952, 952), fill="white")
    bus(d, 512, 330, 190, (22, 72, 160), "white")
    d.rectangle((60, 500, 964, 690), fill=(22, 72, 160))
    text(d, (512, 592), "ひまわり坂", 142, "white")
    text(d, (512, 770), "HIMAWARI HILL", 64, (22, 72, 160))
    text(d, (512, 858), "Bus Stop", 54, (90, 90, 100))
    im.save(OUT / "sign_disc.png")


def timetable():
    im = Image.new("RGB", (720, 1024), (250, 250, 246))
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, 720, 130), fill=(22, 72, 160))
    text(d, (360, 66), "時刻表", 76, "white")
    text(d, (360, 168), "海岸通り ・ 駅前 行き", 40, (30, 30, 40))
    random.seed(4)
    for i, hour in enumerate(range(7, 21)):
        y = 224 + i * 54
        if i % 2 == 0:
            d.rectangle((24, y - 26, 696, y + 27), fill=(228, 235, 246))
        text(d, (76, y), str(hour), 38, (214, 40, 48))
        minutes = sorted(random.sample(range(2, 58), random.choice((1, 2, 2, 3))))
        for k, minute in enumerate(minutes):
            text(d, (210 + k * 130, y), "%02d" % minute, 36, (30, 30, 40))
    d.line((132, 198, 132, 990), fill=(150, 160, 180), width=3)
    im.save(OUT / "sign_timetable.png")


def machine():
    im = Image.new("RGB", (1024, 216), (245, 248, 252))
    d = ImageDraw.Draw(im)
    for x in range(1024):
        d.line((x, 150 + 22 * math.sin(x / 90), x, 216), fill=(40, 130, 220))
        d.line((x, 176 + 16 * math.sin(x / 70 + 1), x, 216), fill=(20, 80, 180))
    text(d, (330, 84), "つめた〜い", 112, (20, 90, 200))
    text(d, (790, 84), "SODA", 108, (220, 50, 60))
    im.save(OUT / "sign_machine.png")


def board():
    im = Image.new("RGB", (1024, 636), (196, 168, 122))
    d = ImageDraw.Draw(im)
    random.seed(2)
    for _ in range(9000):
        x, y, c = random.randrange(1024), random.randrange(636), random.randint(-16, 16)
        d.point((x, y), fill=(196 + c, 168 + c, 122 + c))
    # Summer festival: fireworks over a hill.
    d.rectangle((60, 46, 470, 596), fill=(18, 24, 66))
    for cx, cy, r, c in ((190, 200, 105, (255, 120, 90)), (350, 150, 78, (255, 215, 90)), (330, 300, 62, (120, 210, 255))):
        for k in range(26):
            a = k / 26 * math.tau
            for s in (0.35, 0.6, 0.85, 1.0):
                px, py, w = cx + math.cos(a) * r * s, cy + math.sin(a) * r * s, 2 + 3 * s
                d.ellipse((px - w, py - w, px + w, py + w), fill=c)
    d.pieslice((-60, 420, 590, 900), 180, 360, fill=(10, 14, 36))
    d.rectangle((0, 46, 59, 636), fill=(196, 168, 122))
    d.rectangle((471, 46, 600, 636), fill=(196, 168, 122))
    d.rectangle((60, 597, 470, 636), fill=(196, 168, 122))
    text(d, (265, 478), "夏まつり", 82, "white")
    text(d, (265, 552), "8月16日 ・ 夜7時", 34, (255, 215, 90))
    d.rectangle((560, 60, 940, 330), fill=(252, 250, 240))
    text(d, (750, 116), "お知らせ", 48, (214, 40, 48))
    for k in range(4):
        d.rectangle((600, 170 + k * 34, 900 - (k % 3) * 50, 180 + k * 34), fill=(150, 150, 160))
    d.rectangle((620, 370, 900, 580), fill=(255, 236, 170))
    text(d, (760, 430), "ねこを", 42, (80, 50, 20))
    text(d, (760, 480), "さがしています", 34, (80, 50, 20))
    d.ellipse((728, 520, 792, 574), fill=(80, 50, 20))
    d.polygon(((732, 536), (736, 508), (756, 524)), fill=(80, 50, 20))
    d.polygon(((788, 536), (784, 508), (764, 524)), fill=(80, 50, 20))
    for x, y in ((265, 58), (750, 72), (760, 382)):
        d.ellipse((x - 9, y - 9, x + 9, y + 9), fill=(214, 40, 48))
    im.save(OUT / "sign_board.png")


def plate():
    im = Image.new("RGB", (512, 256), (248, 214, 40))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((8, 8, 504, 248), 18, outline=(20, 20, 20), width=6)
    text(d, (256, 60), "ひまわり 580", 50, (20, 20, 20))
    text(d, (256, 164), "・・ 48", 130, (20, 20, 20))
    im.save(OUT / "sign_plate.png")


for paint in (disc, timetable, machine, board, plate):
    paint()
