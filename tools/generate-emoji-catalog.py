#!/usr/bin/env python3
"""Generate Resources/EmojiCatalog.txt from Unicode 15.1's emoji-test.txt.

Usage: tools/generate-emoji-catalog.py /path/to/emoji-test.txt
Source: https://www.unicode.org/Public/emoji/15.1/emoji-test.txt
"""
import sys
from pathlib import Path

source = Path(sys.argv[1]).read_text(encoding="utf-8")
assert "# Version: 15.1\n" in source

groups = {}
for line in source.splitlines():
    if line.startswith("# group: "):
        group = line.removeprefix("# group: ")
        groups[group] = []
    elif not line.startswith("#") and ";" in line:
        points, rest = line.split(";", 1)
        if rest.partition("#")[0].strip() == "fully-qualified":
            groups[group].append("".join(chr(int(code, 16)) for code in points.split()))

rows = ["# Unicode Emoji 15.1 — © 2023 Unicode, Inc.; see Licenses/Unicode.txt"]
for group, label in zip(
    ("Smileys & Emotion", "People & Body", "Animals & Nature", "Food & Drink", "Travel & Places", "Activities", "Objects", "Symbols", "Flags"),
    ("表情", "人物", "动物", "美食", "出行", "活动", "物件", "符号", "旗帜"),
    strict=True,
):
    rows.append(f"{label}\t{' '.join(groups[group])}")

emoji = [value for group in groups.values() for value in group]
assert len(emoji) == len(set(emoji)) == 3773
path = Path(__file__).resolve().parents[1] / "Resources" / "EmojiCatalog.txt"
path.write_text("\n".join(rows) + "\n", encoding="utf-8")
