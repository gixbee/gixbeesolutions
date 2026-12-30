#!/usr/bin/env python3
"""Build the shared shop owner single-file HTML demo for 13 business categories."""
from pathlib import Path

DIR = Path(__file__).resolve().parent
SHELL = DIR / "shop-owner-flow-shell.html"
PARTS = ["_shop_owner_config.js", "_shop_market_demo.js", "_shop_owner_core.js", "_shop_owner_app.js"]
MASTER = DIR / "GIXBEE-SHOP-OWNER-FINALFLOW.html"
ALIASES = [
    "GIXBEE-SHOP-OWNER-FINALFLOW5.html",
    "OPEN-gixbee-shop-owner-demo.html",
    "DOWNLOAD-gixbee-shop-owner.html",
]


def build() -> str:
    shell = SHELL.read_text(encoding="utf-8")
    scripts = "\n".join((DIR / p).read_text(encoding="utf-8") for p in PARTS)
    block = "<!-- APP_START -->\n<script>\n" + scripts + "\n</script>\n<!-- APP_END -->"
    i, j = shell.find("<!-- APP_START -->"), shell.find("<!-- APP_END -->")
    if i < 0 or j < 0:
        raise SystemExit("shell missing APP markers")
    out = shell[:i] + block + shell[j + len("<!-- APP_END -->"):]
    for marker in ("SO_CATEGORIES", "soResolveClaim", "bootShopOwner"):
        if marker not in out:
            raise SystemExit(f"missing {marker}")
    return out


def main() -> None:
    out = build()
    MASTER.write_text(out, encoding="utf-8")
    for name in ALIASES:
        (DIR / name).write_text(out, encoding="utf-8")
    print(f"wrote {MASTER.name} ({MASTER.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    main()
