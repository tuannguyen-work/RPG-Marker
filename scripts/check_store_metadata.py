#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Checks fastlane/metadata against App Store Connect's limits before an upload.

Per locale: required files, length limits, keyword formatting, and keywords that repeat a word
of the name or subtitle (Apple indexes those already, so the repeat wastes keyword space).
Exits 1 on an error; repeated keywords are warnings.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent / "fastlane" / "metadata"
LIMITS = {"name": 30, "subtitle": 30, "keywords": 100, "promotional_text": 170,
          "description": 4000, "release_notes": 4000}
URLS = ["marketing_url", "privacy_url", "support_url"]

errors, warnings = [], []
locales = sorted(p for p in ROOT.iterdir() if p.is_dir() and p.name != "review_information")
for locale in locales:
    text = {}
    for field in [*LIMITS, *URLS]:
        path = locale / f"{field}.txt"
        if not path.is_file():
            errors.append(f"{locale.name}: {field}.txt is missing")
            continue
        text[field] = path.read_text(encoding="utf-8").strip()
        if not text[field]:
            errors.append(f"{locale.name}: {field}.txt is empty")
    for field, limit in LIMITS.items():
        # App Store Connect counts UTF-16 units; that equals code points except for emoji.
        length = len(text.get(field, "").encode("utf-16-le")) // 2
        if length > limit:
            errors.append(f"{locale.name}: {field} is {length} characters (limit {limit})")
    if not text.get("name", "RPG Marker").startswith("RPG Marker"):
        errors.append(f"{locale.name}: name doesn't start with RPG Marker")
    keywords = text.get("keywords", "")
    if re.search(r",\s|\s,|,,|^,|,$", keywords):
        errors.append(f"{locale.name}: keywords have a space next to a comma or an empty entry")
    shown = re.findall(r"\w+", (text.get("name", "") + " " + text.get("subtitle", "")).casefold())
    tokens = [t for k in keywords.casefold().split(",") for t in k.split()]
    repeated = sorted({t for t in tokens if t in shown})
    duplicates = sorted({t for t in tokens if tokens.count(t) > 1})
    if repeated:
        warnings.append(f"{locale.name}: keywords repeat the name or subtitle: {', '.join(repeated)}")
    if duplicates:
        warnings.append(f"{locale.name}: keywords listed twice: {', '.join(duplicates)}")
    if "-v" in sys.argv:
        print(f"{locale.name:8} {len(keywords):3}  {text.get('name', '')} | {text.get('subtitle', '')}")

for line in warnings:
    print("warning:", line)
for line in errors:
    print("error:", line)
print(f"{len(locales)} locales, {len(errors)} errors, {len(warnings)} warnings")
sys.exit(1 if errors else 0)
