"""Tworzy ikony ekranu samochodu (Android Auto) z ikon Phosphor aplikacji.

Źródło: packages/table_core/assets/icons (SVG 256 × 256, w wierszach wersja duotone, na przyciskach zwykła).
Wynik: packages/table_car/android/src/main/res/drawable/table_car_<nazwa>.xml (białe, kolor nadaje kod).

Uruchomienie: python tool/generate_car_icons.py
"""

from pathlib import Path
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parent.parent
ICONS = ROOT / "packages" / "table_core" / "assets" / "icons"
OUT = ROOT / "packages" / "table_car" / "android" / "src" / "main" / "res" / "drawable"

# Nazwa ikony w wierszu ekranu (CarGlyph w table_car.dart) → plik Phosphor.
ROWS = {
    "address": "map-pin",
    "cooking": "cooking-pot",
    "pickup": "shopping-bag",
    "moped": "moped",
    "restaurant": "storefront",
    "cash": "money",
    "card": "credit-card",
    "paid": "check-circle",
    "customer": "user-circle",
    "shift": "qr-code",
}
ACTIONS = {"navigate": "navigation-arrow", "call": "phone"}


def drawable(svg: Path) -> str:
    paths = []
    for path in ElementTree.parse(svg).iter("{http://www.w3.org/2000/svg}path"):
        alpha = path.get("opacity")
        paths.append(
            "    <path\n"
            '        android:fillColor="#FFFFFFFF"\n'
            + (f'        android:fillAlpha="{float(alpha)}"\n' if alpha else "")
            + f'        android:pathData="{path.get("d")}" />\n'
        )
    return (
        "<!-- Z tool/generate_car_icons.py, nie zmieniać ręcznie. -->\n"
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
        '    android:width="48dp"\n'
        '    android:height="48dp"\n'
        '    android:viewportWidth="256"\n'
        '    android:viewportHeight="256">\n' + "".join(paths) + "</vector>\n"
    )


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    files = {name: ICONS / "duotone" / f"{icon}.svg" for name, icon in ROWS.items()}
    files |= {name: ICONS / f"{icon}.svg" for name, icon in ACTIONS.items()}
    for name, svg in files.items():
        (OUT / f"table_car_{name}.xml").write_text(drawable(svg), encoding="utf-8", newline="\n")
    print(f"{len(files)} ikon w {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
