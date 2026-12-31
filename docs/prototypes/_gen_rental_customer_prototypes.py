#!/usr/bin/env python3
"""Build the Gixbee Rental customer single-file HTML demo."""
from pathlib import Path

DIR = Path(__file__).resolve().parent
SHELL = DIR / "rental-customer-flow-shell.html"
PARTS = [
    "_rental_core.js",
    "_rental_master.js",
    "_rental_equipment_master.js",
    "_rental_vehicle_master.js",
    "_rental_customer_shared.js",
    "_rental_customer_app.js",
]
MASTER = DIR / "GIXBEE-RENTAL-CUSTOMER-FINALFLOW.html"
ALIASES = [
    "GIXBEE-RENTAL-CUSTOMER-FINALFLOW5.html",
    "OPEN-gixbee-rental-customer-demo.html",
    "DOWNLOAD-gixbee-rental-customer.html",
]
SHELL_PLACEHOLDER = """<!-- APP_START -->
<div id="shellOnlyNotice" style="margin:16px;padding:20px;border:2px solid #DC2626;border-radius:12px;background:#FEE2E2;font:15px sans-serif">
  <p style="margin:0 0 8px;font-weight:800;color:#991B1B">This is not the working demo file.</p>
  <p style="margin:0">Open <a href="GIXBEE-RENTAL-CUSTOMER-FINALFLOW.html" style="font-weight:800">GIXBEE-RENTAL-CUSTOMER-FINALFLOW.html</a>.</p>
</div>
<!-- APP_END -->"""


def build_master() -> str:
    shell = SHELL.read_text(encoding="utf-8")
    scripts = "\n".join((DIR / p).read_text(encoding="utf-8") for p in PARTS)
    block = "<!-- APP_START -->\n<script>\n" + scripts + "\n</script>\n<!-- APP_END -->"
    start = shell.find("<!-- APP_START -->")
    end = shell.find("<!-- APP_END -->")
    if start < 0 or end < 0:
        raise SystemExit("shell missing APP markers")
    end += len("<!-- APP_END -->")
    out = shell[:start] + block + shell[end:]
    for needle in ("bootRentalCustomer", "Malabar Power", "rcSubmitBooking", "STORE_KEY", "rcCategories"):
        if needle not in out:
            raise SystemExit(f"customer demo missing {needle}")
    return out


def main() -> None:
    html = build_master()
    MASTER.write_text(html, encoding="utf-8")
    for name in ALIASES:
        (DIR / name).write_text(html, encoding="utf-8")
    raw = SHELL.read_text(encoding="utf-8")
    if "<!-- APP_START -->" in raw and "function bootRentalCustomer" in raw:
        raise SystemExit("shell still contains bundled app — run from clean shell")
    if "<!-- APP_START -->" in raw:
        SHELL.write_text(
            raw.split("<!-- APP_START -->")[0] + SHELL_PLACEHOLDER + raw.split("<!-- APP_END -->")[1],
            encoding="utf-8",
        )
    kb = MASTER.stat().st_size // 1024
    print(f"wrote {MASTER.name} and {len(ALIASES)} copies ({kb} KB)")


if __name__ == "__main__":
    main()