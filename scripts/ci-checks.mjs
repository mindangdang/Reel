import { execFileSync, spawnSync } from 'node:child_process';
import { appendFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { availableNames, databaseMatrices, selectNames } from './test-suite-catalog.mjs';
import { appendSummary, checkoutSha, reproduction } from './test-suite-report.mjs';

const localCommands = {
  docs: [['npm', 'run', 'test:structure'], ['node', 'scripts/check-legacy.mjs']],
  static: [
    ...['lint', 'typecheck', 'test:quality', 'test:structure', 'test', 'test:design'].map((script) => ['npm', 'run', script]),
    ['node', 'scripts/check-legacy.mjs'],
  ],
  'web-security': [['npm', 'run', 'test:security:web']],
  'ai-gateway': [
    ['uv', 'run', '--locked', '--project', 'backend', 'ruff', 'check', 'backend'],
    ['uv', 'run', '--locked', '--project', 'backend', 'ruff', 'format', '--check', 'backend'],
    ['npm', 'run', 'test:ai-gateway'],
  ],
  legacy: [['npm', 'run', 'test:legacy']],
};

export function fastPlan(kind, text = '') {
  const targets = text.trim().split(/[\s,]+/).filter(Boolean);
  if (['database', 'upgrade', 'e2e'].includes(kind)) {
    const names = selectNames(kind, targets, { requireTargets: true });
    return { names, commands: [reproduction(kind, names)] };
  }
  if (!Object.hasOwn(localCommands, kind)) throw new Error('Unknown Fast CI category.');
  if (targets.length) throw new Error('This category does not accept targets.');
  return { names: [], commands: localCommands[kind] };
}

const fullChecks = ['static', 'edge', 'audit', 'export_native', 'export_web', 'legacy',
  'ai_gateway', 'native_extension', 'e2e', 'web_security', 'ios_app', 'ios_ui', 'ios_release'];
const highRisk = /auth|payment|deposit|credit|privacy|private|session|identity|role|policy|privilege|bypass|billing|refund|ledger|encrypt|access|secret|permission|security|webhook|rls|grant|consent|verification|wallet|retention|pass|onboarding/i;
const sharedPaths = /^(?:\.github\/|scripts\/|\.env|frontend\/src\/(?:infrastructure|lib|features\/ai)\/|package(?:-lock)?\.json$)|\/(?:[^/]*[-.]api|api|[^/]*contracts?)\.ts$|\/types\/|\/database\.types\.|\/(?:package(?:-lock)?\.json|uv\.lock|pyproject\.toml)$/;
const nativeDocs = /^ios\/docs\/(?:[^/]+\.md|screenshots\/[^/]+\.(?:jpe?g|png))$/;
const migrations = 'infrastructure/supabase/migrations/';

// Opt in only straightforward additive DDL. Syntax outside these two shapes
// needs the history matrix, including public columns that change API results.
const simpleIndex = /^create index (?:if not exists )?[a-z_]\w* on (?:public|app_private)\.[a-z_]\w* \([a-z_]\w*(?: *, *[a-z_]\w*)*\)$/i;
const nullablePrivateColumn = /^alter table app_private\.[a-z_]\w* add column (?:if not exists )?[a-z_]\w* (?:text|integer|bigint|boolean|uuid|date|timestamptz)$/i;

export function isAdditiveMigration(sql) {
  const statements = sql.trim().split(';');
  return statements.pop() === '' && statements.length > 0 && statements.every((statement) => {
    const normalized = statement.trim().replace(/\s+/g, ' ').replace(/\( */g, '(').replace(/ *\)/g, ')');
    return simpleIndex.test(normalized) || nullablePrivateColumn.test(normalized);
  });
}

export function scopeFor(paths) {
  const checks = new Set();
  const database = new Set();
  let upgrade = false;
  let full = !paths?.length;
  for (const path of paths ?? []) {
    if (nativeDocs.test(path) || (/^(?:docs\/|(?:frontend\/|ios\/|backend\/)?README\.md$|LICENSE$)/.test(path)
      && /\.(?:md|png|svg)$|^LICENSE$/.test(path))) continue;
    if (sharedPaths.test(path)) {
      full = true;
    } else if (path.startsWith('ios/')) {
      checks.add('ios_app');
      // The stand-alone app is currently the onboarding flow, including its
      // shared navigation, visual components and asset catalog.
      if (!/^ios\/ReelTests\/[^/]+\.swift$/.test(path)) {
        checks.add('ios_ui');
        if (!/^ios\/(?:Reel\/|ReelUITests\/)/.test(path)
          || /\/Onboarding\/|ReelApp|OnboardingHost|Auth|Login|Session|Pass|Identity|Consent|Privacy|Permission|Navigation|\.plist|\.entitlements|\.xcconfig/i.test(path)) {
          checks.add('ios_release');
        }
      }
      if (/^ios\/Reel\/.*(?:API|Supabase|Gateway|Endpoint|Network|Contract).*\.swift$/.test(path)) full = true;
    } else if (highRisk.test(path)) {
      full = true;
    } else if (/^backend\/(?:app|tests)\/.*\.py$/.test(path)) {
      checks.add('ai_gateway');
      // Chromium uses the local fallback. Gateway transport, settings and
      // public schemas need the consumer checks as well as Python tests.
      if (/^backend\/app\/(?:api\/|core\/|main\.py$)|\/schemas?\.py$/.test(path)) full = true;
    } else if (path.startsWith(migrations)) {
      upgrade = true;
      checks.add('static');
      for (const name of availableNames('database')) database.add(name);
      checks.add('e2e');
      checks.add('legacy');
    } else if (path.startsWith('infrastructure/supabase/functions/')) {
      if (/\/(?:_shared|memory-photos)\//.test(path)) full = true;
      checks.add('static');
      checks.add('edge');
      database.add('test-stack-isolation');
      database.add('pilot-readiness');
      database.add('release-security');
      if (/\/push-dispatch\/|\/group-moments\//.test(path)) {
        database.add('push-lifecycle');
        database.add('v16-notifications');
      }
    } else if (path.startsWith('frontend/plugins/reel-communication-notifications/')) {
      checks.add('static');
      checks.add('native_extension');
      checks.add('export_native');
      database.add('push-lifecycle');
    } else if (/^frontend\/(?:src|assets)\//.test(path)) {
      checks.add('static');
      if (!path.startsWith('frontend/assets/')) checks.add('e2e');
      checks.add('export_native');
      checks.add('web_security');
    } else if (/^frontend\/tests\/(?:unit|component)\//.test(path)) {
      checks.add('static');
    } else if (path.startsWith('frontend/tests/e2e/')) {
      checks.add('static');
      checks.add('e2e');
    } else {
      full = true;
    }
  }
  const matrices = databaseMatrices();
  return {
    ...Object.fromEntries(fullChecks.map((check) => [check, full || checks.has(check)])),
    full,
    database_needed: full || database.size > 0,
    upgrade_needed: full || upgrade,
    database: full || upgrade ? matrices.database : { include: [{ shard: 1, targets: [...database].join(' ') }] },
    upgrade: full ? matrices.upgrade : { include: [{ shard: 1, targets: availableNames('upgrade').at(-1) }] },
  };
}

export function pullRequestDiff(base, head) {
  const gitSha = /^(?:[a-f0-9]{40}|[a-f0-9]{64})$/;
  if (!gitSha.test(base) || !gitSha.test(head)) return null;
  try {
    const git = (args) => execFileSync('git', args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
    const ancestor = git(['merge-base', base, head]).trim();
    // Disable rename detection so cross-area moves check both the old and new paths.
    const diff = ['diff', '--no-renames', ancestor, head];
    const paths = git([...diff, '--name-only', '-z']).split('\0').filter(Boolean);
    const migrations = 'infrastructure/supabase/migrations/';
    let riskyMigration = false;
    if (paths.some((path) => path.startsWith(migrations))) {
      const nonAdditions = git([...diff, '--name-only', '--diff-filter=a', '--', migrations]);
      riskyMigration = Boolean(nonAdditions) || paths.filter((path) => path.startsWith(migrations)).some((path) =>
        !path.endsWith('.sql') || !isAdditiveMigration(git(['show', head + ':' + path])));
    }
    return { paths, ancestor, riskyMigration };
  } catch {
    return null;
  }
}

export function plannedJobsPassed(needs, expected) {
  if (!needs || !expected) return false;
  const jobs = Object.entries(expected);
  return jobs.length > 0 && jobs.length === Object.keys(needs).length
    && jobs.every(([job, shouldRun]) => typeof shouldRun === 'boolean'
      && needs[job]?.result === (shouldRun ? 'success' : 'skipped'));
}

function writePlan() {
  const { GITHUB_EVENT_NAME, GITHUB_SHA, GITHUB_RUN_ID, CI_BASE_SHA, CI_HEAD_SHA } = process.env;
  const tested = checkoutSha();
  const isPr = GITHUB_EVENT_NAME === 'pull_request';
  if (GITHUB_SHA) {
    if (tested !== GITHUB_SHA) throw new Error('Checkout does not match the workflow event SHA.');
    if (isPr) {
      const parents = execFileSync('git', ['show', '-s', '--format=%P', tested], { encoding: 'utf8' }).trim();
      if (parents !== CI_BASE_SHA + ' ' + CI_HEAD_SHA) throw new Error('Checkout does not match the PR test merge parents.');
    }
  }
  const diff = isPr ? pullRequestDiff(CI_BASE_SHA, CI_HEAD_SHA) : null;
  const baseAdvanced = diff && diff.ancestor !== CI_BASE_SHA;
  const scope = scopeFor(diff?.riskyMigration || baseAdvanced ? null : diff?.paths);
  const base = isPr && diff ? CI_BASE_SHA : '';
  const outputs = { ...scope, base };
  for (const [key, value] of Object.entries(outputs)) {
    const record = key + '=' + (typeof value === 'string' ? value : JSON.stringify(value)) + '\n';
    if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, record);
    else process.stdout.write(record);
  }
  const details = [
    '### CI selection',
    `Run ${GITHUB_RUN_ID ?? 'local'} · Checkout ${markdownCode(tested)}`,
    ...(isPr ? [`PR head ${markdownCode(CI_HEAD_SHA ?? '')} · base ${markdownCode(CI_BASE_SHA ?? '')}`] : []),
    scope.full ? `Full checks (${baseAdvanced ? 'base advanced' : 'full event, unclassified/high-risk changes, or no usable diff'}).` :
      `Selective checks for ${diff.paths.length} changed paths. Unselected jobs have no matching changes.`,
    'Selected: ' + (fullChecks.filter((check) => scope[check]).join(', ') || 'documentation and structure')
      + (scope.database_needed ? ', database' : '') + (scope.upgrade_needed ? ', upgrade' : ''),
  ];
  if (process.env.GITHUB_OUTPUT) console.log(details.slice(1).join('\n'));
  appendSummary(details);
}

function verifyResult() {
  const needs = JSON.parse(process.env.CI_RESULTS ?? '{}');
  const expected = JSON.parse(process.env.CI_EXPECTED ?? '{}');
  if (!plannedJobsPassed(needs, expected)) {
    const results = Object.fromEntries(Object.keys(needs).map((job) => [job, needs[job]?.result ?? 'missing']));
    throw new Error('CI result differs from the plan. Expected jobs: ' + JSON.stringify(expected)
      + '. Actual results: ' + JSON.stringify(results));
  }
}

const markdownCode = (value) => '`' + value + '`';

export function runCommands(commands, { execute = spawnSync, output = console.log, env = process.env, summary = appendSummary } = {}) {
  for (const [program, ...args] of commands) {
    const command = [program, ...args].join(' ');
    output('Run: ' + command);
    const start = performance.now();
    const { status, error, signal } = execute(program, args, { env, stdio: 'inherit', shell: false });
    const exit = status ?? 1;
    const result = `${exit === 0 ? 'PASS' : 'FAIL'} ${command} · ${((performance.now() - start) / 1000).toFixed(2)}s`;
    output(result);
    summary(['', '- ' + result]);
    if (error || signal || exit !== 0) {
      summary(['', 'Failed command: ' + markdownCode(command)]);
      return exit || 1;
    }
  }
  return 0;
}

function fast(action) {
  const kind = process.env.FAST_CHECK_SUITE;
  const { names, commands } = fastPlan(kind, process.env.FAST_CHECK_TARGETS);
  if (action === 'validate') {
    const sha = checkoutSha();
    const pinnedSha = process.env.FAST_CHECK_EXPECTED_SHA;
    if (pinnedSha && pinnedSha !== sha) throw new Error('Fast checks resolved a different checkout than expected.');
    appendSummary([
      '### Fast checks · selected scope only', '',
      `Run ${process.env.GITHUB_RUN_ID ?? 'local'} · attempt ${process.env.GITHUB_RUN_ATTEMPT ?? '1'}`,
      'Checkout ' + markdownCode(sha) + ' · category ' + markdownCode(kind), '',
      'Targets: ' + (names.length ? names.join(', ') : 'category checks'), '',
      ...commands.map((command) => '- ' + markdownCode(command.join(' '))), '',
      'Other categories and unselected suites are outside this run. Use the pull request checks for merge status.', '',
    ]);
    console.log(`Validated ${kind}${names.length ? ' · ' + names.join(', ') : ''} at ${sha}`);
    return;
  }

  const env = { ...process.env };
  if (kind === 'static' && env.FAST_CHECK_MANUAL === 'true') {
    env.QUALITY_BASELINE_BASE_SHA = execFileSync('git', ['merge-base', 'HEAD', 'refs/remotes/origin/main'], { encoding: 'utf8' }).trim();
  }
  process.exitCode = runCommands(commands, { env });
  if (process.exitCode) {
    const retry = 'gh workflow run fast-checks.yml --ref BRANCH -f suite=' + kind
      + (names.length ? ' -f targets=' + names.join(',') : '');
    appendSummary([
      '', 'Remote retry: ' + markdownCode(retry + ' -f expected_sha=' + checkoutSha()),
    ]);
  }
}

function main() {
  switch (process.argv[2]) {
    case 'plan':
      writePlan();
      break;
    case 'result':
      verifyResult();
      break;
    case 'validate':
    case 'run':
      fast(process.argv[2]);
      break;
    default:
      throw new Error('Choose plan, result, validate or run.');
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    main();
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
