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
const highRisk = /auth|payment|deposit|credit|privacy|private|session|identity|role|policy|privilege|bypass|billing|refund|ledger|encrypt|access|secret|permission|security|webhook|rls|grant|consent|verification|wallet|retention|pass|onboarding|token|login|signup|account|admin|moderation|otp|jwt|oauth|apple-events/i;
const sharedPaths = /^(?:\.github\/|scripts\/|\.env|frontend\/src\/(?:infrastructure|lib|features\/ai)\/|package(?:-lock)?\.json$)|\/(?:[^/]*[-.]api|api|[^/]*Api|[^/]*contracts?|types)\.tsx?$|\/types\/|\/database\.types\.|\/(?:package(?:-lock)?\.json|uv\.lock|pyproject\.toml)$/;
// Documentation-only paths skip product checks, so this stays an allowlist:
// Markdown anywhere except workflow-adjacent .github/, plus inert document
// assets (catalogs, notes, images) under a top-level or one-level-deep docs/
// directory. Executable files under docs/ (tools/*.py, *.mjs, *.sql) and
// JSON outside docs/ (app/eas/asset-catalog config) are not documentation
// and keep their existing selective or Full classification.
const documentation = /^(?:(?!\.github\/).*\.(?:md|markdown)|LICENSE|(?!\.github\/|scripts\/)(?:[^/]+\/)?docs\/.*\.(?:md|markdown|txt|json|csv|png|jpe?g|svg|webp|gif))$/i;

export function isDocumentationPath(path) {
  return typeof path === 'string' && documentation.test(path);
}

