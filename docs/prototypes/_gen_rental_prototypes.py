#!/usr/bin/env python3
"""Build the Gixbee Rental Services single-file HTML prototype."""
from pathlib import Path

DIR = Path(__file__).resolve().parent
SHELL = DIR / "rental-services-flow-shell.html"
PARTS = [
    "_rental_core.js",
    "_rental_master.js",
    "_rental_equipment_master.js",
    "_rental_vehicle_master.js",
    "_rental_onboarding.js",
    "_rental_simulator.js",
    "_rental_app.js",
]
OUTPUTS = [
    "rental-services/index.html",
    "GIXBEE-RENTAL-SERVICES-FINALFLOW5.html",
    "OPEN-gixbee-rental-services-demo.html",
    "DOWNLOAD-gixbee-rental-services.html",
]


def main() -> None:
    shell = SHELL.read_text(encoding="utf-8")
    scripts = "\n".join((DIR / p).read_text(encoding="utf-8") for p in PARTS)
    i, j = shell.index("<!-- APP_START -->"), shell.index("<!-- APP_END -->")
    out = shell[:i] + "<script>\n" + scripts + "\n</script>" + shell[j + len("<!-- APP_END -->"):]
    for name in OUTPUTS:
        path = DIR / name
        path.parent.mkdir(exist_ok=True)
        path.write_text(out, encoding="utf-8")
    print(f"wrote {OUTPUTS[0]} ({len(out) // 1024} KB)")


if __name__ == "__main__":
    main()
