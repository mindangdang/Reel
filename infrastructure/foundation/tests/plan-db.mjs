// Sprint 1 B-2 Plan backend DB tests (.018): catalog validation,
// both-teammate approval gate, quota of 3 under real concurrent
// connections, CAS, idempotency replay/conflict, existence hiding and
// condition-change exposure stop. Synthetic accounts only; direct SQL
// fixtures stand in for provider-verified state, exactly like the
// other *-db suites. Runs after sprint1-b1-db in local.sh.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {execFileSync, spawn} from 'node:child_process';
import {pgDiagnostic} from './pg-diagnostic.mjs';

const psql = process.env.REEL_TEST_PSQL || 'psql';
const host = process.env.REEL_TEST_PGHOST || '127.0.0.1';
const port = process.env.REEL_TEST_PGPORT || '55322';
const database = process.env.REEL_TEST_PGDATABASE || 'postgres';
assert.match(port, /^[0-9]{2,5}$/);
assert.match(database, /^[a-zA-Z0-9_]+$/);
const args = ['-X', '-h', host, '-p', port, '-U', 'postgres',
  '-d', database, '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose', '-qAt'];
const env = {
  PATH: process.env.PATH,
  PGPASSWORD: process.env.REEL_TEST_PGPASSWORD || 'postgres',
  PGCONNECT_TIMEOUT: '5', PGSSLMODE: 'disable',
  PGOPTIONS: '-c statement_timeout=15000',
};
function run(input, stage = 'statement') {
  try {
    return execFileSync(psql, args, {
      env, input, encoding: 'utf8',
      stdio: ['pipe', 'pipe', 'pipe'], timeout: 20000,
    }).trim();
  } catch (error) {
    throw new Error(pgDiagnostic(stage, error.stderr, error.code));
  }
}
const sql = statement => run(statement + ';\n');
const scalar = sql;
const bool = statement => scalar(statement) === 't';
const uuid = value => {
  assert.match(value, /^[0-9a-f-]{36}$/);
  return `'${value}'::uuid`;
};
let passed = 0;
const check = (name, action) => {
  action();
  passed += 1;
  console.log('PASS plan: ' + name);
};

// Fixture account + live session, the same boundary the other suites
// use. Plan writes require formationAllowed (registered, normal).
function makeAccount({state = 'normal', registered = true} = {}) {
  const id = randomUUID();
  const authId = randomUUID();
  const sessionId = randomUUID();
  sql(`insert into auth.users(id) values (${uuid(authId)})`);
  sql(`insert into auth.sessions(id, user_id)
       values (${uuid(sessionId)}, ${uuid(authId)})`);
  sql(`insert into reel_private.account_guard(principal_id)
       values (${uuid(id)})`);
  sql(`insert into reel_private.user_account(
         id, registration_complete, pass_status, face_status,
         account_state, verified_age, verified_gender)
       values (${uuid(id)}, ${registered}, 'verified', 'verified',
         '${state}', 25, 'female')`);
  sql(`insert into reel_private.auth_identity(auth_user_id, account_id)
       values (${uuid(authId)}, ${uuid(id)})`);
  sql(`insert into reel_private.profile(account_id, nickname)
       values (${uuid(id)}, 'plan-fixture')`);
  sql(`insert into reel_private.consent_record(
         account_id, policy_id, version, granted)
       select ${uuid(id)}, policy_id, version, true
       from reel_private.policy_version where active and required`);
  return {id, authId, sessionId};
}