export function isDocumentationOnly(paths) {
  return Boolean(paths?.length) && paths.every(isDocumentationPath);
}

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
    if (documentation.test(path)) continue;
    if (sharedPaths.test(path)) {
      full = true;
    } else if (path.startsWith('ios/')) {
      checks.add('ios_app');
      const isUnitTest = /^ios\/ReelTests\/[^/]+\.swift$/.test(path);
      const isUITest = /^ios\/ReelUITests\/[^/]+\.swift$/.test(path);
      // Product auth, consent, identity and other high-risk Swift code can
      // change the contract with the server and Expo client, so it is Full.
      // Test-only changes keep the narrower iOS scope below.
      if (!isUnitTest && !isUITest
        && (highRisk.test(path)
          || /^ios\/Reel\/.*(?:API|Supabase|Gateway|Endpoint|Network|Contract|Service|Model).*\.swift$/.test(path))) {
        full = true;
      }
      if (!isUnitTest) {
        checks.add('ios_ui');
        // Any product, project or entitlement change can break only the
        // Release build or leak demo code into it. UI-test-only changes do not
        // need a second product build.
        if (!isUITest) checks.add('ios_release');
      }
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

const iosPlanKeys = ['ios_app', 'ios_ui', 'ios_release'];
const appChecks = fullChecks.filter((check) => !iosPlanKeys.includes(check));
const planBooleanKeys = [...appChecks, ...iosPlanKeys, 'full', 'database_needed', 'upgrade_needed'];
const appPlanKeys = ['base', ...appChecks, 'full', 'database_needed', 'upgrade_needed', 'database', 'upgrade'];

function parseMatrix(value, key) {
  let matrix;
  try {
    matrix = JSON.parse(value);
  } catch {
    throw new Error(`CI plan output ${key} is not valid JSON.`);
  }
  const entries = Array.isArray(matrix?.shard)
    ? matrix.shard.map((shard) => ({ shard }))
    : matrix?.include;
  if (!Array.isArray(entries) || entries.length === 0) {
    throw new Error(`CI plan output ${key} has no matrix entries.`);
  }
  const shards = new Set();
  for (const entry of entries) {
    if (!entry || !Number.isSafeInteger(entry.shard) || entry.shard < 1 || shards.has(entry.shard)
      || (entry.targets !== undefined && typeof entry.targets !== 'string')) {
      throw new Error(`CI plan output ${key} has an invalid matrix entry.`);
    }
    shards.add(entry.shard);
  }
  return entries;
}

// GitHub job outputs are strings. Validate the complete contract before a
// gate derives expectations from it; otherwise a missing or renamed output
// collapses to "not needed" and a skipped job looks like a planned skip.
export function validatePlanOutputs(outputs, kind = 'app') {
  if (!outputs || typeof outputs !== 'object' || Array.isArray(outputs)) {
    throw new Error('CI plan outputs are missing.');
  }
  // Non-PR plans have an empty base. GitHub omits empty job outputs from the
  // needs context, so restore that one known-empty value before checking the
  // otherwise exact contract. Every selection output must still be present.
  if (kind === 'app' && outputs.base === undefined) outputs = { ...outputs, base: '' };
  const required = kind === 'ios' ? iosPlanKeys : appPlanKeys;
  const actual = Object.keys(outputs).sort();
  if (JSON.stringify(actual) !== JSON.stringify([...required].sort())) {
    throw new Error(`CI plan outputs differ from the ${kind} contract: ${actual.join(', ') || '(none)'}.`);
  }
  for (const key of required.filter((name) => planBooleanKeys.includes(name))) {
    if (outputs[key] !== 'true' && outputs[key] !== 'false') {
      throw new Error(`CI plan output ${key} must be exactly true or false.`);
    }
  }
  if (kind === 'ios') {
    if ((outputs.ios_ui === 'true' || outputs.ios_release === 'true') && outputs.ios_app !== 'true') {
      throw new Error('CI plan selects iOS UI or Release checks without the iOS build.');
    }
    return outputs;
  }
  if (outputs.base !== '' && !/^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(outputs.base)) {
    throw new Error('CI plan output base is not a commit SHA.');
  }
  if (outputs.full === 'true'
    && [...appChecks, 'database_needed', 'upgrade_needed'].some((key) => outputs[key] !== 'true')) {
    throw new Error('CI plan is marked full but does not select every check.');
  }
  const database = parseMatrix(outputs.database, 'database');
  const upgrade = parseMatrix(outputs.upgrade, 'upgrade');
  if (outputs.database_needed === 'true' && database.every((entry) => entry.targets === '')) {
    throw new Error('CI plan needs database checks but selects no database targets.');
  }
  if (outputs.upgrade_needed === 'true' && upgrade.every((entry) => entry.targets === '')) {
    throw new Error('CI plan needs upgrade checks but selects no upgrade targets.');
  }
  return outputs;
}

export function expectedJobsForGate(gate, outputs) {
  if (gate === 'ios') {
    validatePlanOutputs(outputs, 'ios');
    return { 'ios-plan': true, 'ios-build': outputs.ios_app === 'true' };
  }
  validatePlanOutputs(outputs, 'app');
  if (gate === 'database') {
    return {
      'db-plan': true,
      'database-integration-shards': outputs.database_needed === 'true',
      'database-upgrade-shards': outputs.upgrade_needed === 'true',
    };
  }
  if (gate === 'app') {
    return {
      'db-plan': true,
      quality: true,
      database: true,
      'ai-gateway': outputs.ai_gateway === 'true',
      'native-extension': outputs.native_extension === 'true',
      e2e: outputs.e2e === 'true' || outputs.web_security === 'true',
    };
  }
  throw new Error(`Unknown CI result gate: ${gate || '(missing)'}.`);
}

// A PR check validates one test-merge commit. If the base branch moved while
// CI was running, that commit is no longer the merge that would land, even
// when every job passed. Fail closed and let the updated PR run again.
// Branch protection with strict up-to-date checks or a merge queue is still
// needed to close the race after this gate finishes.
export async function assertBaseCurrent({
  baseRef,
  baseSha,
  repository,
  token,
  fetchImpl = fetch,
} = {}) {
  if (!baseRef && !baseSha) return;
  if (!baseRef || !/^(?:[a-f0-9]{40}|[a-f0-9]{64})$/.test(baseSha ?? '')) {
    throw new Error('CI base branch or SHA is missing; cannot prove the tested merge is current.');
  }
  if (!repository || !token) {
    throw new Error('CI base freshness cannot be checked without the repository and workflow token.');
  }
  const response = await fetchImpl(
    `https://api.github.com/repos/${repository}/branches/${encodeURIComponent(baseRef)}`,
    {
      headers: {
        accept: 'application/vnd.github+json',
        authorization: `Bearer ${token}`,
        'x-github-api-version': '2022-11-28',
      },
    },
  );
  if (!response.ok) {
    throw new Error(`CI base freshness check failed with HTTP ${response.status}.`);
  }
  const branch = await response.json();
  if (branch?.commit?.sha !== baseSha) {
    throw new Error(
      `PR base ${baseRef} advanced from ${baseSha} to ${branch?.commit?.sha ?? '(unknown)'} `
      + 'while CI was running; update the branch and rerun checks on the new test merge.',
    );
  }
}

// A base that advanced after branching normally forces Full CI, because the
// selective plan was derived against an older tree. A documentation-only diff
// is the one exception: the light checks still run on the current test-merge
// tree, and assertBaseCurrent fails the aggregate gate if the base moves again
// while CI runs, so no merge lands on an untested tree. Any non-documentation
// path, a risky migration, an empty diff or an unusable diff keeps Full CI.
export function scopeForPullRequest(diff, baseAdvanced) {
  if (!diff || diff.riskyMigration) return scopeFor(null);
  if (baseAdvanced && !isDocumentationOnly(diff.paths)) return scopeFor(null);
  return scopeFor(diff.paths);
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
  const baseAdvanced = Boolean(diff && diff.ancestor !== CI_BASE_SHA);
  const scope = scopeForPullRequest(diff, baseAdvanced);
  const base = isPr && diff ? CI_BASE_SHA : '';
  const outputs = Object.fromEntries(Object.entries({ ...scope, base })
    .map(([key, value]) => [key, typeof value === 'string' ? value : JSON.stringify(value)]));
  // The App workflow exposes only appPlanKeys as job outputs; iOS selection is
  // planned and gated separately by ios-app.yml.
  validatePlanOutputs(Object.fromEntries(appPlanKeys.map((key) => [key, outputs[key]])), 'app');
  for (const [key, value] of Object.entries(outputs)) {
    const record = key + '=' + value + '\n';
    if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, record);
    else process.stdout.write(record);
  }
  const details = [
    '### CI selection',
    `Run ${GITHUB_RUN_ID ?? 'local'} · Checkout ${markdownCode(tested)}`,
    ...(isPr ? [`PR head ${markdownCode(CI_HEAD_SHA ?? '')} · base ${markdownCode(CI_BASE_SHA ?? '')}`] : []),
    scope.full ? `Full checks (${baseAdvanced ? 'base advanced' : 'full event, unclassified/high-risk changes, or no usable diff'}).` :
      `Selective checks for ${diff.paths.length} changed paths. Unselected jobs have no matching changes.`
      + (baseAdvanced ? ' Base advanced after branching, but the diff is documentation-only, so light checks run on this test merge.' : ''),
    'Selected: ' + (fullChecks.filter((check) => scope[check]).join(', ') || 'documentation and structure')
      + (scope.database_needed ? ', database' : '') + (scope.upgrade_needed ? ', upgrade' : ''),
  ];
  if (process.env.GITHUB_OUTPUT) console.log(details.slice(1).join('\n'));
  appendSummary(details);
}

async function verifyResult() {
  const needs = JSON.parse(process.env.CI_RESULTS ?? '{}');
  const outputs = JSON.parse(process.env.CI_PLAN ?? '{}');
  const expected = expectedJobsForGate(process.env.CI_GATE, outputs);
  if (!plannedJobsPassed(needs, expected)) {
    const results = Object.fromEntries(Object.keys(needs).map((job) => [job, needs[job]?.result ?? 'missing']));
    throw new Error('CI result differs from the plan. Expected jobs: ' + JSON.stringify(expected)
      + '. Actual results: ' + JSON.stringify(results));
  }
  await assertBaseCurrent({
    baseRef: process.env.CI_BASE_REF,
    baseSha: process.env.CI_BASE_SHA,
    repository: process.env.GITHUB_REPOSITORY,
    token: process.env.GITHUB_TOKEN,
  });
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

async function main() {
  switch (process.argv[2]) {
    case 'plan':
      writePlan();
      break;
    case 'result':
      await verifyResult();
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
  main().catch((error) => {
    console.error(error.message);
    process.exitCode = 1;
  });
}
