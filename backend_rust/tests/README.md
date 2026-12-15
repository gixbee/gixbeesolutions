# Rust marketplace contracts

These tests exercise the Axum router against PostgreSQL using the repository's SQL scripts in [schema.sql](schema.sql). No SMS, Firebase, Razorpay, production database or real Redis service is used. Each test creates uniquely identified fixtures. Use a disposable database.

1. Have Node.js and PostgreSQL’s `psql` client on the path. Start local PostgreSQL with pgcrypto, pg_trgm and uuid-ossp available.
2. Use a dedicated account that can create the test database and extensions. Choose a name beginning with `gixbee_contract_`.
3. Set `GIXBEE_TEST_DATABASE_URL` to the local PostgreSQL URL using 127.0.0.1 or localhost without query parameters. Run `node backend_rust/tests/setup-database.cjs` from the repository root. Running it again reapplies migrations.
4. From `backend_rust`, run `cargo test --bin gixbee-backend -- --include-ignored`.

On Windows, `backend_rust/scripts/test-contracts.ps1 -DatabaseUrl <local-test-url>` runs steps 3 and 4 from the repository root. `backend_rust/scripts/cargo-local.ps1` recognizes the isolated Rust and GNU tools under the current user's `.codex/toolchains` directory. Otherwise it uses the installed Rust and Visual Studio toolchain. Pass arguments as `-CargoArguments @('test','--bin','gixbee-backend','--','--include-ignored')` when forwarding Cargo's `--` separator through PowerShell.

Database tests are explicitly ignored in a plain `cargo test` run. Do not treat a run that skipped them as evidence that database contracts passed. Setup never loads `.env`, rejects remote hosts and rejects database names outside `gixbee_contract_*`.

Coverage includes owner permissions, persistent business calendars and moderation, multi-day rental billing, competing confirmations, career-profile criteria, hiring fee enforcement, candidate-contact privacy, and deadline recovery.

Live payment delivery, real devices, deployment migrations and the remaining event/inventory/interview features require separate release verification.
