"""Refresh the Rust hiring bundle from the final Hire Employee HTML."""

import argparse
import json
import re
from collections import Counter
from pathlib import Path

BUNDLE = Path(__file__).resolve().parents[1] / "backend_rust/data/hiring-catalogue.json"


def slug(label):
    return re.sub(r"[^a-z0-9]+", "-", label.lower().replace("&", " and ")).strip("-")[:80]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("html", type=Path)
    parser.add_argument("--previous-catalogue", type=Path)
    args = parser.parse_args()
    html = args.html.read_text(encoding="utf-8")
    source = json.loads(html.split("window.GIXBEE_HIRE_CATALOG = ", 1)[1].split(";\n</script>", 1)[0])
    bundle = json.loads(BUNDLE.read_text(encoding="utf-8"))
    entries = [(sector["id"], role) for sector in source["sectors"] for role in sector["positions"]]
    if len(source["sectors"]) != 18 or len(entries) != 326:
        raise ValueError("Expected the final reference with 18 sectors and 326 entries")
    old = {position["id"]: position for position in bundle["positions"]}
    baseline = old
    if args.previous_catalogue:
        baseline = {
            position["id"]: position
            for position in json.loads(args.previous_catalogue.read_text(encoding="utf-8-sig"))["positions"]
        }
    used = set()
    roles = []
    occurrences = Counter(role["id"] for _, role in entries)
    for sector, role in entries:
        reference_id = role["id"]
        existing = [
            row for row in old.values()
            if row["sectorIds"] == [sector] and slug(row["label"]) == slug(role["label"])
        ]
        exact = next((row for row in existing if row.get("referenceId") == reference_id), None)
        if exact is None and len(existing) == 1:
            exact = existing[0]
        position_id = exact["id"] if exact else reference_id
        if not exact and (occurrences[reference_id] > 1 or position_id in old):
            position_id = f"{sector}--{reference_id}"
            suffix = 2
            while position_id in old or position_id in used:
                position_id = f"{sector}--{reference_id}-{suffix}"
                suffix += 1
        if position_id in used:
            raise ValueError(f"Duplicate position id {position_id}")
        used.add(position_id)
        skills = {}
        for tier, key in (("suggested", "suggestedSkills"), ("more", "moreSkills")):
            for label in role.get(key, []):
                skill_id = slug(label)
                skills.setdefault(skill_id, {"id": skill_id, "label": label, "tier": tier})
        specs = {}
        for label in role.get("types", []):
            spec_id = f"{position_id}--{slug(label)}"
            specs.setdefault(spec_id, {"id": spec_id, "label": label})
        for legacy in (baseline.get(position_id), old.get(position_id)):
            if legacy is None:
                continue
            for prior in legacy["specializations"]:
                specs.setdefault(prior["id"], {**prior, "isActive": False})
            for prior in legacy["skills"]:
                skills.setdefault(prior["id"], {**prior, "isActive": False})
        roles.append({
            "id": position_id,
            "label": role["label"],
            **({"isWorkModeApplicable": False} if exact and exact.get("isWorkModeApplicable") is False else {}),
            "subtitle": role.get("subtitle") or "",
            "fieldPattern": role["fieldPattern"],
            "typeLabel": role.get("typeLabel") or "Type",
            "sectorIds": [sector],
            "shared": False,
            "referenceId": reference_id,
            "specializations": list(specs.values()),
            "skills": list(skills.values()),
        })
    for position_id, previous in old.items():
        if position_id not in used:
            roles.append({**previous, "isActive": False})
    bundle["version"] = "hire-employee-final-last"
    bundle["sourceHtml"] = args.html.name
    bundle["positions"] = roles
    BUNDLE.write_text(json.dumps(bundle, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
