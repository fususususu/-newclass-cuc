"""Generate Android launcher images from assets/icon.png with Pillow."""

from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / 'assets'
RES = ROOT / 'android/app/src/main/res'


def save(image, size, path):
    image.resize((size, size), Image.Resampling.LANCZOS).save(path, optimize=True)


def main():
    with Image.open(ASSETS / 'icon.png') as source:
        icon = source.convert('RGB')
    if icon.width != icon.height:
        raise ValueError('Expected a square launcher image')

    # Keep the drawing intact. Fade only the cream border into the solid
    # ic_launcher_background so the square edge never shows during motion.
    art = icon.convert('RGBA')
    mask = Image.radial_gradient('L').point(lambda r: (245 - r) * 255 / 35)
    art.putalpha(mask.resize(icon.size, Image.Resampling.BILINEAR))
    # Android displays the center 72 dp of the 108 dp foreground layer.
    edge = round(icon.width / 4)
    layer = Image.new('RGBA', (icon.width + 2 * edge,) * 2)
    layer.paste(art, (edge, edge))
    save(layer, 1024, ASSETS / 'icon_foreground.png')
    for density, scale in [('mdpi', 1), ('hdpi', 1.5), ('xhdpi', 2), ('xxhdpi', 3), ('xxxhdpi', 4)]:
        folder = RES / f'mipmap-{density}'
        save(icon, int(48 * scale), folder / 'ic_launcher.png')
        save(layer, int(108 * scale), folder / 'ic_launcher_foreground.png')


if __name__ == '__main__':
    main()
