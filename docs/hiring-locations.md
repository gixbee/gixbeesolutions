# Hiring location master

This catalogue is separate from serviceable cities (`cities`), which still control where Gixbee services, banners and businesses operate.

## Source

Importer: `scripts/import-hiring-locations.py`

| Piece | Source | Licence | Coverage |
| --- | --- | --- | --- |
| States, districts and populated places with coordinates | [GeoNames India dump](https://download.geonames.org/export/dump/IN.zip) plus `admin1CodesASCII.txt` and `admin2Codes.txt` | [Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/) | Populated places GeoNames lists for India. Admin1 is states and union territories. Admin2 is districts. This is not a complete census of every village. |
| Alternate names | Alternate-name column in `IN.txt` | Same CC BY 4.0 licence | GeoNames spellings such as Thiruvalla for Tiruvalla. The importer also adds a short list of official renames when exactly one imported place has the canonical name. |

A fuller village list without coordinates is the [Local Government Directory](https://lgdirectory.gov.in/) published as government open data. It is not bundled, because this master needs coordinates for nearby matching and the file is not redistributed here.

The repository does not contain a fabricated India-wide place list. Search stays empty until the import runs.

## Import

Apply the Gixbee database migrations for the hiring location master and cache
versions first. Extract `IN.txt` from the GeoNames India download and put it
in the same directory as `admin1CodesASCII.txt` and `admin2Codes.txt`.
The importer needs Python and `psycopg`.

```
python scripts/import-hiring-locations.py --dir path/to/geonames --database-url postgresql://...
```

The import uses GeoNames populated-place records for India. It skips
historical, abandoned, and destroyed settlements. It upserts existing IDs,
preserves their active status, and deduplicates aliases on reruns.

## Legacy text

`scripts/map-legacy-hiring-locations.py` sets `locationId` only when the stored text matches exactly one active place name or alias. Anything else stays `locationMatchStatus = UNRESOLVED` for correction. Typed street addresses stay in `addressText` or the existing location text column.
