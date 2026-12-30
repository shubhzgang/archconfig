#!/usr/bin/env python3
"""Render kitty's background gradient from the Quickshell bar-section colors, and its text colors.

Reads bar_start/bar_end (written by quickshell/scripts/bar-colors.py) and writes a
small diagonal-gradient PNG that kitty stretches over the window, plus the conf line pointing at it.
The gradient is darker or lighter by Quickshell's theme mode (dark, normal, light); the palette's
colors keep their hues, and are made lighter or darker until they read well on it.
"""
import colorsys
import glob
import json
import os
import re
import time

import numpy as np
from PIL import Image

CACHE = os.path.expanduser("~/.cache/wal")
SIZE = 256
DARKEN = {"dark": 0.18, "normal": 0.55}  # kitty is mostly text: keep the gradient subtle


def rgb(hex_color):
    return tuple(int(hex_color[i:i + 2], 16) / 255 for i in (1, 3, 5))


def to_hex(color):
    return "#" + "".join(f"{round(c * 255):02X}" for c in color)


def luminance(color):
    r, g, b = (c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in color)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a, b):
    a, b = luminance(a), luminance(b)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)


def readable(hex_color, backgrounds, target, step):
    """The color, its lightness moved by `step` until its contrast on every background is `target`."""
    h, l, s = colorsys.rgb_to_hls(*rgb(hex_color))
    while 0 < l < 1 and min(contrast(colorsys.hls_to_rgb(h, l, s), b) for b in backgrounds) < target:
        l = min(1, max(0, l + step))
    return to_hex(colorsys.hls_to_rgb(h, l, s))


def pale(color):   # a gradient end in the light mode
    h, _, s = colorsys.rgb_to_hls(*color)
    return colorsys.hls_to_rgb(h, 0.91, min(s, 0.55))


# a black palette (OLED or matte black, wal/swatch_scheme.py): no gradient, just its own background.
# The shell's OLED or matte black (picked in the wallpaper picker, quickshell/Theme.qml) is one too.
try:
    shell = open(os.path.expanduser("~/.cache/quickshell-shell-colors")).read().strip()
except OSError:
    shell = ""
scheme = json.load(open(f"{CACHE}/colors.json"))
bg = {"oled": "#000000", "matte": "#111113"}.get(shell) or scheme["special"]["background"]
_, light, sat = colorsys.rgb_to_hls(*rgb(bg))
if light < 0.15 and sat < 0.1:
    with open(f"{CACHE}/kitty-gradient.conf", "w") as f:
        # (kitty.conf sets a black background for the gradient after the theme; this comes later)
        f.write(f"background_image none\nbackground {bg}\n")
    raise SystemExit

try:
    mode = open(os.path.expanduser("~/.cache/quickshell-theme-mode")).read().strip()
except OSError:
    mode = ""
if mode not in ("dark", "light"):
    mode = "normal"

css = open(f"{CACHE}/colors-waybar-bar.css").read()
start, end = (rgb(re.search(rf"bar_{n} (#\w{{6}})", css).group(1)) for n in ("start", "end"))
if mode == "light":
    start, end = pale(start), pale(end)
else:
    start, end = (tuple(c * DARKEN[mode] for c in color) for color in (start, end))
middle = tuple((a + b) / 2 for a, b in zip(start, end))

palette = scheme["colors"]
# contrast to reach: the main colors, then the bright ones (further from the background when it is dark)
if mode == "light":
    # as in the usual light themes, the "whites" are greys (from color8) that still read on the pale background
    targets = {**dict.fromkeys(range(1, 7), 5.5), **dict.fromkeys(range(9, 15), 4.5), 0: 12, 7: 5.5, 8: 4.5, 15: 7}
    palette = {**palette, "color7": palette["color8"], "color15": palette["color8"]}
    text, step = palette["color0"], -0.01
else:
    targets = {**dict.fromkeys(range(1, 7), 4.5), **dict.fromkeys(range(9, 15), 6.5), 7: 9, 8: 3.5, 15: 10}
    text, step = palette["color7"], 0.01
text = readable(text, (start, middle, end), 12 if mode == "light" else 9, step)
colors = {"foreground": text, "cursor": text, "background": to_hex(middle)}
for n, target in targets.items():
    colors[f"color{n}"] = readable(palette[f"color{n}"], (start, middle, end), target, step)

t = (np.add.outer(np.arange(SIZE), np.arange(SIZE)) / (2 * (SIZE - 1)))[..., None]  # 0 top-left .. 1 bottom-right
img = ((np.array(start) * (1 - t) + np.array(end) * t) * 255).round().astype("uint8")
# kitty caches background images by path, so write a fresh file name every time and
# point kitty at it through an included conf; then a config reload picks up changes.
for old in glob.glob(f"{CACHE}/kitty-gradient-*.png"):
    os.remove(old)
path = f"{CACHE}/kitty-gradient-{time.time_ns()}.png"
Image.fromarray(img, "RGB").save(path)
with open(f"{CACHE}/kitty-gradient.conf", "w") as f:
    # (these come after the theme's own colors in kitty.conf)
    f.write(f"background_image {path}\n" + "".join(f"{k} {v}\n" for k, v in colors.items()))
