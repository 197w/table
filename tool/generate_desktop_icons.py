"""Tworzy ikony programów na komputery z logo w design/logo.

- Panel restauracji (niebieskie table-b-1024px.png): ikona na Windows. Ikony na macOS dalej robi
  `dart run flutter_launcher_icons` w apps/panel.
- TableDev (pomarańczowe tabledev-1024px.png): ikony na Windows i macOS.

Małe rozmiary są rysowane od nowa równo do pikseli (23.12.2026, zgłoszenie użytkownika: „prawa stópka od stolika jest
grubsza niż lewa”). Windows sam zmniejszał ikonę 256 px i przy 32 px lewa noga miała 1 piksel, a prawa 2.

Uruchomienie: python tool/generate_desktop_icons.py
"""

from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageOps

ROOT = Path(__file__).resolve().parent.parent
LOGO = ROOT / "design" / "logo"
APPS = ROOT / "apps"
ICO = Path("windows") / "runner" / "resources" / "app_icon.ico"
APPICONSET = Path("macos") / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"

# Rozmiary, których Windows używa przy skalowaniu ekranu od 100% do 400% (pasek zadań: 24, 30, 36, 48, 60, 72).
WINDOWS_SIZES = [16, 20, 24, 30, 32, 36, 40, 48, 60, 64, 72, 80, 96, 128, 256]
MACOS_SIZES = [16, 32, 64, 128, 256, 512, 1024]

# Znak w pikselach logo (4267 × 4267): lewa krawędź blatu i lewej nogi, góra blatu, dół nóg, grubość, promień dołu nogi.
LOGO_SIZE = 4267
TOP_LEFT, LEG_LEFT, TOP, BOTTOM, THICKNESS, LEG_RADIUS = 728, 1049, 1568, 3115, 217, 95

# Od tego rozmiaru zmniejszone logo jest ostre samo z siebie.
FULL_ART = 1024
SMOOTH = 16


def artwork(name: str) -> Image.Image:
    art = Image.open(LOGO / name).convert("RGBA")
    # Eksport z Illustratora ma na brzegu półprzezroczysty rząd pikseli: zostaje samo pełne tło.
    full = art.getchannel("A").point(lambda a: 255 if a == 255 else 0).getbbox()
    return art.crop(full).convert("RGB")


def icon(art: Image.Image, size: int) -> Image.Image:
    if size >= FULL_ART:
        return art.resize((size, size), Image.LANCZOS)

    def px(value: int) -> int:
        return max(1, round(value * size / LOGO_SIZE))

    # Pełne piksele, a prawa strona to odbicie lewej, więc obie nogi mają zawsze tę samą grubość.
    thick, left, leg, top, bottom = px(THICKNESS), px(TOP_LEFT), px(LEG_LEFT), px(TOP), px(BOTTOM)
    # Przy jednym pikselu zaokrąglenie tylko rozmywałoby końce.
    rounding = 0 if thick == 1 else SMOOTH
    mark = Image.new("L", (size * SMOOTH, size * SMOOTH))
    draw = ImageDraw.Draw(mark)

    def bar(x0: int, y0: int, x1: int, y1: int, radius: float, corners: tuple[bool, bool, bool, bool]) -> None:
        box = (x0 * SMOOTH, y0 * SMOOTH, x1 * SMOOTH - 1, y1 * SMOOTH - 1)
        draw.rounded_rectangle(box, radius * rounding, fill=255, corners=corners)

    bar(left, top, size - left, top + thick, thick / 2, (True, True, True, True))
    for x in (leg, size - leg - thick):
        bar(x, top, x + thick, bottom, thick * LEG_RADIUS / THICKNESS, (False, False, True, True))

    # Zaokrąglenia Pillow nie są idealnie symetryczne, więc strony składają się ze swoim odbiciem.
    mark = mark.resize((size, size), Image.BOX)
    mark = ImageChops.lighter(mark, ImageOps.mirror(mark))

    # Tło: kolor każdego wiersza z lewego brzegu logo, gdzie nie ma znaku.
    background = art.crop((0, 0, 1, art.height)).resize((1, size), Image.BOX).resize((size, size), Image.NEAREST)
    background.paste((255, 255, 255), mask=mark)
    return background


def save_windows(art: Image.Image, app: str) -> None:
    icons = [icon(art, size).convert("RGBA") for size in WINDOWS_SIZES]
    icons[-1].save(
        APPS / app / ICO,
        sizes=[(size, size) for size in WINDOWS_SIZES],
        append_images=icons[:-1],
        bitmap_format="bmp",
    )


def save_macos(art: Image.Image, app: str) -> None:
    for size in MACOS_SIZES:
        icon(art, size).save(APPS / app / APPICONSET / f"app_icon_{size}.png", optimize=True)


def main() -> None:
    save_windows(artwork("table-b-1024px.png"), "panel")
    dev = artwork("tabledev-1024px.png")
    save_windows(dev, "dev")
    save_macos(dev, "dev")


if __name__ == "__main__":
    main()
