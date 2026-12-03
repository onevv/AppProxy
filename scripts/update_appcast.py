#!/usr/bin/env python3
"""Insert or replace one Sparkle appcast item. The feed stays on main."""

import argparse
import locale
import re
from datetime import datetime, timezone
from pathlib import Path


def main() -> None:
    locale.setlocale(locale.LC_TIME, "C")
    parser = argparse.ArgumentParser()
    parser.add_argument("--appcast", required=True)
    parser.add_argument("--build", required=True)
    parser.add_argument("--short-version", required=True)
    parser.add_argument("--url", required=True)
    parser.add_argument("--signature", required=True)
    parser.add_argument("--length", required=True)
    args = parser.parse_args()

    path = Path(args.appcast)
    text = path.read_text(encoding="utf-8")
    item_pattern = re.compile(
        r"[ \t]*<item>\s*.*?sparkle:version=\"%s\".*?</item>\s*" % re.escape(args.build),
        re.DOTALL,
    )
    text = item_pattern.sub("", text)
    published = datetime.now(timezone.utc).strftime("%a, %d %b %Y %H:%M:%S +0000")
    item = (
        "    <item>\n"
        f"      <title>Version {args.short_version}</title>\n"
        f"      <pubDate>{published}</pubDate>\n"
        "      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>\n"
        "      <enclosure "
        f'url="{args.url}" '
        f'sparkle:version="{args.build}" '
        f'sparkle:shortVersionString="{args.short_version}" '
        f'sparkle:edSignature="{args.signature}" '
        f'length="{args.length}" '
        'type="application/octet-stream"/>\n'
        "    </item>\n"
    )
    closing = "  </channel>"
    if closing not in text:
        raise SystemExit(f"{path} 缺少 </channel>")
    text = text.replace(closing, item + closing, 1)
    path.write_text(text, encoding="utf-8")


if __name__ == "__main__":
    main()
