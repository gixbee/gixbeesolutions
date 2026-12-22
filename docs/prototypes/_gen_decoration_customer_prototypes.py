#!/usr/bin/env python3
"""Build decoration customer single-file HTML demo."""
from pathlib import Path

DIR = Path(__file__).resolve().parent
SHELL = DIR / "decoration-customer-flow-shell.html"
PARTS = [
    "_decoration_catalog.js",
    "_decoration_customer_shared.js",
    "_decoration_customer_app.js",
]
MASTER = DIR / "GIXBEE-DECORATION-CUSTOMER-FINALFLOW.html"
ALIASES = [
    "GIXBEE-DECORATION-CUSTOMER-FINALFLOW5.html",
    "OPEN-gixbee-decoration-customer-demo.html",
    "DOWNLOAD-gixbee-decoration-customer.html",
]
PLACEHOLDER = """<!-- APP_START -->
<div id="shellOnlyNotice" style="margin:16px;padding:20px;border:2px solid #DC2626;border-radius:12px;background:#FEE2E2;font:15px sans-serif">
  <p style="margin:0 0 8px;font-weight:800;color:#991B1B">This is not the working demo file.</p>
  <p style="margin:0">Open <a href="GIXBEE-DECORATION-CUSTOMER-FINALFLOW5.html" style="font-weight:800">GIXBEE-DECORATION-CUSTOMER-FINALFLOW5.html</a>.</p>
</div>
<!-- APP_END -->"""


def build() -> str:
    shell = SHELL.read_text(encoding="utf-8")
    scripts = "\n".join(DIR.joinpath(p).read_text(encoding="utf-8") for p in PARTS)
    block = "<!-- APP_START -->\n<script>\n" + scripts + "\n</script>\n<!-- APP_END -->"
    i, j = shell.find("<!-- APP_START -->"), shell.find("<!-- APP_END -->")
    if i < 0 or j < 0:
        raise SystemExit("shell missing APP markers")
    out = shell[:i] + block + shell[j + len("<!-- APP_END -->") :]
    if "DECORATION_MODULES" not in out or "bootDecorationCustomer" not in out:
        raise SystemExit("missing decoration customer bundle")
    if "Decor Mart" not in out or "dcSearch" not in out:
        raise SystemExit("missing customer UI")
    if "dcGstHtml" not in out:
        raise SystemExit("missing GST helpers")
    return out


def main() -> None:
    out = build()
    MASTER.write_text(out, encoding="utf-8")
    for name in ALIASES:
        (DIR / name).write_text(out, encoding="utf-8")
    raw = SHELL.read_text(encoding="utf-8")
    SHELL.write_text(
        raw.split("<!-- APP_START -->")[0] + PLACEHOLDER + raw.split("<!-- APP_END -->")[1],
        encoding="utf-8",
    )
    print(f"wrote {MASTER.name} ({MASTER.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    main()