// Active Team fixture written directly (batch/invitation/acceptance/
// registry), mirroring what team_choose_teammate commits atomically.
function makeTeam(a, b) {
  const teamId = randomUUID();
  const batchId = randomUUID();
  const invitationId = randomUUID();
  const acceptanceId = randomUUID();
  const [low, high] = [a.id, b.id].sort();
  // One transaction: the deferred Team/registry consistency trigger
  // judges the final state at commit.
  sql(`begin;
    insert into reel_private.invite_batch(id, inviter, kind)
      values (${uuid(batchId)}, ${uuid(a.id)}, 'link');
    insert into reel_private.invitation_token(
        invitation_id, issuer, digest, expires_at)
      values (${uuid(invitationId)}, ${uuid(a.id)},
        extensions.digest(convert_to('${invitationId}', 'UTF8'), 'sha256'),
        clock_timestamp() + interval '1 day');
    insert into reel_private.invitation(
        id, batch_id, inviter, kind, channel, state, expires_at)
      values (${uuid(invitationId)}, ${uuid(batchId)}, ${uuid(a.id)},
        'link', 'link_share', 'open',
        clock_timestamp() + interval '1 day');
    insert into reel_private.invite_acceptance(
        id, batch_id, invitation_id, inviter, accepter, state,
        wait_expires_at)
      values (${uuid(acceptanceId)}, ${uuid(batchId)},
        ${uuid(invitationId)}, ${uuid(a.id)}, ${uuid(b.id)}, 'waiting',
        clock_timestamp() + interval '7 days');
    update reel_private.invitation
      set state = 'accepted', acceptance_id = ${uuid(acceptanceId)}
      where id = ${uuid(invitationId)};
    insert into reel_private.team(
        id, inviter, accepter, account_low, account_high,
        source_batch_id, source_acceptance_id)
      values (${uuid(teamId)}, ${uuid(a.id)}, ${uuid(b.id)},
        ${uuid(low)}, ${uuid(high)}, ${uuid(batchId)},
        ${uuid(acceptanceId)});
    update reel_private.invite_acceptance
      set state = 'selected', selected_team_id = ${uuid(teamId)}
      where id = ${uuid(acceptanceId)};
    insert into reel_private.formation_active_team_pair(
        account_low, account_high, team_id)
      values (${uuid(low)}, ${uuid(high)}, ${uuid(teamId)});
    commit`);
  return teamId;
}

function actorSql(account, expression) {
  return `begin; set local role authenticated;
    select set_config('request.jwt.claim.sub', '${account.authId}', true);
    select set_config('request.jwt.claim.role', 'authenticated', true);
    select set_config('request.jwt.claims', jsonb_build_object(
      'sub', '${account.authId}', 'session_id', '${account.sessionId}',
      'role', 'authenticated', 'is_anonymous', false)::text, true);
    select ${expression}; commit;`;
}
const call = (account, expression) =>
  JSON.parse(run(actorSql(account, expression)).split('\n')
    .filter(line => line.startsWith('{')).pop());
function callError(account, expression) {
  try {
    run(actorSql(account, expression));
  } catch (error) {
    return error.message;
  }
  assert.fail('expected RPC error: ' + expression);
}

const day = 24 * 3600 * 1000;
const iso = offsetMs => new Date(Date.now() + offsetMs).toISOString();
const starts = iso(2 * day);
const ends = iso(2 * day + 3 * 3600 * 1000);
const createArgs = (teamId, key, overrides = {}) => {
  const o = {
    codes: `array['coffee','walk']`, starts, ends,
    region: `'마포구'`, anywhere: 'false', gender: 'null', ...overrides,
  };
  return `public.plan_create(${uuid(teamId)}, ${o.codes},
    '${o.starts}'::timestamptz, '${o.ends}'::timestamptz,
    ${o.region}, ${o.anywhere}, ${o.gender}::jsonb, ${uuid(key)})`;
};

const a = makeAccount();
const b = makeAccount();
const outsider = makeAccount();
const teamId = makeTeam(a, b);

let plan;
check('create returns draft DTO with canonical version', () => {
  const result = call(a, createArgs(teamId, randomUUID(), {
    gender: `'{"allowedCompositions":[["male","female"],["female","female"]]}'`,
  }));
  plan = result.data;
  assert.equal(plan.status, 'draft');
  assert.equal(plan.publicationState, 'draft');
  assert.equal(plan.revision, 1);
  assert.deepEqual(plan.version.activityCodes, ['coffee', 'walk']);
  assert.equal(plan.version.regionCode, '마포구');
  assert.equal(plan.version.anywhere, false);
  assert.deepEqual(plan.version.genderCondition, {
    allowedCompositions: [['female', 'female'], ['female', 'male']],
  });
  assert.match(plan.version.digest, /^[0-9a-f]{64}$/);
  assert.equal(plan.approvals.length, 2);
  assert.ok(plan.approvals.every(entry => entry.approved === false));
});

