"""Import GeoNames India into hiring_locations. See docs/hiring-locations.md.

Does not download data and does not invent places. Re-runs upsert on sourceKey.
"""
from __future__ import annotations

import argparse
import csv
from pathlib import Path

# Official renames. Applied only when exactly one imported place has the canonical name.
RENAMES = {
    "thiruvananthapuram": ["trivandrum"],
    "mumbai": ["bombay"],
    "chennai": ["madras"],
    "kolkata": ["calcutta"],
    "bengaluru": ["bangalore"],
    "gurugram": ["gurgaon"],
    "kochi": ["cochin"],
    "puducherry": ["pondicherry"],
    "vadodara": ["baroda"],
    "varanasi": ["banaras", "benares"],
}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--dir", required=True, help="Directory with IN.txt, admin1CodesASCII.txt, admin2Codes.txt")
    parser.add_argument("--database-url", required=True)
    args = parser.parse_args()
    folder = Path(args.dir)
    try:
        import psycopg
    except ImportError as exc:
        raise SystemExit("Install psycopg before importing locations") from exc

    admin1 = {}
    with (folder / "admin1CodesASCII.txt").open(encoding="utf-8") as handle:
        for line in handle:
            parts = line.rstrip("\n").split("\t")
            if len(parts) < 2 or not parts[0].startswith("IN."):
                continue
            admin1[parts[0]] = parts[1]
    admin2 = {}
    with (folder / "admin2Codes.txt").open(encoding="utf-8") as handle:
        for line in handle:
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= 2 and parts[0].startswith("IN."):
                admin2[parts[0]] = parts[1]

    conn = psycopg.connect(args.database_url)
    with conn, conn.cursor() as cur:
        for code, name in admin1.items():
            cur.execute(
                """INSERT INTO hiring_locations (id, kind, name, source, "sourceKey")
                   VALUES (%s, 'STATE', %s, 'geonames', %s)
                   ON CONFLICT (id) DO UPDATE SET name=EXCLUDED.name, "updatedAt"=NOW()""",
                (f"state-{code}", name, f"geonames-admin1:{code}"),
            )
        for code, name in admin2.items():
            state_code = ".".join(code.split(".")[:2])
            cur.execute(
                """INSERT INTO hiring_locations (id, kind, name, "parentId", "stateId", "stateName", source, "sourceKey")
                   VALUES (%s, 'DISTRICT', %s, %s, %s, %s, 'geonames', %s)
                   ON CONFLICT (id) DO UPDATE SET name=EXCLUDED.name, "stateName"=EXCLUDED."stateName", "updatedAt"=NOW()""",
                (
                    f"district-{code}",
                    name,
                    f"state-{state_code}",
                    f"state-{state_code}",
                    admin1.get(state_code, ""),
                    f"geonames-admin2:{code}",
                ),
            )
        names: dict[str, list[str]] = {}
        cur.execute(
            "CREATE TEMP TABLE geonames_places (LIKE hiring_locations INCLUDING DEFAULTS) ON COMMIT DROP"
        )
        cur.execute(
            """CREATE TEMP TABLE geonames_aliases ("locationId" varchar, alias varchar)
               ON COMMIT DROP"""
        )
        with (folder / "IN.txt").open(encoding="utf-8") as handle, cur.copy(
            """COPY geonames_places
               (id, kind, name, "parentId", "stateId", "districtId", "stateName", "districtName", lat, lng, source, "sourceKey")
               FROM STDIN"""
        ) as copy:
            # Alternate names are streamed separately to avoid buffering the dump.
            for row in csv.reader(handle, delimiter="\t", quoting=csv.QUOTE_NONE):
                if len(row) < 12 or row[6] != "P" or row[7] in {"PPLH", "PPLQ", "PPLW"}:
                    continue
                geoname_id, name, lat, lng = row[0], row[1], row[4], row[5]
                admin1_code = f"IN.{row[10]}"
                admin2_code = f"{admin1_code}.{row[11]}"
                place_id = f"geonames-{geoname_id}"
                copy.write_row(
                    (
                        place_id,
                        "PLACE",
                        name,
                        f"district-{admin2_code}" if admin2_code in admin2 else None,
                        f"state-{admin1_code}" if admin1_code in admin1 else None,
                        f"district-{admin2_code}" if admin2_code in admin2 else None,
                        admin1.get(admin1_code, ""),
                        admin2.get(admin2_code, ""),
                        lat or None,
                        lng or None,
                        "geonames",
                        f"geonames:{geoname_id}",
                    ),
                )
                if name.casefold() in RENAMES:
                    names.setdefault(name.casefold(), []).append(place_id)
        cur.execute(
            """INSERT INTO hiring_locations
               (id, kind, name, "parentId", "stateId", "districtId", "stateName", "districtName", lat, lng, source, "sourceKey")
               SELECT id, kind, name, "parentId", "stateId", "districtId", "stateName", "districtName", lat, lng, source, "sourceKey"
               FROM geonames_places
               ON CONFLICT (id) DO UPDATE SET name=EXCLUDED.name, lat=EXCLUDED.lat, lng=EXCLUDED.lng,
                 "parentId"=EXCLUDED."parentId", "stateId"=EXCLUDED."stateId", "districtId"=EXCLUDED."districtId",
                 "stateName"=EXCLUDED."stateName", "districtName"=EXCLUDED."districtName", "updatedAt"=NOW()"""
        )
        with (folder / "IN.txt").open(encoding="utf-8") as handle, cur.copy(
            'COPY geonames_aliases ("locationId", alias) FROM STDIN'
        ) as copy:
            for row in csv.reader(handle, delimiter="\t", quoting=csv.QUOTE_NONE):
                if len(row) < 4:
                    continue
                place_id = f"geonames-{row[0]}"
                for alias in {name.strip() for name in row[3].split(",")}:
                    if alias and alias.casefold() != row[1].casefold():
                        copy.write_row((place_id, alias))
        cur.execute(
            """INSERT INTO hiring_location_aliases ("locationId", alias)
               SELECT aliases."locationId", aliases.alias FROM geonames_aliases aliases
               JOIN geonames_places places ON places.id = aliases."locationId"
               ON CONFLICT DO NOTHING"""
        )
        for canonical, aliases in RENAMES.items():
            ids = names.get(canonical, [])
            if len(ids) != 1:
                continue
            for alias in aliases:
                cur.execute(
                    """INSERT INTO hiring_location_aliases ("locationId", alias) VALUES (%s, %s)
                       ON CONFLICT DO NOTHING""",
                    (ids[0], alias),
                )
        cur.execute(
            """
            UPDATE cache_versions
            SET version = version + 1, "updatedAt" = NOW()
            WHERE domain = 'location_master'
            """
        )
        if cur.rowcount == 0:
            cur.execute(
                """
                INSERT INTO cache_versions (domain, version)
                VALUES ('location_master', 2)
                ON CONFLICT (domain) DO UPDATE
                SET version = cache_versions.version + 1, "updatedAt" = NOW()
                """
            )
    print("Imported GeoNames India places, states and districts (location_master cache version bumped)")


if __name__ == "__main__":
    main()
