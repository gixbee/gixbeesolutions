#!/usr/bin/env python3
"""Build makeup customer single-file HTML demo."""
from pathlib import Path

DIR = Path(__file__).resolve().parent
SHELL = DIR / "makeup-customer-flow-shell.html"
PARTS = [
    "_makeup_catalog.js",
    "_makeup_customer_app.js",
]
MASTER = DIR / "GIXBEE-MAKEUP-CUSTOMER-FINALFLOW.html"
ALIASES = [
    "GIXBEE-MAKEUP-CUSTOMER-FINALFLOW5.html",
    "OPEN-gixbee-makeup-customer-demo.html",
    "DOWNLOAD-gixbee-makeup-customer.html",
]


def build() -> str:
    shell = SHELL.read_text(encoding="utf-8")
    scripts = "\n".join(DIR.joinpath(p).read_text(encoding="utf-8") for p in PARTS)
    block = "<!-- APP_START -->\n<script>\n" + scripts + "\n</script>\n<!-- APP_END -->"
    i, j = shell.find("<!-- APP_START -->"), shell.find("<!-- APP_END -->")
    if i < 0 or j < 0:
        raise SystemExit("shell missing APP markers")
    out = shell[:i] + block + shell[j + len("<!-- APP_END -->") :]
    if "MAKEUP_INDIVIDUAL_SERVICE_DEFS" not in out or "bootMakeupCustomer" not in out:
        raise SystemExit("missing makeup customer bundle")
    return out


def main() -> None:
    out = build()
    MASTER.write_text(out, encoding="utf-8")
    for name in ALIASES:
        (DIR / name).write_text(out, encoding="utf-8")
    print(f"wrote {MASTER.name} ({MASTER.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    main()