check('catalog, interval, region and gender validation', () => {
  for (const overrides of [
    {codes: `array['free-text']`},
    {codes: `array[]::text[]`},
    {codes: `array['coffee','coffee']`},
    {ends: iso(2 * day + 30 * 60 * 1000)},
    {starts: iso(-day), ends: iso(-day + 3 * 3600 * 1000)},
    {region: `'서울시'`},
    {region: `'seoul-mapo'`},
    {region: `'마포구'`, anywhere: 'true'},
    {region: 'null', anywhere: 'false'},
    {gender: `'{"allowedCompositions":[["female"]]}'`},
    {gender: `'{"allowedCompositions":[]}'`},
    {gender: `'{"allowedCompositions":[["female","alien"]]}'`},
  ]) {
    assert.match(
      callError(a, createArgs(teamId, randomUUID(), overrides)),
      /PT422/, JSON.stringify(overrides));
  }
  const anywhere = call(a, createArgs(teamId, randomUUID(), {
    region: 'null', anywhere: 'true',
  })).data;
  assert.equal(anywhere.version.regionCode, null);
  assert.equal(anywhere.version.anywhere, true);
  assert.equal(anywhere.version.genderCondition, null);
});

check('non-member and unknown plan are indistinguishable PT404', () => {
  assert.match(callError(outsider,
    `public.plan_get(${uuid(plan.planId)})`), /PT404/);
  assert.match(callError(outsider,
    `public.plan_get(${uuid(randomUUID())})`), /PT404/);
  assert.match(callError(outsider,
    createArgs(teamId, randomUUID())), /PT404/);
  assert.match(callError(outsider,
    `public.plan_list_mine(${uuid(teamId)})`), /PT404/);
});

check('publish needs both approvals; intent alone stays awaiting', () => {
  const requested = call(a, `public.plan_publish(
    ${uuid(plan.planId)}, ${uuid(plan.version.versionId)},
    ${uuid(randomUUID())})`).data;
  assert.equal(requested.status, 'draft');
  assert.equal(requested.publicationState, 'awaiting_teammate_approval');
  assert.equal(requested.publishRequestedBy, a.id);
  const approved = call(b, `public.plan_approve(
    ${uuid(plan.planId)}, ${uuid(plan.version.versionId)},
    ${uuid(randomUUID())})`).data;
  assert.equal(approved.status, 'published');
  assert.equal(approved.publicationState, 'published');
  assert.ok(approved.publishedAt);
  assert.equal(approved.expiresAt, approved.version.endsAt);
  plan = approved;
});

check('both approvals without publish intent do not publish', () => {
  const draft = call(a, createArgs(teamId, randomUUID())).data;
  call(a, `public.plan_approve(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`);
  const both = call(b, `public.plan_approve(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`).data;
  assert.equal(both.status, 'draft');
  assert.equal(both.publicationState, 'draft');
  const published = call(b, `public.plan_publish(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`).data;
  assert.equal(published.status, 'published');
});

check('condition change pauses exposure and resets approvals', () => {
  const before = plan;
  const updated = call(b, `public.plan_update(
    ${uuid(plan.planId)}, ${plan.revision}, array['meal'],
    '${iso(3 * day)}'::timestamptz, '${iso(3 * day + 2 * 3600 * 1000)}'::timestamptz,
    '강남구', false, null::jsonb, ${uuid(randomUUID())})`).data;
  assert.equal(updated.status, 'paused');
  assert.equal(updated.publicationState, 'paused');
  assert.equal(updated.publishRequestedBy, null);
  assert.equal(updated.publishedAt, null);
  assert.equal(updated.version.versionNo, before.version.versionNo + 1);
  assert.ok(updated.approvals.every(entry => entry.approved === false));
  // Stale version approval is rejected; old version row is immutable.
  assert.match(callError(a, `public.plan_approve(
    ${uuid(plan.planId)}, ${uuid(before.version.versionId)},
    ${uuid(randomUUID())})`), /PT409/);
  assert.throws(() => sql(
    `update reel_private.plan_version set region_code = '종로구'
     where id = ${uuid(before.version.versionId)}`),
    /23514/);
  plan = updated;
});

