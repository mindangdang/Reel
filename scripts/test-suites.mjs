import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { copyFileSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { get } from 'node:http';
import { createServer } from 'node:net';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { applyLocalMigrations, failureDiagnostic, projectRoot, runDatabase } from './local-db.mjs';
import { prepareTestIdentity, verifiedTestStack } from './test-stack.mjs';
import { configurations, cutoffs, selectNames, shardNames } from './test-suite-catalog.mjs';
import { suiteReporter } from './test-suite-report.mjs';

const integration = 'frontend/tests/integration/';

// Resolve the stack by the temporary working directory, even if a developer selected another stack.
delete process.env.SUPABASE_STACK;
const env = { ...process.env, SUPABASE_EXPERIMENTAL_STACK: '1' };
let interruption;
let activeChild;

for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => {
    interruption ??= signal;
    activeChild?.kill(signal);
  });
}

function checkInterrupted() {
  if (interruption) throw Object.assign(new Error('Test run interrupted by ' + interruption), { signal: interruption });
}

async function allocatePorts(count) {
  const reservations = [];
  try {
    for (let index = 0; index < count; index += 1) {
      const server = createServer();
      await new Promise((resolve, reject) => {
        server.once('error', reject);
        server.listen(0, '127.0.0.1', resolve);
      });
      reservations.push(server);
    }
    return reservations.map((server) => {
      const address = server.address();
      if (!address || typeof address === 'string') throw new Error('Could not reserve a disposable test port.');
      return String(address.port);
    });
  } finally {
    await Promise.all(reservations.map((server) => new Promise((resolve) => server.close(resolve))));
  }
}

async function command(executable, args, { cleanup = false, ...options } = {}) {
  if (!cleanup) checkInterrupted();
  const child = spawn(executable, args, { cwd: projectRoot, env, stdio: 'inherit', ...options });
  if (!cleanup) activeChild = child;
  try {
    const [code, signal] = await once(child, 'close');
    if (code !== 0) throw Object.assign(new Error(`${executable} failed (${signal ?? code}).`), { status: code, signal });
  } finally {
    if (!cleanup) activeChild = undefined;
  }
}

function stackFiles() {
  const options = { cwd: projectRoot, encoding: 'utf8' };
  const tracked = execFileSync('git', ['ls-files', '-z', '--', 'infrastructure/supabase'], options);
  const newFixturesAndMigrations = execFileSync('git', ['ls-files', '-z', '--other', '--exclude-standard',
    '--', 'infrastructure/supabase/migrations/*.sql', 'infrastructure/supabase/fixtures/', 'infrastructure/supabase/functions/'], options);
  return (tracked + newFixturesAndMigrations).split('\0').filter((file) =>
    /^infrastructure\/supabase\/(?:config\.toml$|supabase\.lock$|(?:fixtures|functions|migrations)\/)/.test(file)
    && !file.split('/').some((part) => part.startsWith('.env')));
}

function supabase({ workdir, id }, args, cleanup = false) {
  return command('npm', ['exec', '--yes', '--package=supabase@3.5.0', '--',
    'supabase', ...args, ...(id ? ['--stack', id] : []), '--workdir', workdir],
  { stdio: ['ignore', 'ignore', 'inherit'], cleanup });
}

function copyStackFiles(root, accepts) {
  for (const file of stackFiles()) {
    if (!accepts(file)) continue;
    const source = join(projectRoot, file);
    if (!lstatSync(source, { throwIfNoEntry: false })?.isFile()) continue;
    const target = join(root, file);
    mkdirSync(dirname(target), { recursive: true });
    copyFileSync(source, target);
  }
}

const versionOf = (file) => file.match(/\/migrations\/(\d+)_/)?.[1];

function prepareStack(root, ports, version = '999999999999') {
  copyStackFiles(root, (file) => !versionOf(file) || versionOf(file) <= version);
  writeFileSync(join(root, 'owner'), projectRoot, { mode: 0o600 });
  const config = join(root, 'infrastructure/supabase/config.toml');
  const contents = readFileSync(config, 'utf8').replace(
    /^(port\s*=\s*)5432([123])$/gm, (_, assignment, index) => assignment + ports[Number(index) - 1],
  );
  writeFileSync(config, contents);
}

