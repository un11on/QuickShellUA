#!/usr/bin/env python3
"""Verify QuickShellUA dictionaries have identical key trees and valid values.

Also audits literal I18n.t()/I18n.plural() keys in QML/JS sources so a typo or
removed key cannot silently fall back to a humanized key at runtime.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TR_DIR = ROOT / "components" / "translations"
PLURAL_KEYS = {"one", "few", "many", "other", "zero"}


def load_dict(path: Path) -> dict:
    text = path.read_text(encoding="utf-8")
    text = re.sub(r"^\.pragma library\s*$", "", text, count=1, flags=re.M)
    text = re.sub(r"^//.*$", "", text, flags=re.M)
    marker = text.index("var dict")
    json_text = text[text.index("{", marker):]
    return json.loads(json_text)


def flatten(node, prefix="", out=None):
    if out is None:
        out = {}
    if isinstance(node, dict) and not (prefix and set(node.keys()).issubset(PLURAL_KEYS)):
        for key, value in node.items():
            flatten(value, f"{prefix}.{key}" if prefix else key, out)
    else:
        out[prefix] = node
    return out

def check_plural_shape(path: str, value, lang: str, errors: list):
    if not isinstance(value, dict):
        return
    if not all(isinstance(v, str) and v.strip() for v in value.values()):
        errors.append(f"{path} has an empty/non-string plural form")
    if "other" not in value:
        errors.append(f"{path} is missing plural form 'other'")
    if lang == "uk" and not {"one", "few", "many"}.issubset(value.keys()):
        errors.append(f"{path} is missing Ukrainian plural forms one/few/many")


def main() -> int:
    errors = []
    uk = load_dict(TR_DIR / "uk.js")
    en = load_dict(TR_DIR / "en.js")
    flat_uk = flatten(uk)
    flat_en = flatten(en)
    missing_en = sorted(set(flat_uk) - set(flat_en))
    missing_uk = sorted(set(flat_en) - set(flat_uk))
    if missing_en:
        errors.append(f"keys only in uk.js: {missing_en[:10]}")
    if missing_uk:
        errors.append(f"keys only in en.js: {missing_uk[:10]}")

    for lang, flat in (("uk", flat_uk), ("en", flat_en)):
        for key, value in flat.items():
            if isinstance(value, str):
                if value == "":
                    errors.append(f"{lang}:{key} is empty")
            elif isinstance(value, dict):
                check_plural_shape(f"{lang}:{key}", value, lang, errors)
                if not all(isinstance(v, str) and v.strip() for v in value.values()):
                    errors.append(f"{lang}:{key} has an empty value")
            else:
                errors.append(f"{lang}:{key} has invalid value type")

    # Literal key audit.
    literal_pattern = re.compile(r'I18n(?:Core)?\.(?:t|plural)\(\s*"([^"]+)"')
    missing_keys = set()
    for path in sorted((ROOT / "components").rglob("*")):
        if path.suffix not in (".qml", ".js"):
            continue
        if "backups" in path.parts or "translations" in path.parts:
            continue
        text = path.read_text(encoding="utf-8", errors="ignore")
        for match in literal_pattern.finditer(text):
            key = match.group(1)
            if key not in flat_uk:
                missing_keys.add((str(path.relative_to(ROOT)), key))
    if missing_keys:
        errors.append(f"missing literal translation keys: {sorted(missing_keys)[:10]}")

    if errors:
        for item in errors:
            print("ERROR:", item)
        return 1
    print(f"OK: {len(flat_uk)} keys, parity uk/en, no empty values, no missing literal keys")
    return 0


if __name__ == "__main__":
    sys.exit(main())