check('CAS conflict and idempotency replay/conflict', () => {
  assert.match(callError(a, `public.plan_update(
    ${uuid(plan.planId)}, ${plan.revision + 5}, array['meal'],
    '${iso(3 * day)}'::timestamptz, '${iso(3 * day + 2 * 3600 * 1000)}'::timestamptz,
    '강남구', false, null::jsonb, ${uuid(randomUUID())})`),
    /PT409/);
  const key = randomUUID();
  const first = call(a, createArgs(teamId, key)).data;
  const replay = call(a, createArgs(teamId, key)).data;
  assert.equal(replay.planId, first.planId);
  assert.match(callError(a, createArgs(teamId, key, {
    codes: `array['meal']`,
  })), /PT422/);
  assert.equal(scalar(
    `select count(*) from reel_private.plan where id = ${uuid(first.planId)}`),
    '1');
});

check('pause and close transitions, closed is terminal', () => {
  const draft = call(a, createArgs(teamId, randomUUID())).data;
  call(a, `public.plan_publish(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`);
  const paused = call(b, `public.plan_pause(${uuid(draft.planId)},
    ${uuid(randomUUID())})`).data;
  assert.equal(paused.publishRequestedBy, null);
  assert.equal(paused.publicationState, 'draft');
  const closed = call(a, `public.plan_close(${uuid(draft.planId)},
    ${uuid(randomUUID())})`).data;
  assert.equal(closed.status, 'closed');
  assert.match(callError(a, `public.plan_close(${uuid(draft.planId)},
    ${uuid(randomUUID())})`), /PT409/);
  assert.match(callError(a, `public.plan_update(${uuid(draft.planId)},
    ${closed.revision}, array['meal'],
    '${iso(3 * day)}'::timestamptz, '${iso(3 * day + 2 * 3600 * 1000)}'::timestamptz,
    '강남구', false, null::jsonb, ${uuid(randomUUID())})`),
    /PT409/);
});

check('restricted account cannot write; list_mine is member-only', () => {
  const restricted = makeAccount({state: 'restricted'});
  const peer = makeAccount();
  const restrictedTeam = makeTeam(restricted, peer);
  assert.match(callError(restricted,
    createArgs(restrictedTeam, randomUUID())), /PT403/);
  // Q10 (.047): exit-only pause/close of an existing Plan stay
  // available to the restricted member. Cascade/refund and
  // confirmed-Meeting behavior are meeting-db's contract.
  const exitDraft = call(peer,
    createArgs(restrictedTeam, randomUUID())).data;
  call(peer, `public.plan_publish(${uuid(exitDraft.planId)},
    ${uuid(exitDraft.version.versionId)}, ${uuid(randomUUID())})`);
  assert.equal(call(restricted,
    `public.plan_pause(${uuid(exitDraft.planId)}, ${uuid(randomUUID())})`)
    .data.publishRequestedBy, null);
  assert.equal(call(restricted,
    `public.plan_close(${uuid(exitDraft.planId)}, ${uuid(randomUUID())})`)
    .data.status, 'closed');
  const list = call(a, `public.plan_list_mine(${uuid(teamId)})`).data;
  assert.ok(list.plans.length >= 4);
  assert.ok(list.plans.every(entry => entry.teamId === teamId));
});

