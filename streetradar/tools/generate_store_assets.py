from PIL import Image, ImageDraw, ImageFont
import math

W, H = 1024, 500
BG = "#1976D2"
FG = "#FFFFFF"
ICON_SIZE = 120
CX, CY_ICON = W // 2, H // 2 - 20

img = Image.new("RGB", (W, H), BG)
d = ImageDraw.Draw(img)


def radar_symbol(draw, cx, cy, r, fill, width=4):
    for i in range(3):
        ri = r - i * (r // 4)
        draw.arc(
            [cx - ri, cy - ri, cx + ri, cy + ri],
            -45, 180, fill=fill, width=width,
        )
    for angle in range(0, 130, 40):
        rad = math.radians(angle - 45)
        x = cx + int(r * math.cos(rad))
        y = cy + int(r * math.sin(rad))
        draw.line([cx, cy, x, y], fill=fill, width=width)
    draw.ellipse([cx - 8, cy - 8, cx + 8, cy + 8], fill=fill)


radar_symbol(d, CX, CY_ICON, ICON_SIZE, FG, 5)

# Wordmark
try:
    font_large = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 48)
    font_small = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 20)
except OSError:
    font_large = ImageFont.load_default()
    font_small = ImageFont.load_default()

bbox = d.textbbox((0, 0), "StreetRadar", font=font_large)
tw = bbox[2] - bbox[0]
th = bbox[3] - bbox[1]
tx = (W - tw) // 2
ty = CY_ICON + ICON_SIZE + 30
d.text((tx, ty), "StreetRadar", fill=FG, font=font_large)

tag = "Car Rear-Proximity Radar Companion"
bbox2 = d.textbbox((0, 0), tag, font=font_small)
tw2 = bbox2[2] - bbox2[0]
d.text(((W - tw2) // 2, ty + th + 8), tag, fill="#BBDEFB", font=font_small)

img.save("assets/store/feature_graphic.png")
print("Feature graphic generated: assets/store/feature_graphic.png")
