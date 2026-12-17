"""Draws the app icon: an H keycap, flat, with yellow sparkles.

Run: uv run --no-project --with fonttools python tools/app/make_icon.py
Needs ImageMagick with an SVG renderer (rsvg-convert). Writes icon.png
for the app beside it, and dock.png, which Rive clips to the Dock's shape itself.
"""
import subprocess
from pathlib import Path

from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

HERE = Path(__file__).resolve().parent
INK, BLUE, DEEP, LIGHT, YELLOW = "#0A0E27", "#2A7DFF", "#0B4FC4", "#6FAAFF", "#FFD60A"


def letter(char, cx, cy, height):
    font = instantiateVariableFont(TTFont(HERE.parent.parent / "fonts/Baloo2.ttf"), {"wght": 800})
    glyphs = font.getGlyphSet()
    glyph = glyphs[font.getBestCmap()[ord(char)]]
    box = BoundsPen(glyphs)
    glyph.draw(box)
    x0, y0, x1, y1 = box.bounds
    k = height / (y1 - y0)
    pen = SVGPathPen(glyphs)
    glyph.draw(TransformPen(pen, (k, 0, 0, -k, cx - k * (x0 + x1) / 2, cy + k * (y0 + y1) / 2)))
    return pen.getCommands()


def sparkle(cx, cy, r, pinch=0.13):
    """Four points with sides curving in."""
    q = r * pinch
    return (f"M{cx} {cy - r}Q{cx + q} {cy - q} {cx + r} {cy}Q{cx + q} {cy + q} {cx} {cy + r}"
            f"Q{cx - q} {cy + q} {cx - r} {cy}Q{cx - q} {cy - q} {cx} {cy - r}Z")


def star(cx, cy, r, line):
    return (f'<path d="{sparkle(cx, cy, r)}" fill="{YELLOW}" stroke="{INK}" stroke-width="{line}" '
            f'stroke-linejoin="round" paint-order="stroke"/>'
            f'<path d="{sparkle(cx, cy, r * 0.42)}" fill="#FFF6C2"/>')


svg = f"""<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs>
  <radialGradient id="room" cx="0.5" cy="0.42" r="0.75">
    <stop offset="0" stop-color="#2C3F8F"/><stop offset="1" stop-color="{INK}"/>
  </radialGradient>
  <filter id="soft" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="12"/></filter>
  <clipPath id="tile"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath>
</defs>
<rect x="100" y="110" width="824" height="824" rx="185" fill="#000" opacity="0.35" filter="url(#soft)"/>
<g clip-path="url(#tile)">
  <rect x="100" y="100" width="824" height="824" fill="url(#room)"/>
</g>
<!-- The key: its side, its top, and a dish of light on the top. -->
<rect x="208" y="218" width="608" height="628" rx="136" fill="{INK}"/>
<rect x="222" y="232" width="580" height="600" rx="122" fill="{DEEP}"/>
<rect x="222" y="232" width="580" height="522" rx="122" fill="{BLUE}"/>
<rect x="262" y="262" width="500" height="446" rx="96" fill="{LIGHT}" opacity="0.38"/>
<path d="{letter('H', 512, 487, 300)}" fill="#FFFFFF"/>
{star(748, 280, 150, 30)}
{star(246, 700, 84, 24)}
{star(214, 300, 46, 18)}
</svg>"""

square = svg.replace('width="1024" height="1024" viewBox="0 0 1024 1024"', 'width="512" height="512" viewBox="100 100 824 824"')
square = square.replace('height="824" rx="185"/></clipPath>', 'height="824"/></clipPath>')
for name, drawing in (("icon", svg), ("dock", square)):
    subprocess.run(["rsvg-convert", "-o", str(HERE / f"{name}.png")], input=drawing.encode(), check=True)