check('direct table access is denied and RLS has no policies', () => {
  assert.equal(bool(`select relrowsecurity from pg_class
    where oid = 'reel_private.plan'::regclass`), true);
  assert.equal(scalar(`select count(*) from pg_policies
    where schemaname = 'reel_private'
      and tablename in ('plan', 'plan_version',
        'plan_version_approval', 'activity_catalog')`), '0');
  assert.equal(bool(
    `select not has_table_privilege('authenticated',
       'reel_private.plan', 'select')
     and not has_table_privilege('anon',
       'reel_private.plan_version', 'select')
     and has_function_privilege('authenticated',
       'public.plan_create(uuid,text[],timestamptz,timestamptz,text,boolean,jsonb,uuid)',
       'execute')
     and not has_function_privilege('anon',
       'public.plan_create(uuid,text[],timestamptz,timestamptz,text,boolean,jsonb,uuid)',
       'execute')`), true);
});

check('plan inbox notice is listable only for the teammate', () => {
  const event = scalar(`select id from reel_private.outbox
    where event_type = 'plan.created' and recipient = ${uuid(b.id)}
    order by revision desc limit 1`);
  const destination = scalar(`select aggregate_id
    from reel_private.outbox where id = ${uuid(event)}`);
  assert.equal(bool(`select reel_private.sprint1_inbox_relation(
    ${uuid(b.id)}, 'plan', ${uuid(destination)}, ${uuid(event)})`), true);
  assert.equal(bool(`select reel_private.sprint1_inbox_relation(
    ${uuid(outsider.id)}, 'plan', ${uuid(destination)},
    ${uuid(event)})`), false);
  assert.equal(bool(`select reel_private.sprint1_inbox_relation(
    ${uuid(b.id)}, 'application', ${uuid(destination)},
    ${uuid(event)})`), false);
});

// Quota: fresh team, publish 2, prepare 2 more awaiting the second
// approval, then race the two final approvals on real concurrent
// connections. Exactly one may take the third slot.
const c = makeAccount();
const d = makeAccount();
const quotaTeam = makeTeam(c, d);
function publishPlan() {
  const draft = call(c, createArgs(quotaTeam, randomUUID())).data;
  call(c, `public.plan_publish(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`);
  return draft;
}
const quotaDrafts = [publishPlan(), publishPlan(), publishPlan(),
  publishPlan()];
for (const draft of quotaDrafts.slice(0, 2)) {
  const done = call(d, `public.plan_approve(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`).data;
  assert.equal(done.status, 'published');
}
function concurrentApprove(draft) {
  return new Promise(resolve => {
    const child = spawn(psql, args, {env});
    let out = '';
    let err = '';
    child.stdout.on('data', chunk => { out += chunk; });
    child.stderr.on('data', chunk => { err += chunk; });
    child.on('close', code => resolve({code, out, err}));
    child.stdin.end(actorSql(d, `public.plan_approve(
      ${uuid(draft.planId)}, ${uuid(draft.version.versionId)},
      ${uuid(randomUUID())})`));
  });
}
const race = await Promise.all([
  concurrentApprove(quotaDrafts[2]),
  concurrentApprove(quotaDrafts[3]),
]);
check('concurrent publish race keeps quota at 3', () => {
  const successes = race.filter(entry => entry.code === 0);
  const failures = race.filter(entry => entry.code !== 0);
  assert.equal(successes.length, 1, JSON.stringify(race));
  assert.equal(failures.length, 1);
  assert.match(failures[0].err, /PT409/);
  assert.equal(scalar(`select count(*) from reel_private.plan p
    join reel_private.plan_version v on v.id = p.current_version_id
    where p.team_id = ${uuid(quotaTeam)} and p.status = 'published'
      and p.expires_at > clock_timestamp()
      and v.ends_at > clock_timestamp()`), '3');
});

check('quota boundary: fourth publish rejected until a slot frees', () => {
  const loser = quotaDrafts.slice(2).find(draft =>
    scalar(`select status from reel_private.plan
      where id = ${uuid(draft.planId)}`) !== 'published');
  assert.match(callError(d, `public.plan_approve(${uuid(loser.planId)},
    ${uuid(loser.version.versionId)}, ${uuid(randomUUID())})`),
    /PT409/);
  const winner = quotaDrafts.find(draft =>
    scalar(`select status from reel_private.plan
      where id = ${uuid(draft.planId)}`) === 'published');
  call(c, `public.plan_pause(${uuid(winner.planId)},
    ${uuid(randomUUID())})`);
  const freed = call(d, `public.plan_approve(${uuid(loser.planId)},
    ${uuid(loser.version.versionId)}, ${uuid(randomUUID())})`).data;
  assert.equal(freed.status, 'published');
});

