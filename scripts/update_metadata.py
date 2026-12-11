#!/usr/bin/env python3
"""Keep the published file when the generated rule body is unchanged."""

import argparse
from pathlib import Path

LAST_UPDATE = b"# Last Update: "
TOTAL_RULES = b"# Total Rules: "


def update_metadata(staged_file: Path, published_file: Path, timestamp: bytes) -> None:
    body = staged_file.read_bytes().replace(b"\r\n", b"\n")
    try:
        published = published_file.read_bytes()
    except FileNotFoundError:
        published = b""

    old_parts = published.replace(b"\r\n", b"\n").split(b"\n", 2)
    if (
        len(old_parts) == 3
        and old_parts[0].startswith(LAST_UPDATE)
        and old_parts[0][len(LAST_UPDATE):]
        and old_parts[1].startswith(TOTAL_RULES)
        and old_parts[1][len(TOTAL_RULES):].isdigit()
        and old_parts[2] == body
    ):
        staged_file.write_bytes(published)
        return

    rule_count = body.count(b"\n") + int(bool(body) and not body.endswith(b"\n"))
    header = LAST_UPDATE + timestamp + b"\n" + TOTAL_RULES + str(rule_count).encode() + b"\n"
    staged_file.write_bytes(header + body)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("staged_root", type=Path)
    parser.add_argument("published_root", type=Path)
    parser.add_argument("timestamp")
    args = parser.parse_args()
    timestamp = args.timestamp.encode()

    for client in ("loon", "surge", "mihomo"):
        for staged_file in (args.staged_root / client).rglob("*.list"):
            if staged_file.is_file():
                published_file = args.published_root / staged_file.relative_to(args.staged_root)
                update_metadata(staged_file, published_file, timestamp)


if __name__ == "__main__":
    main()
