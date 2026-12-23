#!/usr/bin/env python3
"""Генерирует standalone/qml/PlayerView.qml из Plasma-версии с заменой
Plasma/Kirigami-зависимостей на кроссплатформенные мосты (Ym / YmIcon / backend)."""
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "contents", "ui", "PlayerView.qml")
DST = os.path.join(ROOT, "standalone", "qml", "PlayerView.qml")

REPLACEMENTS = [
    ("import org.kde.plasma.plasmoid\n", ""),
    ("import org.kde.kirigami as Kirigami\n", ""),
    ('fullRep.rootItem.Plasmoid.internalAction("configure").trigger()', "fullRep.rootItem.openSettings()"),
    ("Plasmoid.configuration.", "ym.config."),
    ("Kirigami.Units.gridUnit", "ym.gridUnit"),
    ("Kirigami.Icon", "YmIcon"),
    ("Kirigami.Theme.defaultFont.family", "ym.fontFamily"),
    ("Kirigami.Theme.defaultFont.pixelSize", "ym.fontPx"),
    ("Kirigami.Theme.alternateBackgroundColor", "ym.alternateBackgroundColor"),
    ("Kirigami.Theme.backgroundColor", "ym.backgroundColor"),
    ("Kirigami.Theme.highlightColor", "ym.highlightColor"),
    ("Kirigami.Theme.highlightedTextColor", "ym.highlightedTextColor"),
    ("Kirigami.Theme.textColor", "ym.textColor"),
]


def main():
    text = open(SRC, encoding="utf-8").read()
    for old, new in REPLACEMENTS:
        text = text.replace(old, new)
    if "Kirigami" in text or "Plasmoid" in text:
        raise SystemExit("Не все Plasma/Kirigami-зависимости заменены")
    header = "// ВНИМАНИЕ: файл сгенерирован standalone/sync_qml.py из contents/ui/PlayerView.qml\n"
    # вставляем после импортов
    lines = text.splitlines(True)
    insert_at = 0
    for i, line in enumerate(lines):
        if line.startswith("import ") or line.startswith("Item {"):
            if line.startswith("Item {"):
                insert_at = i
                break
    lines.insert(insert_at, header)
    os.makedirs(os.path.dirname(DST), exist_ok=True)
    open(DST, "w", encoding="utf-8").write("".join(lines))
    print(DST)


if __name__ == "__main__":
    main()
