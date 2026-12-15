// Only an explicitly named, disposable local database. Never load .env.
const { execFileSync } = require('node:child_process');
const path = require('node:path');

function setup() {
  const url = new URL(process.env.GIXBEE_TEST_DATABASE_URL || '');
  const name = url.pathname.slice(1);
  if (!['postgresql:', 'postgres:'].includes(url.protocol) ||
      !['127.0.0.1', 'localhost'].includes(url.hostname) ||
      !/^gixbee_contract_[a-z0-9_]+$/.test(name) || name.length > 63 ||
      url.search || url.hash) {
    throw new Error('Use a local gixbee_contract_* test database URL without query parameters');
  }

  const env = {
    ...process.env,
    PGHOSTADDR: '127.0.0.1',
    PGCLIENTENCODING: 'UTF8',
    PGOPTIONS: '-c client_min_messages=warning',
  };
  if (url.username) env.PGUSER = decodeURIComponent(url.username);
  if (url.password) env.PGPASSWORD = decodeURIComponent(url.password);
  const psql = (db, ...args) => execFileSync('psql', [
    '-X', '-q', '-w', '-h', '127.0.0.1', '-p', url.port || '5432',
    '-v', 'ON_ERROR_STOP=1', '-d', db, ...args,
  ], { env, encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] });

  if (!psql('postgres', '-Atc', `SELECT 1 FROM pg_database WHERE datname = '${name}'`).trim()) {
    psql('postgres', '-c', `CREATE DATABASE "${name}"`);
  }
  psql(name, '-f', path.join(__dirname, 'schema.sql'));
  console.log(`Isolated contract schema ready: ${name}`);
}

try {
  setup();
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
