"""Writes assets/google_fonts.json from the Google Fonts catalog.

Each entry has the family name, the scripts it covers (Google Fonts subset
names) and the bytes the app downloads for it: the TrueType files of weights
400 and 700, or of its default weight when it lacks them.

Families the stylesheet API serves no TrueType files for are left out.

Run: python tool/google_fonts_table.py
"""

import json
import re
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

METADATA = "https://fonts.google.com/metadata/fonts"
CSS = "https://fonts.googleapis.com/css2?family="
AGENT = {"User-Agent": "Thoth"}
WEIGHTS = (400, 700)


def css(spec):
    request = urllib.request.Request(CSS + spec, headers=AGENT)
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.read().decode()


def download_bytes(family):
    name = urllib.parse.quote(family).replace("%20", "+")
    try:
        text = css(f"{name}:wght@{';'.join(map(str, WEIGHTS))}")
    except urllib.error.HTTPError as e:
        if e.code != 400:
            raise
        text = css(name)
    urls = re.findall(r"url\(([^)]+)\) format\('truetype'\)", text)
    total = 0
    for url in urls:
        request = urllib.request.Request(url, headers=AGENT, method="HEAD")
        with urllib.request.urlopen(request, timeout=60) as response:
            total += int(response.headers["Content-Length"])
    return total


def entry(family):
    try:
        size = download_bytes(family["family"])
    except urllib.error.HTTPError:
        return None
    if not size:
        return None
    return {
        "family": family["family"],
        "scripts": [s for s in family["subsets"] if s != "menu"],
        "bytes": size,
    }


def main():
    with urllib.request.urlopen(METADATA, timeout=60) as response:
        families = json.load(response)["familyMetadataList"]
    with ThreadPoolExecutor(16) as pool:
        entries = list(pool.map(entry, families))
    table = [e for e in entries if e]
    skipped = [f["family"] for f, e in zip(families, entries) if not e]
    table.sort(key=lambda e: e["family"])
    out = Path(__file__).resolve().parent.parent / "assets" / "google_fonts.json"
    out.write_text(
        json.dumps(table, ensure_ascii=False, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(f"{len(table)} families written to {out}")
    if skipped:
        print(f"Left out, with no TrueType files: {', '.join(skipped)}")


if __name__ == "__main__":
    main()
