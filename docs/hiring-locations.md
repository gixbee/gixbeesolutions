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

## Preferred work location search

Apply `scripts/azure_hiring_migrations.sql` before deploying the Rust search update.
The `gx_location_display_trgm` index covers the combined place, district and
state text for active places. The existing name and alias indexes cover fuzzy
matches. No location reimport or changes to saved preferences are needed.

The picker waits 300 ms after typing and cancels a superseded request. A brief
disconnect or gateway error can retry once within the 15-second search deadline.
Retry repeats the same query and page. Only choosing a suggestion changes the
preferred locations. District and state searches still return individual places.

## Addresses and service coverage

Apply `scripts/address_locations.sql` after the base business, address, city and hiring tables exist and before starting the updated Rust API. The MilesWeb script includes this step. Deploy the API before the app. The migration adds nullable fields and indexes. It leaves existing addresses and previously activated cities unchanged.

- A map pin identifies an exact address. A catalogue place identifies a town or village. An active service city controls coverage. Only admins should enable new service cities.
- The app sends locality, state and coordinates to `POST /cities/resolve-place`. The API prefills one exact active name or alias in that state within 15 km. Multiple nearby candidates, missing coordinates or unknown localities require a choice. A manual choice over 15 km away asks for confirmation. This distance is a check on geocoding, independent of the job travel preference.
- If a map locality is missing, the user can confirm the pin and address without a place ID. The API may store a place without a service city. It only infers coverage for an unambiguous match in both directions. No city is created by registering a business or adding a rental.
- A browsing city does not establish an Instant Help service address. Review requires a confirmed pin. Rental pickup locations also need their own pin.
- Remote jobs do not require an office location. A job seeker can select up to five preferred places for onsite or hybrid work. Setting a travel distance replaces the district fallback for those ranked places. Distances use catalogue coordinates and are straight-line estimates.

## Regression checks

Run `scripts/test_address_locations.ps1` with local PostgreSQL client access to the postgres database. It uses temporary tables and the same SQL as the Rust resolver. Run `flutter test` for picker, booking, job and model coverage. On a device, exercise map movement, permission denial, search with a slow connection, saving an unlisted village and reopening the saved address. Check coverage both before and after an admin changes a service city.

## Legacy text

`scripts/map-legacy-hiring-locations.py` sets `locationId` only when the stored text matches exactly one active place name or alias. Anything else stays `locationMatchStatus = UNRESOLVED` for correction. Typed street addresses stay in `addressText` or the existing location text column.
