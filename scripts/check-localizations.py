"""Validate the app, permission and Siri phrase catalogs. Run with Python 3."""

import json
import re
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FILES = [
    "Localization/Localizable.xcstrings",
    "Localization/InfoPlist.xcstrings",
    "SharedApp/AppShortcuts.xcstrings",
]
TOKEN = re.compile(r"\$\{[^}]+\}|%(?:\d+\$)?(?:lld|d|@|%)")


def check():
    catalogs = {name: json.loads((ROOT / name).read_text()) for name in FILES}
    languages = {"en", "zh-Hans"}
    for catalog in catalogs.values():
        for entry in catalog["strings"].values():
            languages.update(entry["localizations"])

    errors = []
    for name, catalog in catalogs.items():
        source = catalog["sourceLanguage"]
        entries = catalog["strings"]
        for key, entry in entries.items():
            translations = entry["localizations"]
            reference = translations[source]["stringUnit"]["value"]
            tokens = Counter(TOKEN.findall(reference))
            for lang in sorted(languages):
                unit = translations.get(lang, {}).get("stringUnit", {})
                value = unit.get("value", "")
                if unit.get("state") != "translated" or not value.strip():
                    errors.append(f"{name} [{lang}] missing translation for {key!r}")
                elif Counter(TOKEN.findall(value)) != tokens:
                    errors.append(f"{name} [{lang}] check placeholders for {key!r}")
        print(name, len(entries), "entries", ", ".join(sorted(languages)))
    if errors:
        raise SystemExit("\n".join(errors))


if __name__ == "__main__":
    check()
