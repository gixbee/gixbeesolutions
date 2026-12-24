#!/usr/bin/env python3
"""One-time fork: decoration owner sources → makeup owner (run from docs/prototypes)."""
from __future__ import annotations

import re
from pathlib import Path

DIR = Path(__file__).resolve().parent

JS_MAP = [
    ("_decoration_catalog.js", "_makeup_catalog.js"),
    ("_decoration_package_hub.js", "_makeup_package_hub.js"),
    ("_decoration_individual_hub.js", "_makeup_individual_hub.js"),
    ("_decoration_owner_platform.js", "_makeup_owner_platform.js"),
    ("_decoration_owner_app.js", "_makeup_owner_app.js"),
]
SHELL_IN = DIR / "decoration-owner-flow-shell.html"
SHELL_OUT = DIR / "makeup-owner-flow-shell.html"

SCREEN_IDS = [
    ("decorHub", "muHub"),
    ("decorPkgStep", "muPkgStep"),
    ("decorSvcStep", "muSvcStep"),
    ("decorModPick", "muModPick"),
    ("decorItemConfig", "muItemConfig"),
]


def mutate_common(text: str) -> str:
    pairs = [
        ("DECORATION_OWNER_BUILD", "MAKEUP_OWNER_BUILD"),
        ("GIXBEE_DECORATION_OWNER", "GIXBEE_MAKEUP_OWNER"),
        ("defaultDecorationStore", "defaultMakeupStore"),
        ("ensureDecorationStore", "ensureMakeupStore"),
        ("decorationMenu", "makeupMenu"),
        ("decorationMenuOpenHub", "makeupMenuOpenHub"),
        ("bindDecorationPlatform", "bindMakeupPlatform"),
        ("bindDecorationPackageUi", "bindMakeupPackageUi"),
        ("bindDecorationIndividualUi", "bindMakeupIndividualUi"),
        ("bootDecoration", "bootMakeup"),
        ("openDecorHub", "openMakeupHub"),
        ("findDecorationModule", "findMakeupModule"),
        ("buildDecorationModules", "buildMakeupModules"),
        ("inferDecorationItemScopes", "inferMakeupItemScopes"),
        ("decorIndividualServiceModules", "muIndividualServiceModules"),
        ("decorIndividualServiceSubtitle", "muIndividualServiceSubtitle"),
        ("decorNormalizeIndividualCategoryId", "muNormalizeIndividualCategoryId"),
        ("paintDecBuildStamp", "paintMuBuildStamp"),
        ("Decoration owner", "Makeup & beauty owner"),
        ("Decoration Owner", "Makeup & Beauty Owner"),
        ("GIXBEE DECORATION OWNER", "GIXBEE MAKEUP OWNER"),
        ("decoration-owner", "makeup-owner"),
        ("DECORATION-", "MAKEUP-"),
        ("type: 'Decoration'", "type: 'Makeup & Beauty'"),
        ("'Decoration'", "'Makeup & Beauty'"),
        ("Decor Mart", "Glamour Studio"),
        ("decormart", "glamourstudio"),
        ("mgr-decoration", "mgr-makeup"),
        ("biz-ico decoration", "biz-ico makeup"),
        ("dashDecorManage", "dashMakeupManage"),
        ("Basic Wedding Decoration", "Bridal Makeup Package"),
        ("Church Decoration", "Church Bridal Makeup"),
        ("Car Decoration", "Bride HD Makeup"),
        ("decoration", "makeup"),
        ("Decoration", "Makeup"),
    ]
    for a, b in pairs:
        text = text.replace(a, b)
    text = re.sub(r"\bdecor", "mu", text)
    text = re.sub(r"\bDecor", "Mu", text)
    text = re.sub(r"['\"]dec([A-Z][A-Za-z0-9]*)", lambda m: m.group(0)[:1] + "mu" + m.group(1), text)
    text = text.replace("muPkgGstMode", "muPkgGstMode")  # idempotent
    return text


def mutate_shell(text: str) -> str:
    text = mutate_common(text)
    for a, b in SCREEN_IDS:
        text = text.replace(a, b)
    text = text.replace("--decor:", "--mu:")
    text = text.replace("--decor2:", "--mu2:")
    text = text.replace("--decor-navy:", "--mu-navy:")
    text = text.replace("var(--decor", "var(--mu")
    text = text.replace("btn-decor", "btn-mu")
    text = text.replace(".dec-", ".mu-")
    text = text.replace("#dec", "#mu")
    text = text.replace(
        "Function type is set from step 1 — no need to list Haldi, Mehendi, and similar events here.",
        "Event category is from step 1 — list makeup and grooming inclusions for this package only.",
    )
    text = text.replace("Weddings, receptions &amp; other functions", "Bridal makeup, beauty &amp; grooming")
    return text


def main() -> None:
    for src_name, dst_name in JS_MAP:
        raw = (DIR / src_name).read_text(encoding="utf-8")
        (DIR / dst_name).write_text(mutate_common(raw), encoding="utf-8")
        print("wrote", dst_name)
    shell = mutate_shell(SHELL_IN.read_text(encoding="utf-8"))
    shell = shell.replace("<title>Gixbee — Makeup Owner</title>", "<title>Gixbee — Makeup &amp; Beauty Owner</title>")
    shell = shell.replace("linear-gradient(145deg,#7C3AED,#BE185D)", "linear-gradient(145deg,#9D174D,#DB2777)")
    SHELL_OUT.write_text(shell, encoding="utf-8")
    print("wrote makeup-owner-flow-shell.html")


if __name__ == "__main__":
    main()