# Run with psql configured for a local test database. All fixtures are session-local.
$ErrorActionPreference = 'Stop'
Push-Location (Join-Path $PSScriptRoot '..')
try {
$sql = @'
SET search_path = pg_temp;
CREATE TEMP TABLE businesses (id uuid primary key);
CREATE TEMP TABLE addresses (id uuid primary key);
CREATE TEMP TABLE cities (id uuid primary key, name text, state text, "isActive" boolean);
CREATE TEMP TABLE hiring_locations(id varchar primary key, name text, "stateName" text, "districtName" text, lat double precision, lng double precision, kind text default 'PLACE', "isActive" boolean default true);
CREATE TEMP TABLE hiring_location_aliases("locationId" varchar,alias text);
\i scripts/address_locations.sql
\i scripts/address_locations.sql
INSERT INTO hiring_locations(id,name,"stateName",lat,lng) VALUES ('A','Tiruvalla','Kerala',9.38,76.57),('B','Tiruvallam','Kerala',8.4,76.96),('C','Kottayam','Kerala',9.6,76.5),('D','Kottayam','Kerala',9.2,76.8),('E','Kochi','Kerala',9.93,76.26);
INSERT INTO hiring_location_aliases VALUES ('A','Thiruvalla'), ('B','Tiruvalla');
INSERT INTO cities VALUES ('11111111-1111-1111-1111-111111111111','Thiruvalla','Kerala',true), ('22222222-2222-2222-2222-222222222222','Kottayam','Kerala',true);
PREPARE coverage(text) AS
COVERAGE_SQL
;
PREPARE resolve(text,text,float8,float8,varchar) AS
RESOLVE_SQL
;
EXECUTE coverage('A');
EXECUTE coverage('B');
EXECUTE coverage('C');
EXECUTE coverage('E');
EXECUTE resolve('Tiruvalla','Kerala',9.38,76.57,NULL);
EXECUTE resolve('Kottayam','Kerala',9.6,76.5,NULL);
EXECUTE resolve('Kottayam','Karnataka',9.6,76.5,NULL);
EXECUTE resolve('Maramon','Kerala',9.3,76.6,NULL);
INSERT INTO hiring_locations(id,name,"stateName",lat,lng) VALUES ('F','Kochi','Kerala',NULL,NULL);
EXECUTE resolve('Kochi','Kerala',9.93,76.26,NULL);
EXECUTE resolve('Kochi','Kerala',8.0,75.0,NULL);
UPDATE cities SET "isActive"=false;
EXECUTE coverage('A');
SELECT count(*) FROM cities;
INSERT INTO hiring_locations(id,name,"stateName",lat,lng) VALUES ('G','Kottayam','Kerala',9.601,76.502);
EXECUTE resolve('Kottayam','Kerala',9.6,76.5,NULL);
UPDATE hiring_locations SET "isActive"=false WHERE id='G';
EXECUTE resolve('Kottayam','Kerala',9.6,76.5,NULL);
EXECUTE coverage('G');
EXECUTE resolve('Thiruvalla','Kerala',9.38,76.57,NULL);
INSERT INTO businesses(id,"locationId","pinLat","pinLng") VALUES (gen_random_uuid(),NULL,9.33,76.69);
INSERT INTO addresses(id,"locationId","cityId") VALUES (gen_random_uuid(),'E',NULL);
SELECT count(*) FROM businesses WHERE "locationId" IS NULL AND "pinLat"=9.33 AND "pinLng"=76.69;
SELECT count(*) FROM addresses WHERE "locationId"='E' AND "cityId" IS NULL;
EXECUTE resolve(NULL,NULL,9.38,76.57,'A');
EXECUTE resolve(NULL,NULL,9.38,76.57,'B');
EXECUTE resolve(NULL,NULL,9.601,76.502,'G');
'@
$sql=$sql.Replace('COVERAGE_SQL',(Get-Content backend_rust/src/place_coverage.sql -Raw)).Replace('RESOLVE_SQL',(Get-Content backend_rust/src/resolve_place.sql -Raw))
$res=$sql | psql -X -h 127.0.0.1 -d postgres -v ON_ERROR_STOP=1 -qAt -P null=NONE
$res
if ($LASTEXITCODE -ne 0 -or $res.Count -ne 16) {throw 'Unexpected query failure or row count'}
if ($res[0] -ne '11111111-1111-1111-1111-111111111111' -or
    ($res[1..3] -join ',') -ne 'NONE,NONE,NONE' -or
    $res[7] -ne 'NONE' -or $res[8] -ne '2') {throw 'Unexpected service coverage'}
$ids = @(4,5,6,9,10,11,12) | ForEach-Object { ($res[$_] | ConvertFrom-Json).id }
if (($ids[0..2] -join ',') -ne 'A,C,E' -or
    (($ids[3..4] | Sort-Object) -join ',') -ne 'C,G' -or
    ($ids[5..6] -join ',') -ne 'C,A') {throw 'Unexpected map resolution'}
if ($res[13] -ne '1' -or $res[14] -ne '1') {throw 'Independent address storage failed'}
if (($res[15] | ConvertFrom-Json).id -ne 'A') {throw 'Unexpected business pin match'}
'Location checks passed'
} finally {Pop-Location}