async function startTestStack(fixture, version, stage) {
  for (let attempt = 1; ; attempt++) {
    stage('prepare stack');
    checkInterrupted();
    const ports = await allocatePorts(3);
    checkInterrupted();
    // The native Edge Runtime cannot read projects under /tmp on Linux.
    const prefix = fixture === 'upgrade' ? '.find-friend-upgrade-' : '.find-friend-test-';
    const root = mkdtempSync(join(realpathSync(homedir()), prefix));
    const workdir = join(root, 'infrastructure');
    let installed = false;
    try {
      prepareStack(root, ports, version);
      const identity = prepareTestIdentity(workdir, ports, fixture);
      stage('native runtime install');
      runDatabase('install', { workdir });
      installed = true;
      stage('start stack and apply migrations');
      runDatabase('start', { workdir });
      stage('verify stack identity');
      const stack = verifiedTestStack({ ...identity, fixturesLoaded: false });
      return { root, identity, stack };
    } catch (error) {
      try {
        if (installed) await supabase({ workdir }, ['stack', 'destroy', '--yes'], true);
      } finally {
        rmSync(root, { recursive: true, force: true });
      }
      // A socket may be claimed while CLI startup is taking over the reserved ports.
      if (attempt >= 3 || !/address already in use|EADDRINUSE/i.test(error.message)) throw error;
      console.warn('A reserved test port was claimed during startup. Retrying with fresh ports.');
    }
  }
}