check('lapsed interval projects expired and rejects approval', () => {
  const draft = call(c, createArgs(quotaTeam, randomUUID())).data;
  sql(`alter table reel_private.plan_version
       disable trigger plan_version_immutable`);
  sql(`update reel_private.plan_version
       set starts_at = clock_timestamp() - interval '3 hours',
           ends_at = clock_timestamp() - interval '1 hour'
       where id = ${uuid(draft.version.versionId)}`);
  sql(`alter table reel_private.plan_version
       enable trigger plan_version_immutable`);
  const got = call(c, `public.plan_get(${uuid(draft.planId)})`).data;
  assert.equal(got.status, 'expired');
  assert.equal(got.publicationState, 'expired');
  assert.match(callError(d, `public.plan_approve(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`), /PT409/);
  assert.match(callError(c, `public.plan_publish(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`), /PT409/);
});

check('pause invalidates approvals; republish needs both again', () => {
  const draft = call(c, createArgs(quotaTeam, randomUUID())).data;
  call(c, `public.plan_publish(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`);
  // Free a quota slot first if the team is at the cap.
  const published = scalar(`select count(*) from reel_private.plan
    where team_id = ${uuid(quotaTeam)} and status = 'published'`);
  if (published === '3') {
    const victim = scalar(`select id from reel_private.plan
      where team_id = ${uuid(quotaTeam)} and status = 'published'
      limit 1`);
    call(c, `public.plan_close(${uuid(victim)}, ${uuid(randomUUID())})`);
  }
  const live = call(d, `public.plan_approve(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`).data;
  assert.equal(live.status, 'published');
  const paused = call(d, `public.plan_pause(${uuid(draft.planId)},
    ${uuid(randomUUID())})`).data;
  assert.ok(paused.approvals.every(entry => entry.approved === false));
  const solo = call(c, `public.plan_publish(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`).data;
  assert.equal(solo.status, 'paused');
  assert.equal(solo.publicationState, 'awaiting_teammate_approval');
  const again = call(d, `public.plan_approve(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`).data;
  assert.equal(again.status, 'published');
});

check('retired catalog code cannot newly publish', () => {
  const draft = call(a, createArgs(teamId, randomUUID(), {
    codes: `array['photo']`,
  })).data;
  sql(`update reel_private.activity_catalog set active = false
       where code = 'photo'`);
  try {
    call(a, `public.plan_publish(${uuid(draft.planId)},
      ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`);
    assert.match(callError(b, `public.plan_approve(${uuid(draft.planId)},
      ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`), /PT409/);
  } finally {
    sql(`update reel_private.activity_catalog set active = true
         where code = 'photo'`);
  }
});

check('expired plan update revives as draft with fresh approvals', () => {
  const draft = call(a, createArgs(teamId, randomUUID())).data;
  sql(`alter table reel_private.plan_version
       disable trigger plan_version_immutable`);
  sql(`update reel_private.plan_version
       set starts_at = clock_timestamp() - interval '3 hours',
           ends_at = clock_timestamp() - interval '1 hour'
       where id = ${uuid(draft.version.versionId)}`);
  sql(`alter table reel_private.plan_version
       enable trigger plan_version_immutable`);
  const revived = call(a, `public.plan_update(${uuid(draft.planId)},
    ${draft.revision}, array['coffee'],
    '${iso(4 * day)}'::timestamptz,
    '${iso(4 * day + 2 * 3600 * 1000)}'::timestamptz,
    '마포구', false, null::jsonb, ${uuid(randomUUID())})`).data;
  assert.equal(revived.status, 'draft');
  assert.ok(revived.approvals.every(entry => entry.approved === false));
});

console.log(`plan-db PASS (${passed} checks)`);
