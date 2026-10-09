"""Generate the iPad's exact zh-Hant species list from the tracked CSV."""

from __future__ import annotations

import argparse
import csv
from pathlib import Path
import unicodedata


def export(source: Path, destination: Path) -> int:
    with source.open(encoding="utf-8", newline="") as handle:
        names = {
            unicodedata.normalize("NFC", row["name"]).strip()
            for row in csv.DictReader(handle)
            if row["local_language_id"] == "4" and row["name"].strip()
        }
    if len(names) < 1000:
        raise ValueError(f"only {len(names)} Traditional Chinese names")
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text("\n".join(sorted(names)) + "\n", encoding="utf-8")
    return len(names)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    print(f"Exported {export(args.source, args.destination)} zh-Hant species")


if __name__ == "__main__":
    main()
