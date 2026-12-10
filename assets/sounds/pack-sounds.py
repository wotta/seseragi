#!/usr/bin/env python3
"""Packs the Sound Studio's recordings into the zip the app downloads on first use.

The recordings aren't in git: fetch-sounds.py makes them, this script zips them with
sounds.json and CREDITS.md, and the zip goes on a GitHub release of its own:

    assets/sounds/fetch-sounds.py
    assets/sounds/pack-sounds.py            writes sounds-v<N>.zip next to this script
    gh release create sounds-v<N> assets/sounds/sounds-v<N>.zip --latest=false \\
        --title "Sound Studio recordings v<N>" --notes "Downloaded by the app on first use."

then put the printed version, size and SHA-256 in SoundPack.swift. Bump the version whenever
the recordings change: the app keeps each version in its own folder and fetches a new one when
the number changes.

The zip is reproducible (sorted entries, fixed timestamps), so packing the same files twice gives
the same SHA-256.
"""

import hashlib
import json
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
VERSION = 1
FIXED_TIME = (2026, 1, 1, 0, 0, 0)


def main():
    manifest = json.loads((HERE / "sounds.json").read_text())
    files = sorted({entry["file"] for entry in manifest["sounds"]})
    missing = [file for file in files if not (HERE / file).exists()]
    if missing:
        sys.exit(f"{len(missing)} recordings are missing, run fetch-sounds.py first: {missing[0]}, ...")

    out = HERE / f"sounds-v{VERSION}.zip"
    with zipfile.ZipFile(out, "w") as archive:
        for name in ["CREDITS.md", "sounds.json", *files]:
            info = zipfile.ZipInfo(name, date_time=FIXED_TIME)
            info.external_attr = 0o644 << 16
            # AAC is already compressed; deflating it gains nothing.
            info.compress_type = zipfile.ZIP_STORED if name.endswith(".m4a") else zipfile.ZIP_DEFLATED
            archive.writestr(info, (HERE / name).read_bytes())

    data = out.read_bytes()
    print(out)
    print(f"version: {VERSION}")
    print(f"size:    {len(data)}")
    print(f"sha256:  {hashlib.sha256(data).hexdigest()}")


if __name__ == "__main__":
    main()
