"""Builds the app icon (light, dark, tinted) and the launch logo from SillyTavern's logo.

Renders public/img/logo.svg with headless Microsoft Edge (Windows) and composes
the PNGs with Pillow into ios/App/Resources/Assets.xcassets.

    py ios/Tools/icon/make_icon.py
"""
import os
import re
import subprocess
import tempfile
import time
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

REPO = Path(__file__).resolve().parents[3]
SVG = REPO / 'public' / 'img' / 'logo.svg'
ASSETS = REPO / 'ios' / 'App' / 'Resources' / 'Assets.xcassets'
EDGE = Path(r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe')
SIZE = 2048

# Logo colours per variant: (circuits and brain, letters).
VARIANTS = {
    'red': ('#b3201f', '#ffffff'),   # light icon, launch screen, empty library
    'dark': ('#e04545', '#ffffff'),  # dark icon
    'gray': ('#bdbdbd', '#ffffff'),  # tinted icon: iOS colours it by luminance
}


def render(work: Path, name: str, colors: tuple[str, str]) -> Image.Image:
    svg = SVG.read_text(encoding='utf-8')
    svg = svg[svg.index('<svg'):]
    svg = svg.replace('fill="#a11b1b"', f'fill="{colors[0]}"').replace('fill="#fff"', f'fill="{colors[1]}"')
    svg = re.sub(r'width="[^"]+" height="[^"]+"', 'width="100%" height="100%"', svg, count=1)
    html = work / f'{name}.html'
    html.write_text(
        '<!doctype html><html><head><style>html,body{margin:0;background:transparent;'
        f'width:{SIZE}px;height:{SIZE}px;overflow:hidden}}svg{{display:block;width:{SIZE}px;height:{SIZE}px}}'
        f'</style></head><body>{svg}</body></html>',
        encoding='utf-8',
    )
    png = work / f'{name}.png'
    subprocess.run([
        str(EDGE), '--headless=new', '--disable-gpu', '--hide-scrollbars',
        '--default-background-color=00000000', f'--window-size={SIZE},{SIZE}',
        f'--user-data-dir={work / ("profile-" + name)}', f'--screenshot={png}', html.as_uri(),
    ], check=False, capture_output=True)
    for _ in range(50):
        if png.exists():
            break
        time.sleep(0.2)
    image = Image.open(png).convert('RGBA')
    return image.crop(image.getbbox())


def gradient(top, bottom, size=1024) -> Image.Image:
    column = Image.new('RGB', (1, size))
    for y in range(size):
        t = y / (size - 1)
        column.putpixel((0, y), tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    return column.resize((size, size))


def icon(background: Image.Image, art: Image.Image, glow=None, width=0.78) -> Image.Image:
    size = background.size[0]
    base = background.convert('RGBA')
    if glow:
        layer = Image.new('RGBA', base.size, (0, 0, 0, 0))
        r = int(size * 0.30)
        ImageDraw.Draw(layer).ellipse((size // 2 - r, size // 2 - r, size // 2 + r, size // 2 + r), fill=glow + (70,))
        base = Image.alpha_composite(base, layer.filter(ImageFilter.GaussianBlur(size * 0.12)))
    w = int(size * width)
    h = round(art.height * w / art.width)
    base.alpha_composite(art.resize((w, h), Image.LANCZOS), ((size - w) // 2, (size - h) // 2))
    return base.convert('RGB')


def main():
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        art = {name: render(work, name, colors) for name, colors in VARIANTS.items()}
    icons = ASSETS / 'AppIcon.appiconset'
    icon(gradient((0x3c, 0x3c, 0x3f), (0x22, 0x22, 0x24)), art['red'], glow=(0xb3, 0x20, 0x1f)).save(icons / 'AppIcon.png')
    icon(gradient((0x16, 0x16, 0x17), (0x07, 0x07, 0x08)), art['dark'], glow=(0xe0, 0x45, 0x45)).save(icons / 'AppIcon-Dark.png')
    icon(Image.new('RGB', (1024, 1024)), art['gray']).save(icons / 'AppIcon-Tinted.png')
    logo = ASSETS / 'Logo.imageset'
    for scale, width in ((2, 400), (3, 600)):
        height = round(art['red'].height * width / art['red'].width)
        art['red'].resize((width, height), Image.LANCZOS).save(logo / f'Logo@{scale}x.png')
    print('Icon written to', os.path.relpath(ASSETS, REPO))


if __name__ == '__main__':
    main()
