# Source from a CI step. The schema requires PostgreSQL itself to be on loopback.
export PATH="$(pg_config --bindir):$PATH"
cluster="$(mktemp -d)"
password="$(openssl rand -hex 24)"
initdb -D "$cluster/data" -U postgres --auth=scram-sha-256 --pwfile=<(echo "$password") --no-sync
pg_ctl -D "$cluster/data" -l "$cluster/server.log" -o "-h 127.0.0.1 -k $cluster -p 55432" -w start
trap 'pg_ctl -D "$cluster/data" -m fast -w stop' EXIT
export GIXBEE_TEST_DATABASE_URL="postgresql://postgres:$password@127.0.0.1:55432/gixbee_contract_ci"
node backend_rust/tests/setup-database.cjs
