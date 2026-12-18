"""Render the Cloud Lamp app icon (1024x1024 RGB, no alpha, as App Store Connect requires).

Run from the repo root:
    uv run --no-project -q --with pillow python ios/design/make_app_icon.py
"""

from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

SIZE = 1024
SS = 4  # supersampling factor for smooth edges
OUT = Path(__file__).resolve().parents[1] / "CloudLamp/Assets.xcassets/AppIcon.appiconset/AppIcon.png"

SKY_TOP = (58, 44, 120)
SKY_BOTTOM = (18, 16, 48)
GLOW = (255, 150, 80)
CLOUD_TOP = (255, 246, 232)
CLOUD_BOTTOM = (255, 196, 140)

# Cloud silhouette: circles (cx, cy, r) on a flat base, in 1024 px coordinates.
LOBES = [
    (330, 600, 135),
    (455, 470, 175),
    (628, 500, 150),
    (735, 615, 120),
]
BASE = (330, 600, 735, 735)  # flat base between the outer lobes: left, top, right, bottom


def vertical_gradient(size: int, top: tuple, bottom: tuple) -> Image.Image:
    column = Image.new("RGB", (1, size))
    for y in range(size):
        t = y / (size - 1)
        column.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return column.resize((size, size))


def cloud_mask(scale: int) -> Image.Image:
    mask = Image.new("L", (SIZE * scale, SIZE * scale), 0)
    draw = ImageDraw.Draw(mask)
    for cx, cy, r in LOBES:
        draw.ellipse([(cx - r) * scale, (cy - r) * scale, (cx + r) * scale, (cy + r) * scale], fill=255)
    left, top, right, bottom = BASE
    draw.rectangle([left * scale, top * scale, right * scale, bottom * scale], fill=255)
    return mask


def main() -> None:
    icon = vertical_gradient(SIZE, SKY_TOP, SKY_BOTTOM)

    mask = cloud_mask(SS).resize((SIZE, SIZE), Image.LANCZOS)

    # Warm halo behind the cloud, as if the lamp lights up the room.
    halo = mask.filter(ImageFilter.GaussianBlur(110)).point(lambda v: min(255, int(v * 1.5)))
    icon = Image.composite(Image.new("RGB", icon.size, GLOW), icon, halo.point(lambda v: v * 3 // 5))

    # Cloud body: cream on top, warmer towards the bottom where the LEDs sit.
    body = vertical_gradient(SIZE, CLOUD_TOP, CLOUD_BOTTOM)
    shade = ImageChops.multiply(mask, mask.filter(ImageFilter.GaussianBlur(40)))
    body = Image.composite(body, Image.new("RGB", icon.size, CLOUD_BOTTOM), shade.point(lambda v: min(255, v + 120)))
    icon = Image.composite(body, icon, mask)

    icon.save(OUT, "PNG")
    print(f"wrote {OUT.relative_to(Path.cwd()) if OUT.is_relative_to(Path.cwd()) else OUT}")


if __name__ == "__main__":
    main()
