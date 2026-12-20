// Baseline is read from baseline.json. Connection details stay in child environments.
import { execFileSync } from 'node:child_process';
import { createServer } from 'node:net';
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = fileURLToPath(new URL('.', import.meta.url));
const repo = resolve(here, '../../../../..');
const { runDatabase } = await import(new URL('../../../../../scripts/local-db.mjs', import.meta.url));
const { stackConnection } = await import(new URL('../../../../../scripts/local-env.mjs', import.meta.url));
const baseline = JSON.parse(readFileSync(join(here, '../baseline.json'))).baseline_sha;
const out = resolve(process.argv[2] ?? '');
if (!process.argv[2]) throw new Error('Usage: node replay.mjs /path/to/new-snapshot.jsonl');
const git = (...args) => execFileSync('git', args, { cwd: repo, encoding: 'utf8' });
const infrastructure = 'infrastructure/supabase/';
const migrations = git('ls-tree', '-r', '--name-only', baseline, '--', infrastructure + 'migrations')
  .trim().split('\n').filter((file) => file.endsWith('.sql')).sort();
const root = mkdtempSync(join(realpathSync(homedir()), '.reel-db-graph-'));
const workdir = join(root, 'infrastructure');
const cli = ['exec', '--yes', '--package=supabase@3.5.0', '--', 'supabase'];
delete process.env.SUPABASE_STACK;
delete process.env.SUPABASE_DB_URL;

async function ports() {
  const reservations = [createServer(), createServer(), createServer()];
  try {
    await Promise.all(reservations.map((server) => new Promise((ready, reject) => {
      server.once('error', reject).listen(0, '127.0.0.1', ready);
    })));
    return reservations.map((server) => String(server.address().port));
  } finally {
    await Promise.all(reservations.map((server) => new Promise((closed) => server.close(closed))));
  }
}

try {
  const [apiPort, dbPort, studioPort] = await ports();
  const stack = join(workdir, 'supabase');
  mkdirSync(stack, { recursive: true });
  for (const file of ['config.toml', 'supabase.lock']) {
    writeFileSync(join(stack, file), git('show', `${baseline}:${infrastructure}${file}`));
  }
  const config = join(stack, 'config.toml');
  writeFileSync(config, readFileSync(config, 'utf8').replace(
    /^(port\s*=\s*)5432([123])$/gm,
    (_, prefix, index) => prefix + [apiPort, dbPort, studioPort][Number(index) - 1],
  ));
  console.error('Starting a disposable native Supabase stack');
  runDatabase('install', { workdir });
  runDatabase('start', { workdir });
  const { env, identity } = stackConnection({ workdir, apiPort, dbPort });
  const db = new URL(env.DB_URL);
  if (identity.project_root !== workdir || db.pathname !== '/postgres' || db.search || db.hash) {
    throw new Error('Unexpected disposable stack identity');
  }
  const pgEnv = {
    PATH: process.env.PATH, PGHOST: db.hostname.replace(/^\[(.*)\]$/, '$1'), PGPORT: db.port,
    PGUSER: decodeURIComponent(db.username), PGPASSWORD: decodeURIComponent(db.password),
    PGDATABASE: 'postgres', PGSSLMODE: 'disable', PGCONNECT_TIMEOUT: '10',
  };
  const snapshot = (source) => `select pg_temp.graph_snapshot('${source}');\n`;
  const chunks = [
    readFileSync(join(here, 'catalog.sql'), 'utf8'), snapshot('platform'),
    ...migrations.map((file) => `\\warn Applying ${file}\nbegin;\n${git('show', `${baseline}:${file}`)}\ncommit;\n${snapshot(file)}`),
    readFileSync(join(here, 'dependencies.sql'), 'utf8'),
  ];
  const stdout = execFileSync('psql', ['-XqAt', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose'], {
    input: chunks.join('\n'), env: pgEnv, maxBuffer: 64 * 1024 * 1024,
    stdio: ['pipe', 'pipe', 'pipe'],
  });
  writeFileSync(out, stdout, { flag: 'wx', mode: 0o600 });
  console.error(`Applied ${migrations.length} migrations and captured the final catalog`);
} catch (error) {
  // Error detail can contain migration data. Report only the step and exit code.
  const steps = error.stderr?.toString().match(/^Applying infrastructure\/supabase\/migrations\/[\w.-]+$/gm);
  const sqlstate = error.stderr?.toString().match(/^ERROR:\s+([0-9A-Z]{5}):.*$/m)?.[0];
  console.error(steps?.at(-1) ?? error.message.split('\n')[0], (steps ? sqlstate?.slice(0, 12) : sqlstate) ?? '');
  process.exitCode = 1;
} finally {
  try {
    execFileSync('npm', [...cli, 'stack', 'destroy', '--yes', '--workdir', workdir], {
      env: { ...process.env, SUPABASE_EXPERIMENTAL_STACK: '1' }, stdio: 'ignore',
    });
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}
