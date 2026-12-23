"""Tworzy ikony TableDev z logo w design/logo/tabledev-1024px.png (pomarańczowe, 23.12.2026).

Wynik:
- apps/dev/windows/runner/resources/app_icon.ico: program, pasek zadań, skróty i instalator,
- apps/dev/macos/Runner/Assets.xcassets/AppIcon.appiconset: ikony na macOS (pełny kwadrat jak w panelu).

Uruchomienie: python tool/generate_dev_icons.py
"""

from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "design" / "logo" / "tabledev-1024px.png"
WINDOWS = ROOT / "apps" / "dev" / "windows" / "runner" / "resources" / "app_icon.ico"
MACOS = ROOT / "apps" / "dev" / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"

# Rozmiary, których Windows używa przy skalowaniu ekranu od 100% do 400%: bez nich zmniejsza dużą ikonę i ją rozmywa.
WINDOWS_SIZES = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]
MACOS_SIZES = [16, 32, 64, 128, 256, 512, 1024]


def main() -> None:
    art = Image.open(SOURCE).convert("RGBA")
    # Eksport z Illustratora ma na brzegu półprzezroczysty rząd pikseli: zostaje samo pełne tło.
    full = art.getchannel("A").point(lambda a: 255 if a == 255 else 0).getbbox()
    art = art.crop(full).convert("RGB")

    icons = {size: art.resize((size, size), Image.LANCZOS) for size in {*WINDOWS_SIZES, *MACOS_SIZES}}
    for size in MACOS_SIZES:
        icons[size].save(MACOS / f"app_icon_{size}.png", optimize=True)
    windows = [icons[size].convert("RGBA") for size in WINDOWS_SIZES]
    windows[-1].save(
        WINDOWS,
        sizes=[(size, size) for size in WINDOWS_SIZES],
        append_images=windows[:-1],
        bitmap_format="bmp",
    )


if __name__ == "__main__":
    main()