async function destroyTestStack(root, target) {
  try {
    await supabase(target, ['stack', 'destroy', '--yes'], true);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

async function verifyUpgrade(label, version, explain, stage) {
  const { root, stack } = await startTestStack('upgrade', version, stage);
  let failed = false;
  try {
    const psql = (input) => execFileSync('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose'], {
      input, encoding: 'utf8', env: stack.pgEnv,
    }).trim();
    stage('load historical fixtures', integration + 'group-history-fixture.sql');
    psql(readFileSync(join(projectRoot, integration, 'group-history-fixture.sql'), 'utf8'));
    stage('load version fixtures');
    const friendGroups = label !== 'v10';
    const exchange = version >= '202612090086';
    const fixture = readFileSync(join(projectRoot, integration, 'friend-group-upgrade.sql'), 'utf8');
    const [baseFixtures, groupFixtures, exchangeFixtures] = fixture.split(/^-- V11(?:\.1)? fixture follows\.$/m);
    psql(baseFixtures + (friendGroups ? groupFixtures : '') + (exchange ? exchangeFixtures : ''));
    const tables = ['auth.users', 'public.private_user_data', 'public.deposits', 'public.payment_transactions', 'public.profiles', 'public.groups', 'public.group_members', 'public.messages',
      'app_private.experience_members', 'app_private.experience_finance', 'app_private.experience_attendance'];
    if (friendGroups) tables.push('app_private.friend_group_matches', 'app_private.friend_group_offers',
      'app_private.friend_group_queue', 'app_private.friend_group_activities',
      'app_private.friend_group_ballots', 'app_private.friend_points');
    if (exchange) tables.push('app_private.program_exchange_plans');
    if (version >= '202612100097') {
      psql(`insert into app_private.v12_payments(proposal,person,version,policy_version,channel_mode,store_id,channel_key,
        transaction_id,state,pending_until,paid_at,returned_at,provider_at,refund_reason,retry_count,next_attempt)
        values('60000000-0000-4000-8000-000000000070','10000000-0000-4000-8000-000000000001',1,
          'old-policy','LIVE','fixture-store','fixture-channel','old-payment','REFUNDED',statement_timestamp(),
          statement_timestamp()-interval '1 day',statement_timestamp()-interval '1 hour',statement_timestamp()-interval '1 hour',
          'ATTENDED',3,null)`);
      tables.push('app_private.v12_payments');
    }
    if (version >= '202612120113') {
      psql(`insert into app_private.socialing_units(id,owner,paired,activity,district,purpose,state,joined_at,expires_at)
        values('60000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000001',false,
          'boardgame','마포구','friend','WAITING',statement_timestamp(),statement_timestamp()+interval '7 days');
        insert into app_private.socialing_preferences(unit,uid,version,windows,formats,genders,budget)
        values('60000000-0000-4000-8000-000000000071','10000000-0000-4000-8000-000000000001',1,
          tstzmultirange(tstzrange(statement_timestamp()+interval '1 day',statement_timestamp()+interval '2 days','[)')),
          array['1+1+1+1'],array['여성','남성'],20000);`);
      tables.push('app_private.socialing_units', 'app_private.socialing_preferences');
    }
    if (label === 'v13.1') {
      psql(readFileSync(join(projectRoot, integration, 'pre-upgrade-intent.sql'), 'utf8'));
      tables.push('app_private.user_intents', 'app_private.user_intent_activities');
    }
    if (label === 'v13.2' || label === 'v13.2.1') {
      psql(`insert into public.reports(id,reporter,target_user,reason,created_at) values
        ('60000000-0000-4000-8000-000000000072','10000000-0000-4000-8000-000000000001',
        '10000000-0000-4000-8000-000000000002','기존 신고 보존 검증',statement_timestamp());`);
      tables.push('public.reports');
    }
    if (version >= '202612150139') {
      psql(`insert into app_private.v15_searches(unit,description)
        values('60000000-0000-4000-8000-000000000071','기존 팀 신청 보존');
        insert into app_private.v15_rounds(id,opened_at,deadline,closed_at,synthetic)
        values('60000000-0000-4000-8000-000000000073',now()-interval '2 days',now()-interval '1 day',now()-interval '1 day',true);
        insert into app_private.v15_round_teams(round,unit,component,released_at,outcome)
        values('60000000-0000-4000-8000-000000000073','60000000-0000-4000-8000-000000000071',1,now()-interval '1 day','UNASSIGNED');
        insert into app_private.v15_responses(round,unit,uid,choices,submitted)
        values('60000000-0000-4000-8000-000000000073','60000000-0000-4000-8000-000000000071',
          '10000000-0000-4000-8000-000000000001','{}',true);`);
      tables.push('app_private.v15_searches', 'app_private.v15_rounds', 'app_private.v15_round_teams', 'app_private.v15_responses');
    }
    if (version >= '202612150144') {
      psql(readFileSync(join(projectRoot, integration, 'v16-upgrade-fixture.sql'), 'utf8'));
      tables.push('app_private.socialing_shares', 'app_private.v16_moments', 'app_private.v16_moment_reactions',
        'app_private.v16_group_notification_preferences', 'app_private.v16_group_push_jobs', 'app_private.v16_group_push_events');
    }
    if (version >= '202612160151') {
      // V17.1 retires new creation only: every pre-existing legacy record
      // below must survive the upgrade byte-for-byte.
      psql(`insert into app_private.v7_preferences(user_id,discoverable,other_activities)
          values('10000000-0000-4000-8000-000000000001',true,false);
        insert into app_private.v82_saved_people(owner,peer)
          values('10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002');
        insert into app_private.availability_windows(user_id,scope,starts_at,ends_at,budget)
          values('10000000-0000-4000-8000-000000000001','friends',
            statement_timestamp()+interval '1 day',statement_timestamp()+interval '1 day 2 hours',20000);
        insert into app_private.social_stories(user_id,text,scope,created_at,expires_at)
          values('10000000-0000-4000-8000-000000000001','기존 스토리 보존 검증','all',
            statement_timestamp(),statement_timestamp()+interval '24 hours');
        insert into app_private.group_recruitment_settings(group_id,status,activity_ids,area)
          values('20000000-0000-4000-8000-000000000004','OPEN',array['coffee'],'마포구');
        insert into app_private.group_join_applications(id,group_id,applicant_id,message,created_at,expires_at)
          values('60000000-0000-4000-8000-000000000074','20000000-0000-4000-8000-000000000004',
            '10000000-0000-4000-8000-000000000002','기존 신청 보존 검증',
            statement_timestamp(),statement_timestamp()+interval '7 days');
        insert into app_private.v7_market_campaigns(region,activity,slot,enabled)
          values('seoul-northwest','coffee','weekend',true) on conflict do nothing;
        insert into app_private.v7_market_wait(id,user_id,region,activity,slot)
          values('60000000-0000-4000-8000-000000000075','10000000-0000-4000-8000-000000000001',
            'seoul-northwest','coffee','weekend');`);
      tables.push('app_private.v7_preferences', 'app_private.v82_saved_people',
        'app_private.availability_windows', 'app_private.social_stories',
        'app_private.group_recruitment_settings', 'app_private.group_join_applications',
        'app_private.v7_market_wait');
    }
    const addedColumns = {
      'app_private.user_intents': ['legacy'],
      'public.private_user_data': ['social_mode', 'accepting_invites'],
      'app_private.v12_payments': ['lease_expires_at'],
      'app_private.friend_group_matches': ['activation_v113','created_at','replacements'],
      'app_private.friend_group_queue': ['disclosure_at','respond_by','reminder_at', ...(version < '202612090083' ? ['interests'] : [])],
      'app_private.friend_group_activities': ['deposit_required','system_template','closes_at','experience_match','direct_estimate',
        ...(version < '202612090085' ? ['cost_note','quorum_notified'] : [])],
      'app_private.friend_group_ballots': version < '202612090085' ? ['absent','peers'] : [],
      'app_private.friend_points': ['source','synthetic',...(version < '202612090084' ? ['moderation_report','adjustment_note'] : [])],
      'app_private.friend_group_offers': ['review_choice'],
      'app_private.socialing_units': ['rematched_at'],
      'app_private.socialing_preferences': ['relationship_intent', 'submitted_windows'],
      'app_private.v15_searches': ['requested_at'],
      'app_private.v15_round_teams': ['reconsider_until', 'reconsider_edges'],
      'app_private.v15_responses': ['rematch_cost', 'rematch_wait_hours'],
    };
    if (version < '202612130119') {
      tables.splice(tables.indexOf('public.private_user_data'), 1);
    }
    const columns = (table) => (addedColumns[table] ?? []).map((name) => `'${name}'`).join(',');
    const snapshot = () => tables.map((table) => psql(`select count(*)||':'||md5(string_agg(row,row order by row)) from
      (select (to_jsonb(t)-array[${columns(table)}]::text[])::text row from ${table} t) s;`));
    stage('snapshot historical rows');
    const before = snapshot();
    assert.ok(before.every(Boolean), 'Historical tables must contain fixture data');
    if (label === 'v13.2') {
      psql(`insert into app_private.friend_group_queue
        select (jsonb_populate_record(null::app_private.friend_group_queue, to_jsonb(q) || jsonb_build_object(
          'uid','10000000-0000-4000-8000-000000000030','state','WAITING','match',null))).*
        from app_private.friend_group_queue q where uid='10000000-0000-4000-8000-000000000001';`);
    }
    const plans = explain && readFileSync(join(projectRoot, integration, 'friend-group-plans.sql'), 'utf8');
    if (plans) console.log('V11.2 execution plans\n' + psql(plans));
    stage('apply forward migrations');
    const pending = stackFiles().filter((file) => versionOf(file) > version);
    copyStackFiles(root, (file) => pending.includes(file));
    assert.equal(applyLocalMigrations(stack.target), pending.length);
    stage('verify migration idempotence');
    assert.equal(applyLocalMigrations(stack.target), 0);
    stage('verify legacy catalog', integration + 'legacy-catalog.sql');
    psql(readFileSync(join(projectRoot, integration, 'legacy-catalog.sql'), 'utf8'));
    if (label === 'v13.2') {
      assert.equal(psql(`delete from app_private.friend_group_queue
        where uid='10000000-0000-4000-8000-000000000030' and state='IDLE' returning state;`), 'IDLE');
    }
    if (label === 'v13.2' || version >= '202612160151') {
      psql(readFileSync(join(projectRoot, integration, 'legacy-api.sql'), 'utf8'));
    }
    stage('verify preserved rows');
    assert.deepEqual(snapshot(), before);
    if (version >= '202612120113') {
      assert.equal(psql(`select submitted_windows is null from app_private.socialing_preferences
        where unit='60000000-0000-4000-8000-000000000071';`), 't');
    }
    if (label === 'v15.0') {
      assert.equal(psql(`select enabled from app_private.v16_moment_policy where singleton`), 'f');
    }
    if (plans) console.log('Current execution plans\n' + psql(plans.replace(/^select 'Waiting queue';[\s\S]*?(?=^select 'Point ledger';)/m, '')));
    process.stdout.write(`PASS ${label.toUpperCase()} → current, ${pending.length} migrations, ${tables.length} preserved tables, no second application\n`);
  } catch (error) {
    failed = true;
    throw error;
  } finally {
    if (!failed) stage('destroy stack');
    await destroyTestStack(root, stack.target);
  }
}

async function waitForExpo(url, web) {
  for (let attempt = 0; attempt < 120; attempt++) {
    checkInterrupted();
    if (web.exitCode !== null || web.signalCode !== null) throw new Error('Expo exited before it was ready.');
    const status = await new Promise((resolve) => {
      const request = get(url + '/status', { agent: false, signal: AbortSignal.timeout(5_000) }, (response) => {
        let body = '';
        response.setEncoding('utf8');
        response.on('data', (chunk) => { body += chunk; });
        response.once('end', () => resolve(response.statusCode === 200 && body));
        response.once('error', () => resolve(false));
      });
      request.once('error', () => resolve(false));
    });
    if (status === 'packager-status:running') return;
    await delay(1_000);
  }
  throw new Error('Expo did not become ready.');
}

function runSql(pgEnv, ...files) {
  const input = files.map((file) => readFileSync(join(projectRoot, file), 'utf8')).join('\n');
  try {
    execFileSync('psql', ['-X', '-q', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose'], {
      input, env: pgEnv,
      stdio: ['pipe', 'inherit', 'pipe'],
    });
  } catch (error) {
    const diagnostic = failureDiagnostic(error);
    if (diagnostic) console.error(diagnostic.trim());
    throw Object.assign(new Error('SQL test command failed.'), { status: error.status, stderr: error.stderr, code: error.code });
  }
}

function loadTestFixtures(identity, pgEnv) {
  const input = identity.fixture === 'e2e' ? `
    insert into app_private.local_fixture_authorization(singleton) values(true);
    update app_private.runtime set mock=true;
  ` : readFileSync(join(projectRoot, integration, 'group-history-fixture.sql'), 'utf8');
  execFileSync('psql', ['-X', '-q', '-v', 'ON_ERROR_STOP=1', '--single-transaction', '-f', '-'], {
    input, env: pgEnv,
    stdio: ['pipe', 'inherit', 'inherit'],
  });
  verifiedTestStack(identity);
}

async function run(kind, names, extra, report) {
  let testStack;
  let web;
  let webExited;
  let failures = 0;
  try {
    const setupError = await report.measure('stack setup', async (stage) => {
      testStack = await startTestStack(kind === 'e2e' ? 'e2e' : 'history', undefined, stage);
      const { identity, stack } = testStack;
      stage('load fixtures');
      loadTestFixtures(identity, stack.pgEnv);
      if (kind !== 'e2e') {
        stage('verify catalog and retired RPCs');
        runSql(stack.pgEnv, integration + 'legacy-catalog.sql', integration + 'legacy-api.sql');
      }
    });
    if (setupError) throw setupError;

    const { identity, stack } = testStack;
    const testEnv = { ...env, DONGNE_TEST_STACK_DIR: identity.workdir, DONGNE_TEST_RUN_ID: identity.runId };
    if (kind === 'legacy') {
      console.log('PASS fresh DB catalog and authenticated retired RPC rejection');
      const error = await report.measure('legacy', async (stage) => {
        stage('test', integration + 'legacy-fixtures.mjs');
        await command(process.execPath, [integration + 'legacy-fixtures.mjs'], { env: testEnv });
      });
      if (error) throw error;
      return;
    }

    if (kind === 'e2e') {
      const error = await report.measure('Expo setup', async (stage) => {
        stage('start Expo');
        const [webPort] = await allocatePorts(1);
        const url = 'http://127.0.0.1:' + webPort;
        testEnv.DONGNE_E2E_URL = url;
        web = spawn(process.execPath, [join(projectRoot, 'node_modules/expo/bin/cli'), 'start',
          '--web', '--host', 'localhost', '--port', webPort, '--max-workers', '2'], {
          cwd: join(projectRoot, 'frontend'), stdio: ['ignore', 'inherit', 'inherit'],
          env: { ...env, CI: 'true', EXPO_NO_DOTENV: '1',
            EXPO_PUBLIC_DEPLOYMENT_ENV: 'local',
            EXPO_PUBLIC_SUPABASE_URL: stack.env.API_URL, EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY: stack.env.PUBLISHABLE_KEY,
            EXPO_PUBLIC_DONGNE_DEV_SUPABASE_URL: stack.env.API_URL, EXPO_PUBLIC_DONGNE_DEV_SUPABASE_KEY: stack.env.PUBLISHABLE_KEY,
            EXPO_PUBLIC_DONGNE_DEV_APP_MODE: 'mock' },
        });
        webExited = once(web, 'close');
        await Promise.race([
          waitForExpo(url, web),
          webExited.then(() => { throw new Error('Expo exited before it was ready.'); }),
        ]);
      });
      if (error) throw error;
    }

    for (const [index, name] of names.entries()) {
      console.log(`\n[${kind}] ${name}`);
      let ready = false;
      const error = await report.measure(name, async (stage) => {
        stage('verify suite can start');
        checkInterrupted();
        if (index) {
          stage('verify stack identity before reset');
          verifiedTestStack({ ...identity, fixturesLoaded: false });
          stage('reset and reapply migrations');
          await supabase(stack.target, ['db', 'reset', '--local']);
          stage('reload fixtures');
          const resetStack = verifiedTestStack({ ...identity, fixturesLoaded: false });
          loadTestFixtures(identity, resetStack.pgEnv);
        }
        ready = true;
        const suite = configurations[kind][name];
        stage('test', typeof suite === 'string' ? suite : suite.find((arg) => /^(frontend\/tests|ios\/tests)\//.test(arg)));
        if (typeof suite === 'string') runSql(verifiedTestStack(identity).pgEnv, suite);
        else await command(process.execPath, [...suite, ...extra], { env: testEnv });
      });
      // A failed reset invalidates the shared stack for the remaining suites.
      if (interruption) checkInterrupted();
      if (error && !ready) throw error;
      if (error) failures++;
    }
    if (failures) throw new Error(`${failures}/${names.length} ${kind} suites failed.`);
  } finally {
    if (testStack) {
      const error = await report.measure('stack cleanup', async (stage) => {
        try {
          if (web) {
            stage('stop Expo');
            web.kill();
            await webExited;
          }
        } finally {
          stage('destroy stack');
          await destroyTestStack(testStack.root, testStack.stack.target);
        }
      });
      if (error) throw error;
    }
  }
}

async function main() {
  const [kind, ...selection] = process.argv.slice(2);
  if (!Object.hasOwn(configurations, kind) && kind !== 'upgrade' && kind !== 'legacy') {
    throw new Error('Choose database, e2e, native, benchmark, upgrade or legacy.');
  }
  if (kind === 'legacy' && selection.length) throw new Error('Legacy does not accept suite targets.');
  const available = kind === 'upgrade' ? cutoffs.map(([label]) => label) : Object.keys(configurations[kind] ?? {});
  if (selection.length === 1 && selection[0] === '--list' && available.length) {
    console.log(available.join('\n'));
    return;
  }
  if (selection[0] === '--shard' && selection.length !== 2) throw new Error('Pass exactly one shard index.');
  const shard = selection[0] === '--shard' ? selection[1] : undefined;
  const explain = kind === 'upgrade' && selection.length === 1 && selection[0] === '--plans';
  const command = reproductionCommand(kind, selection);
  if (kind === 'benchmark' && (!selection.length || selection[0].startsWith('--'))) selection.unshift('people-search');
  const extra = kind === 'benchmark' ? selection.splice(1) : [];
  const names = shard ? shardNames(kind, shard)
    : kind === 'legacy' ? ['legacy'] : selectNames(kind, explain ? [] : selection);
  const scope = shard ? 'Full CI shard ' + shard : !selection.length || explain ? 'all suites' : 'selected suites';
  const report = suiteReporter(kind, names, { scope, command });
  try {
    if (kind !== 'upgrade') return await run(kind, names, extra, report);
    let failures = 0;
    const versions = new Map(cutoffs);
    for (const label of names) {
      const error = await report.measure(label, (stage) =>
        verifyUpgrade(label, versions.get(label), explain && label === 'v11.2', stage));
      if (interruption) checkInterrupted();
      if (error) failures++;
    }
    if (failures) throw new Error(`${failures}/${names.length} upgrade suites failed.`);
  } finally {
    report.finish();
  }
}

function reproductionCommand(kind, selection) {
  // Benchmark flags are free-form; they are not needed in CI reports.
  return ['node', 'scripts/test-suites.mjs', kind, ...(kind === 'benchmark' ? [] : selection)].join(' ');
}

main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
