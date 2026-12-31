#!/usr/bin/env python3
"""Build shop customer single-file HTML from shell + owner core + customer JS."""
from pathlib import Path

DIR = Path(__file__).resolve().parent
SHELL = DIR / "shop-customer-flow-shell.html"
CONFIG = DIR / "_shop_owner_config.js"
MARKET = DIR / "_shop_market_demo.js"
CORE = DIR / "_shop_owner_core.js"
SHARED = DIR / "_shop_customer_shared.js"
APP = DIR / "_shop_customer_app.js"
MASTER = DIR / "GIXBEE-SHOP-CUSTOMER-FINALFLOW.html"
ALIASES = [
    "GIXBEE-SHOP-CUSTOMER-FINALFLOW5.html",
    "OPEN-gixbee-shop-customer-demo.html",
    "DOWNLOAD-gixbee-shop-customer.html",
]
SHELL_PLACEHOLDER = """<!-- APP_START -->
<div id="shellOnlyNotice" style="margin:16px;padding:20px;border:2px solid #DC2626;border-radius:12px;background:#FEE2E2;font:15px sans-serif">
  <p style="margin:0 0 8px;font-weight:800;color:#991B1B">This is not the working demo file.</p>
  <p style="margin:0">Open <a href="GIXBEE-SHOP-CUSTOMER-FINALFLOW5.html" style="font-weight:800">GIXBEE-SHOP-CUSTOMER-FINALFLOW5.html</a>.</p>
</div>
<!-- APP_END -->"""


def build_master() -> str:
    shell = SHELL.read_text(encoding="utf-8")
    block = (
        "<!-- APP_START -->\n<script>\n"
        + CONFIG.read_text(encoding="utf-8")
        + "\n"
        + MARKET.read_text(encoding="utf-8")
        + "\n"
        + CORE.read_text(encoding="utf-8")
        + "\n"
        + SHARED.read_text(encoding="utf-8")
        + "\n"
        + APP.read_text(encoding="utf-8")
        + "\n</script>\n<!-- APP_END -->"
    )
    start = shell.find("<!-- APP_START -->")
    end = shell.find("<!-- APP_END -->")
    if start < 0 or end < 0:
        raise SystemExit("shell is missing APP markers")
    end += len("<!-- APP_END -->")
    out = shell[:start] + block + shell[end:]
    if "soClaimCoupon" not in out or "startShopCustomer" not in out:
        raise SystemExit("bundle missing core or app")
    if "dental_clinics" not in out or "scClaimAtShop" not in out:
        raise SystemExit("bundle missing shop categories or claim flow")
    return out


def main() -> None:
    master = build_master()
    MASTER.write_text(master, encoding="utf-8")
    for name in ALIASES:
        (DIR / name).write_text(master, encoding="utf-8")
    kb = len(master.encode("utf-8")) // 1024
    print(f"wrote {MASTER.name} and {len(ALIASES)} copies ({kb} KB)")


if __name__ == "__main__":
    main()