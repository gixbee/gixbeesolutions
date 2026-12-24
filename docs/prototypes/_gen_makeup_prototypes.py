#!/usr/bin/env python3
"""Build makeup & beauty owner single-file HTML demo."""
from pathlib import Path
import re

DIR = Path(__file__).resolve().parent
SHELL = DIR / "makeup-owner-flow-shell.html"
PARTS = [
    "_catering_owner_icons.js",
    "_photo_calendar.js",
    "_makeup_catalog.js",
    "_makeup_package_hub.js",
    "_makeup_package_builder.js",
    "_makeup_individual_hub.js",
    "_makeup_owner_platform.js",
    "_makeup_owner_app.js",
]
MASTER = DIR / "GIXBEE-MAKEUP-OWNER-FINALFLOW.html"
ALIASES = [
    "GIXBEE-MAKEUP-OWNER-FINALFLOW5.html",
    "OPEN-gixbee-makeup-owner-demo.html",
    "DOWNLOAD-gixbee-makeup-owner.html",
]
PLACEHOLDER = """<!-- APP_START -->
<div style="margin:16px;padding:16px;border:2px solid #DC2626;border-radius:12px"><b>Not the demo file.</b> Open GIXBEE-MAKEUP-OWNER-FINALFLOW5.html</div>
<!-- APP_END -->"""


def read_build_tag() -> str:
    app = (DIR / "_makeup_owner_app.js").read_text(encoding="utf-8")
    m = re.search(r"MAKEUP_OWNER_BUILD\s*=\s*'([^']+)'", app)
    if not m:
        raise SystemExit("missing MAKEUP_OWNER_BUILD")
    return m.group(1)


def build() -> str:
    build_tag = read_build_tag()
    shell = SHELL.read_text(encoding="utf-8")
    scripts = "\n".join(DIR.joinpath(p).read_text(encoding="utf-8") for p in PARTS)
    block = "<!-- APP_START -->\n<script>\n" + scripts + "\n</script>\n<!-- APP_END -->"
    i, j = shell.find("<!-- APP_START -->"), shell.find("<!-- APP_END -->")
    if i < 0 or j < 0:
        raise SystemExit("shell missing APP markers")
    out = shell[:i] + block + shell[j + len("<!-- APP_END -->") :]
    if "MAKEUP_MODULES" not in out or "bootMakeup" not in out:
        raise SystemExit("missing makeup bundle")
    if "bindPhotoCalendarUi" not in out or "renderPhotoDash" not in out:
        raise SystemExit("missing platform/calendar bundle")
    if "Bridal makeup" not in out or "muPkgListPrice" not in out:
        raise SystemExit("missing catalogue or pricing UI")
    if build_tag not in out:
        raise SystemExit("build tag missing")
    if "muSvcPhotoGrid" not in out or "mu-svc-wiz-block" not in out:
        raise SystemExit("missing individual service UI")
    out = out.replace(
        "Build tag is in MAKEUP_OWNER_BUILD inside the script.",
        f"Build: {build_tag}. Regenerate with _gen_makeup_prototypes.py.",
        1,
    )
    return out


def main() -> None:
    out = build()
    MASTER.write_text(out, encoding="utf-8")
    for name in ALIASES:
        (DIR / name).write_text(out, encoding="utf-8")
    print(f"wrote {MASTER.name} ({MASTER.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    main()