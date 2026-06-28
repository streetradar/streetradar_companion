from PIL import Image, ImageDraw
import math

SIZE = 1024
BG = "#1976D2"
FG = "#FFFFFF"
MARGIN = SIZE * 0.22
CENTER = SIZE // 2
R_MAX = int(SIZE * 0.34)

img = Image.new("RGB", (SIZE, SIZE), BG)
fg = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
d = ImageDraw.Draw(img)
fd = ImageDraw.Draw(fg)


def radar_concentric(draw, cx, cy, r, fill, width=6):
    for i in range(3):
        ri = r - i * (r // 4)
        draw.arc(
            [cx - ri, cy - ri, cx + ri, cy + ri],
            -45, 180, fill=fill, width=width,
        )


def radar_sweep(draw, cx, cy, r, fill, width=4):
    for angle in range(0, 130, 40):
        rad = math.radians(angle - 45)
        x = cx + int(r * math.cos(rad))
        y = cy + int(r * math.sin(rad))
        draw.line([cx, cy, x, y], fill=fill, width=width)


def dot(draw, cx, cy, r, fill):
    draw.ellipse(
        [cx - r, cy - r, cx + r, cy + r], fill=fill,
    )


cx, cy = CENTER, CENTER
r = R_MAX

radar_concentric(d, cx, cy, r, FG, 14)
radar_sweep(d, cx, cy, r, FG, 8)
dot(d, cx, cy, 22, FG)

radar_concentric(fd, cx, cy, r, (255, 255, 255, 255), 14)
radar_sweep(fd, cx, cy, r, (255, 255, 255, 255), 8)
dot(fd, cx, cy, 22, (255, 255, 255, 255))

img.save("assets/icon/icon.png")
fg.save("assets/icon/adaptive_foreground.png")

print("Icons generated: assets/icon/icon.png, assets/icon/adaptive_foreground.png")
