import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { lstatSync, readFileSync, realpathSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { projectRoot } from './local-db.mjs';
import { stackConnection } from './local-env.mjs';

const uuid = /^[a-f\d]{8}-(?:[a-f\d]{4}-){3}[a-f\d]{12}$/;
const loopback = ['127.0.0.1', 'localhost', '[::1]'];
const validPort = (port) => /^\d+$/.test(port) && Number(port) >= 1024 && Number(port) <= 65535
  && !['54321', '54322', '54323'].includes(port);
const guardError = (reason) => new Error('A matching disposable test stack from scripts/test-suites.mjs is required (' + reason + ').');

export function prepareTestIdentity(workdir, [apiPort, dbPort], fixture) {
  const runId = randomUUID();
  const manifest = { runId, apiPort, dbPort, fixture };
  writeFileSync(join(workdir, '..', 'test-run.json'), JSON.stringify(manifest), { flag: 'wx', mode: 0o600 });
  // The native launcher applies this migration from the temporary root. The marker also survives db reset.
  writeFileSync(join(workdir, 'supabase/migrations/202612020000_test_run.sql'), `
    create schema find_friend_test;
    revoke all on schema find_friend_test from public, anon, authenticated;
    create table find_friend_test.run (id uuid primary key, fixture text not null);
    insert into find_friend_test.run values ('${runId}', '${fixture}');
  `, { flag: 'wx', mode: 0o600 });
  return { workdir, runId, fixture };
}

function verifyManifest(workdir, runId) {
  if (!workdir || !uuid.test(runId) || process.env.SUPABASE_STACK) throw guardError('launcher identity');
  const root = dirname(workdir);
  if (workdir !== join(root, 'infrastructure') || dirname(root) !== realpathSync(homedir())
    || !/^\.find-friend-(?:test|upgrade)-[\da-z]{6}$/i.test(basename(root))) throw guardError('temporary path');
  const owner = join(root, 'owner');
  const manifest = join(root, 'test-run.json');
  if (!lstatSync(owner, { throwIfNoEntry: false })?.isFile()
    || !lstatSync(manifest, { throwIfNoEntry: false })?.isFile()
    || realpathSync(workdir) !== workdir || readFileSync(owner, 'utf8') !== projectRoot) throw guardError('path ownership');
  const record = JSON.parse(readFileSync(manifest, 'utf8'));
  if (record.runId !== runId || !validPort(record.apiPort) || !validPort(record.dbPort)
    || record.apiPort === record.dbPort || !['e2e', 'history', 'upgrade'].includes(record.fixture)) throw guardError('run manifest');
  return record;
}

function databaseEnv(address, expectedPort) {
  const url = new URL(address);
  if (url.protocol !== 'postgresql:' || !loopback.includes(url.hostname) || url.port !== expectedPort
    || url.pathname !== '/postgres' || decodeURIComponent(url.username) !== 'postgres'
    || url.search || url.hash || !url.password) throw guardError('database endpoint');
  // Never let inherited libpq routing options such as PGHOSTADDR or PGSERVICE select another database.
  return { PATH: process.env.PATH, PGHOST: url.hostname.replace(/^\[(.*)\]$/, '$1'), PGPORT: url.port,
    PGUSER: 'postgres', PGPASSWORD: decodeURIComponent(url.password), PGDATABASE: 'postgres',
    PGCONNECT_TIMEOUT: '8', PGSSLMODE: 'disable' };
}

export function verifiedTestStack({
  workdir = process.env.DONGNE_TEST_STACK_DIR, runId = process.env.DONGNE_TEST_RUN_ID,
  fixture = 'history', fixturesLoaded = true,
} = {}) {
  const manifest = verifyManifest(workdir, runId);
  if (manifest.fixture !== fixture) throw guardError('fixture kind');
  const { apiPort, dbPort } = manifest;
  const connection = stackConnection({ workdir, apiPort, dbPort });
  const api = new URL(connection.env.API_URL);
  if (connection.identity.project_root !== workdir || connection.identity.name !== 'default'
    || api.protocol !== 'http:' || api.pathname !== '/' || api.username || api.password || api.search || api.hash) throw guardError('registered stack and API endpoint');
  const pgEnv = databaseEnv(connection.env.DB_URL, dbPort);
  const history = fixture === 'history' && fixturesLoaded ? `,
    exists(select 1 from auth.users where id='10000000-0000-4000-8000-000000000001' and email='neighbor01@example.invalid'),
    exists(select 1 from public.groups where id='20000000-0000-4000-8000-000000000004')
  ` : '';
  const mock = fixturesLoaded && fixture !== 'upgrade' ? `,
    app_private.mock(), exists(select 1 from app_private.local_fixture_authorization where singleton)
  ` : '';
  // The native CLI's loopback proxy may use a Unix socket to reach PostgreSQL.
  const input = `select json_build_array(id::text, fixture, current_database(),
    case when inet_server_addr() is null then inet_server_port() is null
      else inet_server_port() = ${dbPort} and host(inet_server_addr()) in ('127.0.0.1','::1') end
    ${mock}${history}) from find_friend_test.run;`;
  let result;
  try {
    result = JSON.parse(execFileSync('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'], {
      input, env: pgEnv, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'],
    }));
  } catch {
    throw guardError('unreadable database run marker');
  }
  const expected = [runId, fixture, 'postgres', true,
    ...(mock ? [true, true] : []), ...(history ? [true, true] : [])];
  if (JSON.stringify(result) !== JSON.stringify(expected)) throw guardError('database identity and fixture');
  return { ...connection, pgEnv, apiPort, dbPort, fixture };
}
