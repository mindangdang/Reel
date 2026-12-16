import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmdirSync, statfsSync, readFileSync } from 'node:fs';
import { createServer } from 'node:net';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';

const args = process.argv.slice(2);
if (args.length && (args.length !== 1 || args[0] !== '--probe')) {
  console.error('Use npm run test:preflight [-- --probe].');
  process.exit(1);
}

let failed = false;
function check(label, passed, advice) {
  console.log((passed ? 'PASS ' : 'FAIL ') + label);
  if (!passed) {
    console.log('  ' + advice);
    failed = true;
  }
}

function executable(program, argv, label, advice, env = process.env) {
  const result = spawnSync(program, argv, { stdio: 'ignore', env, timeout: 25_000 });
  const reason = result.error?.code ?? result.signal ?? result.status;
  check(label + (result.status === 0 ? '' : ' (' + reason + ')'), result.status === 0, advice);
}

const packageJson = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
const minimumNode = Number(packageJson.engines.node.match(/^>=(\d+)$/)?.[1]);
check('Node ' + process.version + ' (requires ' + packageJson.engines.node + ')',
  Number(process.versions.node.split('.')[0]) >= minimumNode, 'Select Node ' + minimumNode + ' or later.');
executable(process.execPath, ['-e', ''], 'child process launch', 'Allow child process execution.');
executable('npm', ['--version'], 'npm execution', 'Add your Node installation and its npm to PATH.');
executable('psql', ['--version'], 'psql execution', 'Install a PostgreSQL client (e.g. brew install libpq or apt install postgresql-client) and add it to PATH.');
executable('npm', ['exec', '--offline', '--yes', '--package=supabase@3.5.0', '--', 'supabase', '--version'],
  'pinned Supabase CLI execution (offline)',
  'Populate the CLI cache with npm exec --yes --package=supabase@3.5.0 -- supabase --version.');

const lock = JSON.parse(readFileSync(new URL('../infrastructure/supabase/supabase.lock', import.meta.url), 'utf8'));
const platform = process.platform + '-' + (process.arch === 'x64' ? 'amd64' : process.arch);
check('locked Native Runtime platform ' + platform,
  Object.values(lock.services).every(({ resolved }) => Object.hasOwn(resolved.natives ?? {}, platform)),
  'Use a supported macOS or Linux architecture or dispatch a remote check.');

for (const [label, directory] of [['OS temporary directory', tmpdir()], ['home (disposable stacks)', homedir()]]) {
  let writable = false;
  try {
    const probe = mkdtempSync(join(directory, '.find-friend-preflight-'));
    rmdirSync(probe);
    writable = true;
  } catch {
    // Report the capability without exposing a local account path.
  }
  check(label + ' writable', writable, 'Choose a writable workspace environment for test processes.');
  if (!writable) continue;
  const { bavail, bsize } = statfsSync(directory);
  const gigabytes = bavail * bsize / (1024 ** 3);
  // Low-space guidance only. Actual usage depends on the cached artifacts.
  console.log((gigabytes >= 2 ? 'PASS ' : 'WARN ') + label + ' free space: ' + gigabytes.toFixed(1) + ' GiB');
}

const server = createServer();
const loopback = await new Promise((resolve) => {
  server.once('error', () => resolve(false));
  server.listen(0, '127.0.0.1', () => server.close(() => resolve(true)));
});
check('loopback port allocation', loopback, 'Allow this process to listen on ephemeral 127.0.0.1 ports.');

if (args[0] === '--probe' && !failed) {
  const result = spawnSync(process.execPath, ['scripts/test-suites.mjs', 'database', 'test-stack-isolation'], { stdio: 'inherit' });
  check('frozen Native Runtime install, launch, isolation and cleanup', result.status === 0,
    'Check the failed stage above, or dispatch the test-stack-isolation suite through Fast checks.');
} else {
  console.log('Native Runtime startup is tested by npm run test:preflight -- --probe.');
}
if (failed) process.exitCode = 1;
