// Real isolated PostgreSQL R2-C team profile/condition tests. Synthetic accounts
// only; token/phone/key arguments use psql extended-protocol bindings or
// validated UUID literals in the error-capturing attempt() wrapper.
import assert from 'node:assert/strict';
import {randomUUID, randomBytes, createHash, randomInt} from 'node:crypto';
import {execFileSync, spawn} from 'node:child_process';
import {setTimeout as delay} from 'node:timers/promises';
import {pgDiagnostic} from './pg-diagnostic.mjs';

const psql = process.env.REEL_TEST_PSQL || 'psql';
const port = process.env.REEL_TEST_PGPORT || '55322';
const database = process.env.REEL_TEST_PGDATABASE || 'postgres';
assert.match(port, /^[0-9]{2,5}$/);
assert.match(database, /^[a-zA-Z0-9_]+$/);
const args = ['-X', '-h', '127.0.0.1', '-p', port, '-U', 'postgres',
  '-d', database, '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose', '-qAt'];
const env = {
  PATH: process.env.PATH,
  PGPASSWORD: 'postgres',
  PGCONNECT_TIMEOUT: '5', PGSSLMODE: 'disable',
  PGOPTIONS: '-c statement_timeout=15000',
};
const q = (statement, params = []) => {
  assert.ok(params.every(p => typeof p === 'string' &&
    /^[a-zA-Z0-9_+.-]+$/.test(p)), 'unsafe fixture parameter');
  return params.length
    ? statement + '\n\\bind ' + params.join(' ') + '\n\\g\n'
    : statement + ';\n';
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
const sql = (statement, params = []) => run(q(statement, params));
const scalar = sql;
const bool = (statement, params = []) => scalar(statement, params) === 't';
const json = (statement, params = []) => JSON.parse(scalar(statement, params));
const id = () => randomUUID();
const key = () => randomUUID();
const secretKey = randomBytes(32).toString('hex');
const phoneBase = randomInt(10000000, 89999999);
const syntheticPhone = offset => '+8210' + String(phoneBase + offset).padStart(8, '0');
let phoneOffset = 100;
const nextPhone = () => syntheticPhone(phoneOffset++);
const check = (name, action) => Promise.resolve().then(action)
  .then(() => console.log('PASS team: ' + name));
const uuidLiteral = value => {
  assert.match(value, /^[0-9a-f-]{36}$/);
  return `'${value}'::uuid`;
};

function claimsPrefix(account) {
  if (!account) {
    return `begin;\nset local role anon;\ndo $$ begin
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', 'anon', true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('role', 'anon', 'is_anonymous', true)::text, true);
end $$;\n`;
  }
  return `begin;\nset local role authenticated;\ndo $$ begin
  perform set_config('request.jwt.claim.sub', '${account.authId}', true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', '${account.authId}', 'session_id', '${account.sessionId}',
    'role', 'authenticated', 'is_anonymous', false)::text, true);
end $$;\n`;
}
function rpc(account, expression, params = []) {
  const statement = `select jsonb_build_object(
    'envelope', (${expression}),
    'status', current_setting('response.status', true))`;
  const result = JSON.parse(run(claimsPrefix(account) + q(statement, params) + 'commit;\n'));
  assert.ok(result.envelope.data, 'RPC returned error envelope');
  return result.envelope.data;
}
// Capture SQLSTATE + message code, which the diagnostic wrapper hides.
// The expression is built only from validated UUID literals. A raised
// error rolls back to the DO-block savepoint, mirroring the whole-RPC
// rollback a real caller would observe.
function attempt(account, expression) {
  const input = claimsPrefix(account) + `create temp table _attempt(v jsonb);
do $$ declare r jsonb; begin
  begin
    r := (${expression});
    insert into _attempt values (jsonb_build_object('ok', true, 'result', r));
  exception when others then
    insert into _attempt values (jsonb_build_object(
      'ok', false, 'sqlstate', sqlstate, 'message', sqlerrm));
  end;
end $$;
select v from _attempt;
commit;\n`;
  return JSON.parse(run(input));
}
function attemptData(account, expression) {
  const result = attempt(account, expression);
  assert.equal(result.ok, true,
    'expected success, got ' + result.sqlstate + ' ' + result.message);
  assert.ok(result.result.data, 'RPC returned error envelope');
  return result.result.data;
}
function attemptError(account, expression, sqlstate, message) {
  const result = attempt(account, expression);
  assert.equal(result.ok, false, 'expected SQL error ' + sqlstate);
  assert.equal(result.sqlstate, sqlstate);
  if (message) assert.equal(result.message, message);
  return result;
}
function expectSqlState(action, state) {
  try {
    action();
  } catch (error) {
    assert.ok(String(error.message).includes('SQLSTATE=' + state),
      'expected SQLSTATE ' + state + ', got ' + String(error.message));
    return;
  }
  assert.fail('expected SQLSTATE ' + state);
}

function session(name) {
  const child = spawn(psql, args, {
    env: {...env, PGAPPNAME: name}, stdio: ['pipe', 'pipe', 'pipe'],
  });
  let buffer = '', finished = false, waiter, stderr = '';
  const done = new Promise((resolve, reject) => {
    child.on('error', () => reject(new Error('local psql launch failed')));
    child.on('close', code => {
      finished = true;
      const failure = new Error(pgDiagnostic('transaction', stderr));
      if (waiter) waiter.reject(failure);
      code === 0 ? resolve() : reject(failure);
      stderr = '';
    });
  });
  child.stderr.setEncoding('utf8');
  child.stderr.on('data', chunk => { stderr = (stderr + chunk).slice(-16384); });
  done.catch(() => {});
  child.stdout.on('data', chunk => {
    buffer += chunk;
    if (waiter && buffer.includes('\n' + waiter.marker + '\n')) {
      const result = buffer.slice(0, buffer.indexOf('\n' + waiter.marker + '\n')).trim();
      buffer = '';
      const current = waiter; waiter = undefined; current.resolve(result);
    } else if (waiter && buffer === waiter.marker + '\n') {
      buffer = '';
      const current = waiter; waiter = undefined; current.resolve('');
    }
  });
  return {
    send(statement, params = []) {
      assert.ok(!waiter && !finished, 'session not available');
      const marker = 'done_' + id().replaceAll('-', '');
      return new Promise((resolve, reject) => {
        waiter = {marker, resolve, reject};
        child.stdin.write(q(statement, params) + '\\echo ' + marker + '\n');
      });
    },
    async close() {
      try { child.stdin.end(); await done; } catch { /* expected SQL error */ }
    },
  };
}
async function actorSession(name, account) {
  const s = session(name);
  await s.send('begin');
  await s.send('set local role authenticated');
  await s.send(`do $$ begin
    perform set_config('request.jwt.claim.sub', '${account.authId}', true);
    perform set_config('request.jwt.claim.role', 'authenticated', true);
    perform set_config('request.jwt.claims', jsonb_build_object(
      'sub', '${account.authId}', 'session_id', '${account.sessionId}',
      'role', 'authenticated', 'is_anonymous', false)::text, true);
  end $$`);
  return s;
}
async function blocked(name) {
  for (let i = 0; i < 100; i++) {
    if (bool(`select exists(select 1 from pg_stat_activity
      where application_name=$1 and wait_event_type='Lock')`, [name])) return;
    await delay(30);
  }
  throw new Error('second connection did not reach lock barrier');
}

let accountSeq = 0;
function makeAccount(nickname, options = {}) {
  const account = {
    id: id(), authId: id(), sessionId: id(),
    nickname: nickname + (++accountSeq),
    phone: options.phone || null,
  };
  sql(`insert into auth.users(id) values ('${account.authId}');
    insert into auth.sessions(id,user_id) values ('${account.sessionId}','${account.authId}');
    insert into reel_private.account_guard(principal_id) values ('${account.id}');
    insert into reel_private.user_account(
      id, registration_complete, account_state, pass_status,
      verified_age, verified_gender)
    values ('${account.id}', ${options.registration === false ? 'false' : 'true'},
      '${options.state || 'normal'}', '${options.pass || 'not_started'}',
      ${options.verifiedAge ?? 'null'},
      ${options.verifiedGender ? `'${options.verifiedGender}'` : 'null'});
    insert into reel_private.auth_identity(auth_user_id,account_id)
      values ('${account.authId}','${account.id}');
    insert into reel_private.profile(
      account_id,nickname,intro,region,candidate_photo_disclosure,
      declared_age,declared_gender)
    values ('${account.id}','${account.nickname}','synthetic intro','Mapo',
      ${options.candidateDisclosure === false ? 'false' : 'true'},
      ${options.declaredAge ?? 'null'},
      ${options.declaredGender ? `'${options.declaredGender}'` : 'null'})`);
  if (account.phone) {
    sql(`update auth.users set phone=$2, phone_confirmed_at=clock_timestamp()
      where id=$1::uuid`, [account.authId, account.phone.replace('+', '')]);
  }
  if (options.interests?.length) {
    const values = options.interests
      .map(interest => `('${account.id}','${interest}')`).join(',');
    sql(`insert into reel_private.user_interest(account_id,interest_id)
      values ${values}`);
  }
  if (options.photo) {
    const photoId = id(), objectId = id();
    account.photoId = photoId;
    sql(`insert into storage.objects(id,bucket_id,name,version,metadata)
      values ('${objectId}','reel-profile-photos','${account.id}/${photoId}.png','v1',
        '{"size":68,"mimetype":"image/png"}'::jsonb);
      insert into reel_private.media_asset(
        id,account_id,state,attested_object_id,attested_version,attested_size)
      values ('${photoId}','${account.id}','active','${objectId}','v1',68)`);
  }
  return account;
}
function setAccountState(account, state, revoked = false) {
  sql(`begin;
    select reel_private.change_account_guard('${account.id}', ${revoked});
    update reel_private.user_account set account_state='${state}'
    where id='${account.id}';
    commit;`);
}
function configureSecret() {
  const digest = createHash('sha256').update(secretKey).digest('hex');
  sql(`update reel_private.formation_invitation_config
    set secret_key_digest=decode($1,'hex'), updated_at=clock_timestamp()
    where singleton`, [digest]);
}
function highRates() {
  sql(`update reel_private.formation_rate_config
    set window_seconds=3600, max_attempts=10000;
    delete from reel_private.formation_rate_bucket`);
}
function restoreRates() {
  sql(`update reel_private.formation_rate_config set
      window_seconds=case scope
        when 'invite_preview_global' then 60
        when 'invite_respond_actor' then 60
        when 'invite_respond_global' then 60
        when 'discovery_list_actor' then 60
        when 'discovery_photo_actor' then 60
        when 'application_photo_actor' then 60
        when 'invite_create_actor' then 3600
        when 'invite_phone_actor' then 3600
        when 'invite_manage_actor' then 3600
        when 'safety_block_actor' then 3600
        when 'safety_report_actor' then 3600
        when 'application_create_actor' then 3600
        when 'application_consent_actor' then 3600
        else window_seconds end,
      max_attempts=case scope
        when 'invite_preview_global' then 300
        when 'invite_respond_actor' then 60
        when 'invite_respond_global' then 600
        when 'invite_create_actor' then 30
        when 'invite_phone_actor' then 30
        when 'invite_manage_actor' then 120
        when 'safety_block_actor' then 60
        when 'safety_report_actor' then 30
        when 'discovery_list_actor' then 120
        when 'discovery_photo_actor' then 600
        when 'application_create_actor' then 60
        when 'application_consent_actor' then 240
        when 'application_photo_actor' then 600
        else max_attempts end;
    delete from reel_private.formation_rate_bucket`);
}

const createLink = (actor, idempotencyKey = key()) => rpc(actor,
  'select public.invite_link_create($1::uuid,$2)', [idempotencyKey, secretKey]);
const tokenFromLink = link => {
  assert.match(link, /^reel:\/\/invite#invite_token=[0-9a-f]{64}$/);
  return link.split('#invite_token=')[1];
};
const respond = (actor, token, action, idempotencyKey = key()) => rpc(actor,
  'select public.invite_respond($1,$2,$3::uuid)',
  [token, action, idempotencyKey]);
const sendPhones = (actor, phones, idempotencyKey = key()) => {
  const targets = phones.map((_, index) =>
    `jsonb_build_object('phone_e164',$${index + 1}::text)`).join(',');
  return rpc(actor,
    `select public.invite_send_phones(
      jsonb_build_array(${targets}),$${phones.length + 1}::uuid,$${phones.length + 2})`,
    [...phones, idempotencyKey, secretKey]);
};
const manage = (actor, action, batch, invitation = null,
  idempotencyKey = key()) => rpc(actor,
  `select public.invite_manage(
    $1,$2::uuid,
    nullif($3::uuid,'00000000-0000-4000-8000-000000000000'::uuid),
    null,$4::uuid,$5)`,
  [action, batch,
   invitation || '00000000-0000-4000-8000-000000000000',
   idempotencyKey, secretKey]);
const batches = (actor, batch) => rpc(actor,
  'select public.invite_batches($1::uuid,50)', [batch]).batches;
const inbox = actor => rpc(actor,
  'select public.formation_inbox_list(100)').events;
const myTeams = actor => rpc(actor, 'select public.my_teams()');
const waitStatus = (actor, batch) => rpc(actor,
  'select public.invite_wait_status($1::uuid)', [batch]);

const chooseExpr = (batch, acceptance, k) =>
  `public.team_choose_teammate(${uuidLiteral(batch)},` +
  `${uuidLiteral(acceptance)},${uuidLiteral(k)})`;
const choose = (actor, batch, acceptance, k = key()) =>
  attemptData(actor, chooseExpr(batch, acceptance, k));
const chooseError = (actor, batch, acceptance, sqlstate, message, k = key()) =>
  attemptError(actor, chooseExpr(batch, acceptance, k), sqlstate, message);
const leaveExpr = (team, k) =>
  `public.team_leave(${uuidLiteral(team)},${uuidLiteral(k)})`;
const leave = (actor, team, k = key()) =>
  attemptData(actor, leaveExpr(team, k));
const leaveError = (actor, team, sqlstate, message, k = key()) =>
  attemptError(actor, leaveExpr(team, k), sqlstate, message);
const detail = (actor, team) =>
  attemptData(actor, `public.team_detail(${uuidLiteral(team)})`);
const detailError = (actor, team, sqlstate, message) =>
  attemptError(actor, `public.team_detail(${uuidLiteral(team)})`, sqlstate, message);
const photoAccess = (actor, photoId) =>
  attempt(actor, `public.formation_photo_access(${uuidLiteral(photoId)})`);

// Create a waiting acceptance through the real R2-A link flow.
function waiting(inviter, accepter) {
  const link = createLink(inviter);
  const accepted = respond(accepter, tokenFromLink(link.linkUrl), 'accept');
  assert.equal(accepted.state, 'waiting');
  return {
    batch: link.inviteBatchId,
    invitation: link.invitationId,
    acceptance: accepted.acceptanceId,
  };
}
function makeTeam(inviter, accepter) {
  const w = waiting(inviter, accepter);
  const chosen = choose(inviter, w.batch, w.acceptance);
  return {teamId: chosen.team.teamId, ...w};
}
function fillTeams(account, count, prefix) {
  const teams = [];
  for (let i = 0; i < count; i++) {
    const partner = makeAccount(prefix + i, {photo: true});
    teams.push({partner, ...makeTeam(account, partner)});
  }
  return teams;
}
const acceptanceRow = acceptance => json(
  `select jsonb_build_object(
    'state',state,'revision',revision,'teamId',selected_team_id)
   from reel_private.invite_acceptance where id=$1::uuid`, [acceptance]);
const teamRow = team => {
  const value = scalar(
    `select jsonb_build_object(
      'state',state,'revision',revision,'inviter',inviter,
      'accepter',accepter,'disbandReason',disband_reason,
      'disbandedBy',disbanded_by,'sourceAcceptanceId',source_acceptance_id)
     from reel_private.team where id=$1::uuid`, [team]);
  return value ? JSON.parse(value) : null;
};
const registryCount = account => Number(scalar(
  `select count(*) from reel_private.formation_active_team_pair
   where account_low=$1::uuid or account_high=$1::uuid`, [account.id]));
const pairRegistry = (a, b) => Number(scalar(
  `select count(*) from reel_private.formation_active_team_pair
   where account_low=least($1::uuid,$2::uuid)
     and account_high=greatest($1::uuid,$2::uuid)`, [a.id, b.id]));
const outboxCount = (eventType, aggregate, recipient) => Number(scalar(
  `select count(*) from reel_private.outbox
   where event_type=$1 and aggregate_id=$2::uuid and recipient=$3::uuid`,
  [eventType, aggregate, recipient.id]));
const teamCountForAcceptance = acceptance => Number(scalar(
  `select count(*) from reel_private.team
   where source_acceptance_id=$1::uuid`, [acceptance]));

configureSecret();
highRates();

// ---- R2-C helpers -------------------------------------------------------
const lit = value => value === null || value === undefined
  ? 'null' : `'${String(value).replaceAll("'", "''")}'`;
const jsonLit = value => value === null || value === undefined
  ? 'null::jsonb' : `${lit(JSON.stringify(value))}::jsonb`;
const kstToday = () => {
  const now = new Date(Date.now() + 9 * 3600 * 1000);
  return Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
};
const datePlus = days => new Date(kstToday() + days * 86400000)
  .toISOString().slice(0, 10);
const schedule = (days = [{date: datePlus(7), hourSlots: [18, 19]}]) =>
  ({timezone: 'Asia/Seoul', days});
const profileExpr = (team, name, intro, expected, k) =>
  `public.team_profile_save(${uuidLiteral(team)},${lit(name)},${lit(intro)},` +
  `${expected},${uuidLiteral(k)})`;
const saveProfile = (actor, team, name, intro, expected, k = key()) =>
  attemptData(actor, profileExpr(team, name, intro, expected, k));
const profileError = (actor, team, name, intro, expected, state, message, k = key()) =>
  attemptError(actor, profileExpr(team, name, intro, expected, k), state, message);
const conditionExpr = (team, expected, sched, activities, region, anywhere, k) =>
  `public.team_condition_save(${uuidLiteral(team)},${expected},` +
  `${jsonLit(sched)},${jsonLit(activities)},${lit(region)},` +
  `${anywhere === null ? 'null' : anywhere},${uuidLiteral(k)})`;
const saveCondition = (actor, team, expected, overrides = {}, k = key()) =>
  attemptData(actor, conditionExpr(team, expected,
    overrides.schedule === undefined ? schedule() : overrides.schedule,
    overrides.activities === undefined ? ['카페', '산책'] : overrides.activities,
    overrides.region === undefined ? '마포구' : overrides.region,
    overrides.anywhere ?? false, k));
const conditionError = (actor, team, expected, overrides, state, message, k = key()) =>
  attemptError(actor, conditionExpr(team, expected,
    overrides.schedule === undefined ? schedule() : overrides.schedule,
    overrides.activities === undefined ? ['카페'] : overrides.activities,
    overrides.region === undefined ? '마포구' : overrides.region,
    overrides.anywhere === undefined ? false : overrides.anywhere, k),
    state, message);
const getCondition = (actor, team) =>
  attemptData(actor, `public.team_condition_get(${uuidLiteral(team)})`);
const getError = (actor, team, state, message) =>
  attemptError(actor, `public.team_condition_get(${uuidLiteral(team)})`, state, message);
const decideExpr = (team, versionId, version, decision, k) =>
  `public.team_condition_decide(${uuidLiteral(team)},${uuidLiteral(versionId)},` +
  `${version},${lit(decision)},${uuidLiteral(k)})`;
const decide = (actor, team, draft, decision, k = key()) =>
  attemptData(actor, decideExpr(team, draft.conditionVersionId, draft.version, decision, k));
const decideError = (actor, team, versionId, version, decision, state, message, k = key()) =>
  attemptError(actor, decideExpr(team, versionId, version, decision, k), state, message);
const conditionRow = team => {
  const value = scalar(`select jsonb_build_object(
      'state',s.state,'version',s.current_version,
      'versionId',s.current_version_id,
      'versions',(select count(*) from reel_private.team_condition_version v
                  where v.team_id=s.team_id),
      'approvals',(select count(*) from reel_private.team_condition_approval a
                   where a.team_id=s.team_id))
    from reel_private.team_condition_state s where s.team_id=$1::uuid`, [team]);
  return value ? JSON.parse(value) : null;
};
const profileRow = team => {
  const value = scalar(`select jsonb_build_object(
      'name',name,'intro',intro,'revision',revision,'updatedBy',updated_by)
    from reel_private.team_profile where team_id=$1::uuid`, [team]);
  return value ? JSON.parse(value) : null;
};
const freshTeam = (prefix) => {
  const A = makeAccount(prefix + 'Inviter', {photo: true});
  const B = makeAccount(prefix + 'Accepter', {photo: true});
  const {teamId} = makeTeam(A, B);
  return {A, B, teamId};
};

await check('grants, RLS and RPC privileges', () => {
  assert.equal(scalar(`select count(*) from pg_roles r
    cross join pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where r.rolname in ('anon','authenticated','service_role')
      and n.nspname='reel_private'
      and has_function_privilege(r.oid,p.oid,'EXECUTE')`), '0');
  assert.equal(scalar(`select count(*) from pg_roles r
    cross join pg_class c join pg_namespace n on n.oid=c.relnamespace
    where r.rolname in ('anon','authenticated','service_role')
      and n.nspname='reel_private' and c.relkind='r'
      and (has_table_privilege(r.oid,c.oid,'SELECT,INSERT,UPDATE,DELETE')
        or not c.relrowsecurity)`), '0');
  for (const fn of [
    'public.team_profile_save(uuid,text,text,bigint,uuid)',
    'public.team_condition_save(uuid,bigint,jsonb,jsonb,text,boolean,uuid)',
    'public.team_condition_get(uuid)',
    'public.team_condition_decide(uuid,uuid,bigint,text,uuid)',
  ]) {
    assert.equal(bool(`select has_function_privilege(
      'authenticated','${fn}','EXECUTE')`), true, fn);
    assert.equal(bool(`select has_function_privilege(
      'anon','${fn}','EXECUTE')`), false, fn);
    assert.equal(bool(`select has_function_privilege(
      'service_role','${fn}','EXECUTE')`), false, fn);
  }
  const {A, teamId} = freshTeam('Grant');
  attemptError(A,
    'to_jsonb((select count(*) from reel_private.team_condition_version))', '42501');
  attemptError(A,
    `to_jsonb(reel_private.team_condition_summary(${uuidLiteral(teamId)},${uuidLiteral(A.id)}))`,
    '42501');
  attemptError(null, `public.team_condition_get(${uuidLiteral(teamId)})`, '42501');
  leave(A, teamId);
});

await check('TEAM-R2B-07 NULL hardening, anon preview preserved', () => {
  const {A, B, teamId} = freshTeam('NullGuard');
  saveProfile(A, teamId, '널가드팀', null, 0);
  // NULL viewer/team projection discloses nothing.
  assert.equal(scalar(
    `select reel_private.team_projection('${teamId}', null) is null`), 't');
  assert.equal(scalar(
    `select reel_private.team_projection(null, '${A.id}') is null`), 't');
  assert.equal(scalar(
    `select reel_private.team_projection('${teamId}', '${id()}') is null`), 't');
  // NULL viewer Team-stage summary is nulled, not the full summary.
  const nulled = json(
    `select reel_private.team_profile_summary(null, '${B.id}')`);
  assert.equal(nulled.nickname, null);
  assert.equal(nulled.photoRef, null);
  assert.equal(nulled.intro, null);
  assert.deepEqual(nulled.interestIds, []);
  // NULL viewer is only allowed the preview stage.
  const waiting = json(`select reel_private.formation_profile_summary(
    null, '${B.id}', 'waiting')`);
  assert.equal(waiting.nickname, null);
  assert.equal(waiting.photoRef, null);
  const terminal = json(`select reel_private.formation_profile_summary(
    null, '${B.id}', 'terminal')`);
  assert.equal(terminal.nickname, null);
  const unknownStage = json(`select reel_private.formation_profile_summary(
    '${A.id}', '${B.id}', null)`);
  assert.equal(unknownStage.nickname, null);
  const preview = json(`select reel_private.formation_profile_summary(
    null, '${B.id}', 'preview')`);
  assert.equal(preview.nickname, B.nickname);
  assert.deepEqual(Object.keys(preview), ['nickname']);
  // NULL dissolve reason/actor fails closed with PT422 and does not disband.
  expectSqlState(() => sql(`select reel_private.formation_team_dissolve_internal(
    '${teamId}','${A.id}',null)`), 'PT422');
  expectSqlState(() => sql(`select reel_private.formation_team_dissolve_internal(
    '${teamId}',null,'member_leave')`), 'PT422');
  assert.equal(teamRow(teamId).state, 'active');
  // Anonymous TEAM-03 preview still returns nickname only.
  const link = createLink(A);
  const previewRpc = attempt(null,
    `public.invite_preview(${lit(tokenFromLink(link.linkUrl))})`);
  assert.equal(previewRpc.ok, true);
  assert.equal(previewRpc.result.data.inviterNickname, A.nickname);
  leave(A, teamId);
});

await check('profile first write, projection, notify, both-member edit', () => {
  const {A, B, teamId} = freshTeam('Profile');
  const before = detail(A, teamId).team;
  assert.equal(before.teamProfile, null);
  assert.equal(before.teamCondition, null);
  assert.equal(myTeams(A).teams[0].conditionState, null);
  assert.equal(myTeams(A).teams[0].conditionVersion, null);
  const saved = saveProfile(A, teamId, '  주말러너즈  ', '같이 뛰어요', 0);
  assert.equal(saved.team.teamProfile.name, '주말러너즈');
  assert.equal(saved.team.teamProfile.intro, '같이 뛰어요');
  assert.equal(saved.team.teamProfile.revision, 1);
  assert.equal(saved.team.teamProfile.updatedBy, A.id);
  assert.ok(saved.team.teamProfile.updatedAt);
  // Team lifecycle revision is a separate revision and does not move.
  assert.equal(saved.team.revision, 1);
  assert.equal(detail(B, teamId).team.teamProfile.name, '주말러너즈');
  assert.equal(outboxCount('formation.team.profile_updated', teamId, B), 1);
  assert.equal(outboxCount('formation.team.profile_updated', teamId, A), 0);
  assert.ok(inbox(B).some(event =>
    event.eventType === 'formation.team.profile_updated' &&
    event.destinationKind === 'team' && event.destinationId === teamId));
  // Partner edits with the current revision; empty intro becomes null.
  const edited = saveProfile(B, teamId, '주말러너즈2', '   ', 1);
  assert.equal(edited.team.teamProfile.revision, 2);
  assert.equal(edited.team.teamProfile.intro, null);
  assert.equal(edited.team.teamProfile.updatedBy, B.id);
  assert.equal(outboxCount('formation.team.profile_updated', teamId, A), 1);
  leave(A, teamId);
});

await check('profile CAS and input boundaries', () => {
  const {A, B, teamId} = freshTeam('ProfileCas');
  saveProfile(A, teamId, '첫이름', null, 0);
  profileError(B, teamId, '둘째', null, 0, 'PT409', 'VERSION_CONFLICT');
  profileError(B, teamId, '둘째', null, 2, 'PT409', 'VERSION_CONFLICT');
  profileError(A, teamId, '', null, 1, 'PT422', 'VALIDATION_FAILED');
  profileError(A, teamId, '   ', null, 1, 'PT422', 'VALIDATION_FAILED');
  profileError(A, teamId, null, null, 1, 'PT422', 'VALIDATION_FAILED');
  profileError(A, teamId, '가'.repeat(13), null, 1, 'PT422', 'VALIDATION_FAILED');
  profileError(A, teamId, '정상', '나'.repeat(31), 1, 'PT422', 'VALIDATION_FAILED');
  profileError(A, teamId, '줄\n바꿈', null, 1, 'PT422', 'VALIDATION_FAILED');
  profileError(A, teamId, '정상', null, -1, 'PT422', 'VALIDATION_FAILED');
  // Grapheme length: 12 family-emoji clusters pass, 13 fail.
  const family = '👨‍👩‍👧‍👦'.repeat(12);
  const saved = saveProfile(A, teamId, family, '다'.repeat(30), 1);
  assert.equal(saved.team.teamProfile.name, family);
  assert.equal(saved.team.teamProfile.revision, 2);
  profileError(A, teamId, '👨‍👩‍👧‍👦'.repeat(13), null, 2, 'PT422', 'VALIDATION_FAILED');
  assert.equal(profileRow(teamId).revision, 2);
  leave(A, teamId);
});

await check('condition first save, auto-approval, draft and summary', () => {
  const {A, B, teamId} = freshTeam('CondFirst');
  assert.equal(getCondition(A, teamId).draft, null);
  assert.equal(getCondition(A, teamId).applied, null);
  const saved = saveCondition(A, teamId, 0, {
    schedule: schedule([
      {date: datePlus(9), hourSlots: [20, 18]},
      {date: datePlus(7), hourSlots: [19]},
    ]),
  });
  assert.equal(saved.applied, null);
  assert.equal(saved.condition.state, 'awaiting_peer');
  assert.equal(saved.condition.version, 1);
  assert.equal(saved.condition.authorRef, A.id);
  assert.equal(saved.condition.myDecision, 'approved');
  assert.equal(saved.condition.peerDecision, null);
  // Canonical schedule: days and hours sorted.
  assert.deepEqual(saved.condition.schedule, schedule([
    {date: datePlus(7), hourSlots: [19]},
    {date: datePlus(9), hourSlots: [18, 20]},
  ]));
  assert.deepEqual(saved.condition.activities, ['카페', '산책']);
  assert.equal(saved.condition.regionCode, '마포구');
  assert.equal(saved.condition.anywhere, false);
  const peerView = getCondition(B, teamId);
  assert.equal(peerView.draft.myDecision, null);
  assert.equal(peerView.draft.peerDecision, 'approved');
  const summary = detail(B, teamId).team.teamCondition;
  assert.equal(summary.state, 'awaiting_peer');
  assert.equal(summary.version, 1);
  assert.equal(summary.myDecision, null);
  assert.equal(summary.peerDecision, 'approved');
  assert.equal(myTeams(B).teams[0].conditionState, 'awaiting_peer');
  assert.equal(myTeams(B).teams[0].conditionVersion, 1);
  assert.equal(outboxCount('formation.team.condition_saved', teamId, B), 1);
  assert.equal(outboxCount('formation.team.condition_saved', teamId, A), 0);
  leave(A, teamId);
});

await check('peer approve completes same-version approval, duplicates safe', () => {
  const {A, B, teamId} = freshTeam('CondApprove');
  const saved = saveCondition(A, teamId, 0);
  // Author approve is an idempotent success; author reject is invalid.
  assert.equal(decide(A, teamId, saved.condition, 'approve')
    .condition.state, 'awaiting_peer');
  decideError(A, teamId, saved.condition.conditionVersionId, 1, 'reject',
    'PT409', 'INVALID_STATE');
  const approved = decide(B, teamId, saved.condition, 'approve');
  assert.equal(approved.condition.state, 'approved');
  assert.equal(approved.condition.myDecision, 'approved');
  assert.equal(approved.condition.peerDecision, 'approved');
  assert.equal(detail(A, teamId).team.teamCondition.state, 'approved');
  assert.equal(outboxCount('formation.team.condition_approved', teamId, A), 1);
  // Duplicate approval with a different key: no side effect.
  assert.equal(decide(B, teamId, saved.condition, 'approve')
    .condition.state, 'approved');
  assert.equal(outboxCount('formation.team.condition_approved', teamId, A), 1);
  assert.equal(conditionRow(teamId).approvals, 2);
  // Rejecting an approved version is invalid.
  decideError(B, teamId, saved.condition.conditionVersionId, 1, 'reject',
    'PT409', 'INVALID_STATE');
  assert.equal(conditionRow(teamId).state, 'approved');
  leave(A, teamId);
});

await check('reject flow and re-save from rejected', () => {
  const {A, B, teamId} = freshTeam('CondReject');
  const saved = saveCondition(B, teamId, 0);
  const rejected = decide(A, teamId, saved.condition, 'reject');
  assert.equal(rejected.condition.state, 'rejected');
  assert.equal(rejected.condition.myDecision, 'rejected');
  assert.equal(rejected.condition.peerDecision, 'approved');
  assert.equal(outboxCount('formation.team.condition_rejected', teamId, B), 1);
  // Duplicate reject is a side-effect-free success; approve is invalid.
  assert.equal(decide(A, teamId, saved.condition, 'reject')
    .condition.state, 'rejected');
  assert.equal(outboxCount('formation.team.condition_rejected', teamId, B), 1);
  decideError(A, teamId, saved.condition.conditionVersionId, 1, 'approve',
    'PT409', 'INVALID_STATE');
  // Author re-saves from rejected: new version, fresh awaiting state.
  const resaved = saveCondition(B, teamId, 1, {activities: ['영화']});
  assert.equal(resaved.condition.version, 2);
  assert.equal(resaved.condition.state, 'awaiting_peer');
  assert.equal(resaved.condition.peerDecision, null);
  assert.equal(decide(A, teamId, resaved.condition, 'approve')
    .condition.state, 'approved');
  leave(A, teamId);
});

await check('edit after approval invalidates peer approval, stale decide blocked', () => {
  const {A, B, teamId} = freshTeam('CondStale');
  const v1 = saveCondition(A, teamId, 0).condition;
  decide(B, teamId, v1, 'approve');
  assert.equal(conditionRow(teamId).state, 'approved');
  const v2 = saveCondition(B, teamId, 1, {activities: ['전시']}).condition;
  assert.equal(v2.version, 2);
  assert.equal(v2.state, 'awaiting_peer');
  assert.equal(v2.authorRef, B.id);
  assert.equal(v2.myDecision, 'approved');
  // B's approval of v1 does not carry to v2; A has not decided on v2.
  assert.equal(getCondition(A, teamId).draft.myDecision, null);
  assert.equal(getCondition(A, teamId).draft.peerDecision, 'approved');
  // Historical v1 approval rows are intact and bound to v1.
  assert.equal(conditionRow(teamId).versions, 2);
  assert.equal(conditionRow(teamId).approvals, 3);
  // Stale approve/reject against v1 cannot touch v2.
  decideError(A, teamId, v1.conditionVersionId, 1, 'approve',
    'PT409', 'VERSION_CONFLICT');
  decideError(A, teamId, v1.conditionVersionId, 1, 'reject',
    'PT409', 'VERSION_CONFLICT');
  decideError(A, teamId, v2.conditionVersionId, 1, 'approve',
    'PT409', 'VERSION_CONFLICT');
  decideError(A, teamId, v1.conditionVersionId, 2, 'approve',
    'PT409', 'VERSION_CONFLICT');
  assert.equal(conditionRow(teamId).state, 'awaiting_peer');
  assert.equal(decide(A, teamId, v2, 'approve').condition.state, 'approved');
  leave(A, teamId);
});

await check('condition CAS errors', () => {
  const {A, B, teamId} = freshTeam('CondCas');
  conditionError(A, teamId, 1, {}, 'PT409', 'VERSION_CONFLICT');
  saveCondition(A, teamId, 0);
  conditionError(B, teamId, 0, {}, 'PT409', 'VERSION_CONFLICT');
  conditionError(B, teamId, 2, {}, 'PT409', 'VERSION_CONFLICT');
  conditionError(B, teamId, -1, {}, 'PT422', 'VALIDATION_FAILED');
  assert.equal(conditionRow(teamId).version, 1);
  leave(A, teamId);
});

await check('schedule input boundaries', () => {
  const {A, teamId} = freshTeam('SchedBounds');
  const bad = (sched) => conditionError(A, teamId, 0,
    {schedule: sched}, 'PT422', 'VALIDATION_FAILED');
  bad(null);
  bad([]);
  bad({timezone: 'Asia/Seoul'});
  bad({days: []});
  bad({timezone: 'UTC', days: []});
  bad({timezone: 'Asia/Seoul', days: [], gps: {lat: 37.5, lng: 127}});
  bad(schedule([{date: datePlus(7), hourSlots: [18], latitude: 37.5}]));
  bad(schedule([{date: '2026-02-30', hourSlots: [18]}]));
  bad(schedule([{date: '2026/12/25', hourSlots: [18]}]));
  bad(schedule([{date: datePlus(7), hourSlots: []}]));
  bad(schedule([{date: datePlus(7), hourSlots: [24]}]));
  bad(schedule([{date: datePlus(7), hourSlots: [-1]}]));
  bad(schedule([{date: datePlus(7), hourSlots: [18.5]}]));
  bad(schedule([{date: datePlus(7), hourSlots: ['18']}]));
  bad(schedule([{date: datePlus(7), hourSlots: [18, 18]}]));
  bad(schedule([
    {date: datePlus(7), hourSlots: [18]},
    {date: datePlus(7), hourSlots: [19]},
  ]));
  bad(schedule(Array.from({length: 32},
    (_, i) => ({date: datePlus(i + 1), hourSlots: [18]}))));
  bad(schedule([{date: datePlus(-1), hourSlots: [18]}]));
  bad(schedule([{date: datePlus(367), hourSlots: [18]}]));
  // A slot whose start hour has begun today (Asia/Seoul) is past.
  const kstHour = new Date(Date.now() + 9 * 3600 * 1000).getUTCHours();
  bad(schedule([{date: datePlus(0), hourSlots: [kstHour]}]));
  assert.equal(conditionRow(teamId), null);
  // Boundary values pass: 31 days, +366 days, hour 0 and 23.
  const ok = saveCondition(A, teamId, 0, {
    schedule: schedule(Array.from({length: 31},
      (_, i) => ({date: datePlus(336 + i), hourSlots: [0, 23]}))),
  });
  assert.equal(ok.condition.schedule.days.length, 31);
  assert.equal(ok.condition.schedule.days[30].date, datePlus(366));
  // Technical contract (no canonical minimum): an empty day list is a
  // storable draft, like zero activities. R4 must re-validate schedule
  // usability at matching start; COND-02 can also return empty days
  // after past-slot filtering of a non-empty stored version.
  const empty = saveCondition(A, teamId, 1, {
    schedule: {timezone: 'Asia/Seoul', days: []},
  });
  assert.equal(empty.condition.version, 2);
  assert.deepEqual(empty.condition.schedule.days, []);
  leave(A, teamId);
});

await check('activity and region input boundaries', () => {
  const {A, teamId} = freshTeam('ActRegion');
  const bad = (overrides) => conditionError(A, teamId, 0,
    overrides, 'PT422', 'VALIDATION_FAILED');
  bad({activities: ['a', 'b', 'c', 'd', 'e', 'f']});
  bad({activities: ['카페', ' 카페 ']});
  bad({activities: ['가'.repeat(21)]});
  bad({activities: ['']});
  bad({activities: [42]});
  bad({activities: null});
  bad({activities: '카페'});
  bad({region: '서울'});
  bad({region: 'Mapo'});
  bad({region: '마포동'});
  // Broad-region exclusion matches the profile region rule (.003/.004):
  // a metropolis-wide code is too broad for a matching region.
  bad({region: '서울특별시'});
  bad({region: '부산광역시'});
  bad({region: '서울시'});
  bad({region: '마포구', anywhere: true});
  bad({region: null, anywhere: false});
  bad({region: null, anywhere: null});
  assert.equal(conditionRow(teamId), null);
  const anywhere = saveCondition(A, teamId, 0,
    {activities: [], region: null, anywhere: true});
  assert.equal(anywhere.condition.anywhere, true);
  assert.equal(anywhere.condition.regionCode, null);
  assert.deepEqual(anywhere.condition.activities, []);
  const five = saveCondition(A, teamId, 1, {
    activities: ['가'.repeat(20), 'b', 'c', 'd', 'e'], region: '성남시',
  });
  assert.equal(five.condition.activities.length, 5);
  assert.equal(five.condition.regionCode, '성남시');
  // 세종특별자치시 is a city-level code and passes the same rule.
  const sejong = saveCondition(A, teamId, 2, {region: '세종특별자치시'});
  assert.equal(sejong.condition.regionCode, '세종특별자치시');
  leave(A, teamId);
});

await check('non-member and nonexistent team are indistinguishable', () => {
  const {A, B, teamId} = freshTeam('NonMember');
  const C = makeAccount('NonMemberOutsider', {photo: true});
  const saved = saveCondition(A, teamId, 0).condition;
  saveProfile(A, teamId, '비공개팀', null, 0);
  for (const target of [teamId, id()]) {
    profileError(C, target, '침입', null, 1, 'PT404', 'RESOURCE_NOT_FOUND');
    conditionError(C, target, 1, {}, 'PT404', 'RESOURCE_NOT_FOUND');
    getError(C, target, 'PT404', 'RESOURCE_NOT_FOUND');
    decideError(C, target, saved.conditionVersionId, 1, 'approve',
      'PT404', 'RESOURCE_NOT_FOUND');
    detailError(C, target, 'PT404', 'RESOURCE_NOT_FOUND');
  }
  assert.equal(conditionRow(teamId).state, 'awaiting_peer');
  assert.equal(profileRow(teamId).name, '비공개팀');
  leave(A, teamId);
});

await check('disbanded team rejects writes and replay, records retained', () => {
  const {A, B, teamId} = freshTeam('Disbanded');
  const profileKey = key(), conditionKey = key(), decideKey = key();
  saveProfile(A, teamId, '해체전팀', null, 0, profileKey);
  const saved = saveCondition(A, teamId, 0, {}, conditionKey).condition;
  decide(B, teamId, saved, 'approve', decideKey);
  leave(B, teamId);
  profileError(A, teamId, '해체후', null, 1, 'PT404', 'RESOURCE_NOT_FOUND');
  conditionError(A, teamId, 1, {}, 'PT404', 'RESOURCE_NOT_FOUND');
  getError(A, teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  decideError(B, teamId, saved.conditionVersionId, 1, 'approve',
    'PT404', 'RESOURCE_NOT_FOUND');
  // Same-key replay after dissolution does not resurrect the projection.
  profileError(A, teamId, '해체전팀', null, 0,
    'PT404', 'RESOURCE_NOT_FOUND', profileKey);
  conditionError(A, teamId, 0, {}, 'PT404', 'RESOURCE_NOT_FOUND', conditionKey);
  decideError(B, teamId, saved.conditionVersionId, 1, 'approve',
    'PT404', 'RESOURCE_NOT_FOUND', decideKey);
  // Rows are retained for audit, never restored; inbox notices revoked.
  assert.equal(conditionRow(teamId).state, 'approved');
  assert.equal(profileRow(teamId).name, '해체전팀');
  assert.equal(inbox(B).some(event =>
    event.destinationKind === 'team' && event.destinationId === teamId &&
    event.eventType !== 'formation.team.disbanded'), false);
  // A Team disbanded before any R2-C write cannot gain profile or
  // condition rows afterwards, even by direct SQL.
  const bare = freshTeam('DisbandedBare');
  leave(bare.A, bare.teamId);
  expectSqlState(() => sql(`insert into reel_private.team_profile(
      team_id,name,revision,updated_by)
    values ('${bare.teamId}','사후프로필',1,'${bare.A.id}')`), '23514');
  const bareVersionId = id();
  expectSqlState(() => sql(`begin;
    insert into reel_private.team_condition_version(
      id,team_id,version,author,schedule,activities,region_code,anywhere)
    values ('${bareVersionId}','${bare.teamId}',1,'${bare.A.id}',
      ${jsonLit(schedule())},'[]'::jsonb,null,true);
    insert into reel_private.team_condition_approval(
      condition_version_id,team_id,member,decision)
    values ('${bareVersionId}','${bare.teamId}','${bare.A.id}','approved');
    insert into reel_private.team_condition_state(
      team_id,current_version_id,current_version,state)
    values ('${bare.teamId}','${bareVersionId}',1,'awaiting_peer');
    commit;`), '23514');
  assert.equal(profileRow(bare.teamId), null);
  assert.equal(conditionRow(bare.teamId), null);
});

await check('restricted, underage, deletion-pending, incomplete actors', () => {
  const {A, B, teamId} = freshTeam('Restricted');
  const saved = saveCondition(A, teamId, 0).condition;
  for (const state of ['restricted', 'underage', 'deletion_pending']) {
    setAccountState(B, state);
    profileError(B, teamId, '제한', null, 0, 'PT403', 'ACCOUNT_RESTRICTED');
    conditionError(B, teamId, 1, {}, 'PT403', 'ACCOUNT_RESTRICTED');
    getError(B, teamId, 'PT403', 'ACCOUNT_RESTRICTED');
    decideError(B, teamId, saved.conditionVersionId, 1, 'approve',
      'PT403', 'ACCOUNT_RESTRICTED');
    setAccountState(B, 'normal');
  }
  sql(`update reel_private.user_account set registration_complete=false
    where id='${B.id}'`);
  profileError(B, teamId, '미완료', null, 0, 'PT403', 'REGISTRATION_INCOMPLETE');
  conditionError(B, teamId, 1, {}, 'PT403', 'REGISTRATION_INCOMPLETE');
  getError(B, teamId, 'PT403', 'REGISTRATION_INCOMPLETE');
  sql(`update reel_private.user_account set registration_complete=true
    where id='${B.id}'`);
  assert.equal(decide(B, teamId, saved, 'approve').condition.state, 'approved');
  leave(A, teamId);
});

await check('block relation fixture denies reads, writes and replay', () => {
  // Fixture only: the real R2-D block writer does not exist yet, so the
  // relation row is inserted directly. This verifies R2-C consumption
  // of the block boundary, not the R2-D cascade.
  const {A, B, teamId} = freshTeam('Blocked');
  const conditionKey = key();
  const saved = saveCondition(A, teamId, 0, {}, conditionKey).condition;
  sql(`insert into reel_private.formation_block(blocker,blocked)
    values ('${B.id}','${A.id}')`);
  profileError(A, teamId, '차단', null, 0, 'PT404', 'RESOURCE_NOT_FOUND');
  conditionError(A, teamId, 1, {}, 'PT404', 'RESOURCE_NOT_FOUND');
  getError(A, teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  decideError(B, teamId, saved.conditionVersionId, 1, 'approve',
    'PT404', 'RESOURCE_NOT_FOUND');
  detailError(A, teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  conditionError(A, teamId, 0, {}, 'PT404', 'RESOURCE_NOT_FOUND', conditionKey);
  sql(`delete from reel_private.formation_block
    where blocker='${B.id}' and blocked='${A.id}'`);
  assert.equal(decide(B, teamId, saved, 'approve').condition.state, 'approved');
  leave(A, teamId);
});

await check('idempotency replay and key conflicts', () => {
  const {A, B, teamId} = freshTeam('Idempotent');
  const profileKey = key();
  saveProfile(A, teamId, '멱등팀', '소개', 0, profileKey);
  const replayedProfile = saveProfile(A, teamId, '멱등팀', '소개', 0, profileKey);
  assert.equal(replayedProfile.team.teamProfile.revision, 1);
  assert.equal(outboxCount('formation.team.profile_updated', teamId, B), 1);
  profileError(A, teamId, '다른이름', '소개', 0,
    'PT422', 'IDEMPOTENCY_KEY_CONFLICT', profileKey);
  profileError(A, teamId, '멱등팀', '소개', 1,
    'PT422', 'IDEMPOTENCY_KEY_CONFLICT', profileKey);

  const conditionKey = key();
  const saved = saveCondition(A, teamId, 0, {}, conditionKey).condition;
  const replayed = saveCondition(A, teamId, 0, {}, conditionKey);
  assert.equal(replayed.condition.version, 1);
  assert.equal(replayed.condition.conditionVersionId, saved.conditionVersionId);
  assert.equal(conditionRow(teamId).versions, 1);
  assert.equal(outboxCount('formation.team.condition_saved', teamId, B), 1);
  conditionError(A, teamId, 0, {activities: ['다른활동']},
    'PT422', 'IDEMPOTENCY_KEY_CONFLICT', conditionKey);

  const decideKey = key();
  decide(B, teamId, saved, 'approve', decideKey);
  assert.equal(decide(B, teamId, saved, 'approve', decideKey)
    .condition.state, 'approved');
  assert.equal(outboxCount('formation.team.condition_approved', teamId, A), 1);
  decideError(B, teamId, saved.conditionVersionId, 1, 'reject',
    'PT422', 'IDEMPOTENCY_KEY_CONFLICT', decideKey);

  // Replay returns the current authorized projection, not the stored
  // response: after the peer edits the profile and a new condition
  // version supersedes the decided one, same-key retries succeed with
  // current state and create no new revision, version or notification.
  saveProfile(B, teamId, '바뀐이름', null, 1);
  const profileReplay = saveProfile(A, teamId, '멱등팀', '소개', 0, profileKey);
  assert.equal(profileReplay.team.teamProfile.revision, 2);
  assert.equal(profileReplay.team.teamProfile.name, '바뀐이름');
  const v2 = saveCondition(A, teamId, 1, {activities: ['전시']}).condition;
  const decideReplay = decide(B, teamId, saved, 'approve', decideKey);
  assert.equal(decideReplay.condition.version, 2);
  assert.equal(decideReplay.condition.state, 'awaiting_peer');
  assert.equal(decideReplay.condition.myDecision, null);
  assert.equal(conditionRow(teamId).versions, 2);
  assert.equal(outboxCount('formation.team.condition_approved', teamId, A), 1);
  assert.equal(decide(B, teamId, v2, 'approve').condition.state, 'approved');

  // The same actor reusing the key on another Team is a different
  // semantic payload (the canonical form includes the Team id).
  const otherPartner = makeAccount('IdempotentOtherPartner', {photo: true});
  const otherTeam = makeTeam(A, otherPartner).teamId;
  conditionError(A, otherTeam, 0, {},
    'PT422', 'IDEMPOTENCY_KEY_CONFLICT', conditionKey);
  leave(A, teamId);
  leave(A, otherTeam);
});

await check('revoked actor cannot write or replay', () => {
  const {A, B, teamId} = freshTeam('Revoked');
  const conditionKey = key();
  const saved = saveCondition(A, teamId, 0, {}, conditionKey).condition;
  sql(`select reel_private.change_account_guard('${A.id}', true)`);
  try {
    conditionError(A, teamId, 0, {}, 'PT404', 'RESOURCE_NOT_FOUND', conditionKey);
    conditionError(A, teamId, 1, {}, 'PT404', 'RESOURCE_NOT_FOUND');
    profileError(A, teamId, '철회', null, 0, 'PT404', 'RESOURCE_NOT_FOUND');
    getError(A, teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  } finally {
    sql(`select reel_private.change_account_guard('${A.id}', false)`);
  }
  assert.equal(conditionRow(teamId).version, 1);
  assert.equal(decide(B, teamId, saved, 'approve').condition.state, 'approved');
  leave(A, teamId);
});

await check('draft filters past slots, stored version unchanged', () => {
  // Direct fixture version with past slots (RPC writes reject these);
  // COND-02 must filter the returned copy only.
  const {A, B, teamId} = freshTeam('PastFilter');
  const versionId = id();
  const pastSchedule = schedule([
    {date: datePlus(-2), hourSlots: [10, 11]},
    {date: datePlus(3), hourSlots: [12]},
  ]);
  sql(`begin;
    insert into reel_private.team_condition_version(
      id,team_id,version,author,schedule,activities,region_code,anywhere)
    values ('${versionId}','${teamId}',1,'${A.id}',
      ${jsonLit(pastSchedule)},'["카페"]'::jsonb,'마포구',false);
    insert into reel_private.team_condition_approval(
      condition_version_id,team_id,member,decision)
    values ('${versionId}','${teamId}','${A.id}','approved');
    insert into reel_private.team_condition_state(
      team_id,current_version_id,current_version,state)
    values ('${teamId}','${versionId}',1,'awaiting_peer');
    commit;`);
  const draft = getCondition(B, teamId).draft;
  assert.deepEqual(draft.schedule.days,
    [{date: datePlus(3), hourSlots: [12]}]);
  const stored = json(`select schedule from reel_private.team_condition_version
    where id='${versionId}'`);
  assert.deepEqual(stored, pastSchedule);
  leave(A, teamId);
});

await check('immutability and deferred consistency cannot be bypassed', () => {
  const {A, B, teamId} = freshTeam('Immutable');
  const saved = saveCondition(A, teamId, 0).condition;
  saveProfile(A, teamId, '불변팀', null, 0);
  expectSqlState(() => sql(`update reel_private.team_condition_version
    set activities='["조작"]'::jsonb where id='${saved.conditionVersionId}'`),
    '23514');
  expectSqlState(() => sql(`update reel_private.team_condition_approval
    set decision='rejected' where condition_version_id='${saved.conditionVersionId}'`),
    '23514');
  expectSqlState(() => sql(`delete from reel_private.team_condition_version
    where id='${saved.conditionVersionId}'`), '23514');
  expectSqlState(() => sql(`update reel_private.team_profile
    set revision=revision+2 where team_id='${teamId}'`), '23514');
  // Version without the author approval cannot commit.
  const orphanId = id();
  expectSqlState(() => sql(`begin;
    insert into reel_private.team_condition_version(
      id,team_id,version,author,schedule,activities,region_code,anywhere)
    values ('${orphanId}','${teamId}',2,'${A.id}',
      ${jsonLit(schedule())},'[]'::jsonb,null,true);
    update reel_private.team_condition_state
      set current_version_id='${orphanId}', current_version=2
      where team_id='${teamId}';
    commit;`), '23514');
  // Approval by a non-member cannot commit.
  const outsider = makeAccount('ImmutableOutsider', {photo: true});
  expectSqlState(() => sql(`begin;
    insert into reel_private.team_condition_approval(
      condition_version_id,team_id,member,decision)
    values ('${saved.conditionVersionId}','${teamId}','${outsider.id}','approved');
    commit;`), '23514');
  // State claiming approval without the peer row cannot commit.
  expectSqlState(() => sql(`begin;
    update reel_private.team_condition_state set state='approved'
    where team_id='${teamId}';
    commit;`), '23514');
  assert.equal(conditionRow(teamId).state, 'awaiting_peer');
  assert.equal(conditionRow(teamId).versions, 1);
  // A peer approval cannot be attached to a superseded version after a
  // newer version exists (phantom historical approval evidence).
  const v2 = saveCondition(A, teamId, 1, {activities: ['전시']}).condition;
  expectSqlState(() => sql(`begin;
    insert into reel_private.team_condition_approval(
      condition_version_id,team_id,member,decision)
    values ('${saved.conditionVersionId}','${teamId}','${B.id}','approved');
    commit;`), '23514');
  // Version numbers are sequential; a gap version cannot commit.
  const gapId = id();
  expectSqlState(() => sql(`begin;
    insert into reel_private.team_condition_version(
      id,team_id,version,author,schedule,activities,region_code,anywhere)
    values ('${gapId}','${teamId}',9,'${A.id}',
      ${jsonLit(schedule())},'[]'::jsonb,null,true);
    insert into reel_private.team_condition_approval(
      condition_version_id,team_id,member,decision)
    values ('${gapId}','${teamId}','${A.id}','approved');
    update reel_private.team_condition_state
      set current_version_id='${gapId}', current_version=9
      where team_id='${teamId}';
    commit;`), '23514');
  assert.equal(conditionRow(teamId).version, 2);
  assert.equal(decide(B, teamId, v2, 'approve').condition.state, 'approved');
  leave(A, teamId);
  // After dissolution no new approval, version or profile write can
  // commit, even by direct SQL; the retained records are audit-only.
  const v3Id = id();
  expectSqlState(() => sql(`begin;
    insert into reel_private.team_condition_version(
      id,team_id,version,author,schedule,activities,region_code,anywhere)
    values ('${v3Id}','${teamId}',3,'${A.id}',
      ${jsonLit(schedule())},'[]'::jsonb,null,true);
    insert into reel_private.team_condition_approval(
      condition_version_id,team_id,member,decision)
    values ('${v3Id}','${teamId}','${A.id}','approved');
    update reel_private.team_condition_state
      set current_version_id='${v3Id}', current_version=3,
          state='awaiting_peer'
      where team_id='${teamId}';
    commit;`), '23514');
  expectSqlState(() => sql(`update reel_private.team_profile
    set name='해체후', revision=revision+1 where team_id='${teamId}'`),
    '23514');
  assert.equal(conditionRow(teamId).state, 'approved');
  assert.equal(profileRow(teamId).name, '불변팀');
  // Retention purge of a disbanded Team removes every R2-C row in one
  // transaction; a partial purge cannot commit (checked above for the
  // approval-only case by the deferred consistency trigger).
  sql(`begin;
    delete from reel_private.team_condition_approval
      where team_id='${teamId}';
    delete from reel_private.team_condition_state where team_id='${teamId}';
    delete from reel_private.team_condition_version where team_id='${teamId}';
    delete from reel_private.team_profile where team_id='${teamId}';
    commit;`);
  assert.equal(conditionRow(teamId), null);
  assert.equal(profileRow(teamId), null);
});

await check('forced notification failure rolls back the whole mutation', () => {
  const {A, B, teamId} = freshTeam('Atomicity');
  sql(`create function reel_private.test_fail_outbox() returns trigger
    language plpgsql as $$ begin
      if new.event_type like 'formation.team.condition_%'
         or new.event_type = 'formation.team.profile_updated' then
        raise sqlstate 'P0002' using message = 'forced failure';
      end if;
      return new;
    end $$;
    create trigger test_fail_outbox before insert on reel_private.outbox
    for each row execute function reel_private.test_fail_outbox();`);
  const conditionKey = key(), profileKey = key();
  try {
    conditionError(A, teamId, 0, {}, 'P0002', 'forced failure', conditionKey);
    profileError(A, teamId, '원자팀', null, 0, 'P0002', 'forced failure', profileKey);
    assert.equal(conditionRow(teamId), null);
    assert.equal(profileRow(teamId), null);
    assert.equal(scalar(`select count(*) from reel_private.receipt
      where principal_id='${A.id}' and action in
        ('team_condition_save','team_profile_save')`), '0');
  } finally {
    sql(`drop trigger test_fail_outbox on reel_private.outbox;
      drop function reel_private.test_fail_outbox();`);
  }
  // The same keys succeed after the failure: no partial receipt remained.
  const saved = saveCondition(A, teamId, 0, {}, conditionKey).condition;
  saveProfile(A, teamId, '원자팀', null, 0, profileKey);
  // Approval + notification atomicity.
  sql(`create function reel_private.test_fail_outbox() returns trigger
    language plpgsql as $$ begin
      if new.event_type = 'formation.team.condition_approved' then
        raise sqlstate 'P0002' using message = 'forced failure';
      end if;
      return new;
    end $$;
    create trigger test_fail_outbox before insert on reel_private.outbox
    for each row execute function reel_private.test_fail_outbox();`);
  const decideKey = key();
  try {
    decideError(B, teamId, saved.conditionVersionId, 1, 'approve',
      'P0002', 'forced failure', decideKey);
    assert.equal(conditionRow(teamId).state, 'awaiting_peer');
    assert.equal(conditionRow(teamId).approvals, 1);
  } finally {
    sql(`drop trigger test_fail_outbox on reel_private.outbox;
      drop function reel_private.test_fail_outbox();`);
  }
  assert.equal(decide(B, teamId, saved, 'approve', decideKey)
    .condition.state, 'approved');
  leave(A, teamId);
});

// ---- Step 6 concurrency races: independent connections, lock barrier --
// The first transaction executes its RPC and holds the canonical locks
// open; the second must reach a Lock wait before the first commits.
async function stagedRace(name, first, second) {
  const firstSession = await actorSession(name + '-first', first.account);
  const secondSession = await actorSession(name + '-second', second.account);
  try {
    const firstResult = JSON.parse(await firstSession.send(
      `select (${first.expression})`));
    const secondPromise = secondSession.send(`select (${second.expression})`);
    secondPromise.catch(() => {});
    await blocked(name + '-second');
    await firstSession.send('commit');
    let secondResult = null, secondError = null;
    try {
      secondResult = JSON.parse(await secondPromise);
      await secondSession.send('commit');
    } catch (error) {
      secondError = error;
    }
    return {firstResult, secondResult, secondError};
  } finally {
    await firstSession.close(); await secondSession.close();
  }
}
const raceSave = (team, expected, activities, k = key()) =>
  conditionExpr(team, expected, schedule(), activities, '마포구', false, k);

await check('race: concurrent edits with same expected version, one wins', async () => {
  const {A, B, teamId} = freshTeam('RaceEdit');
  const {secondError} = await stagedRace('reel-cond-edit',
    {account: A, expression: raceSave(teamId, 0, ['첫째'])},
    {account: B, expression: raceSave(teamId, 0, ['둘째'])});
  assert.match(String(secondError?.message), /SQLSTATE=PT409/);
  assert.equal(conditionRow(teamId).version, 1);
  assert.equal(conditionRow(teamId).versions, 1);
  assert.equal(outboxCount('formation.team.condition_saved', teamId, B), 1);
  assert.equal(outboxCount('formation.team.condition_saved', teamId, A), 0);
  leave(A, teamId);
});

await check('race: profile edits, reads vs writes, profile vs condition', async () => {
  const {A, B, teamId} = freshTeam('RaceMixed');
  // Concurrent profile edits with the same expected revision: one wins.
  const profileRace = await stagedRace('reel-cond-profile-edit',
    {account: A, expression: profileExpr(teamId, '첫째팀', null, 0, key())},
    {account: B, expression: profileExpr(teamId, '둘째팀', null, 0, key())});
  assert.match(String(profileRace.secondError?.message), /SQLSTATE=PT409/);
  assert.equal(profileRow(teamId).revision, 1);
  // Reader (guards SHARE + Team SHARE) first: the writer waits, then
  // succeeds; no deadlock between SHARE and UPDATE lock orders.
  const readFirst = await stagedRace('reel-cond-read-write',
    {account: B, expression: `public.team_condition_get(${uuidLiteral(teamId)})`},
    {account: A, expression: raceSave(teamId, 0, ['읽기후저장'])});
  assert.equal(readFirst.secondError, null);
  assert.equal(readFirst.firstResult.data.draft, null);
  assert.equal(conditionRow(teamId).version, 1);
  // Writer first: the reader waits and then sees the new version.
  const writeFirst = await stagedRace('reel-cond-write-read',
    {account: A, expression: raceSave(teamId, 1, ['쓰기후읽기'])},
    {account: B, expression: `public.team_condition_get(${uuidLiteral(teamId)})`});
  assert.equal(writeFirst.secondError, null);
  assert.equal(writeFirst.secondResult.data.draft.version, 2);
  // my_teams (guards SHARE) vs condition write: serialized, no deadlock,
  // and the list then reports the new condition version.
  const listFirst = await stagedRace('reel-cond-list-write',
    {account: B, expression: 'public.my_teams()'},
    {account: A, expression: raceSave(teamId, 2, ['목록후저장'])});
  assert.equal(listFirst.secondError, null);
  assert.equal(myTeams(B).teams[0].conditionVersion, 3);
  // Profile save vs condition save serialize on the guards; the two
  // revisions are independent and both writes succeed.
  const mixed = await stagedRace('reel-cond-profile-condition',
    {account: A, expression: profileExpr(teamId, '혼합팀', null, 1, key())},
    {account: B, expression: raceSave(teamId, 3, ['혼합조건'])});
  assert.equal(mixed.secondError, null);
  assert.equal(profileRow(teamId).revision, 2);
  assert.equal(conditionRow(teamId).version, 4);
  leave(A, teamId);
});

await check('race: edit vs stale approval and stale rejection', async () => {
  const {A, B, teamId} = freshTeam('RaceStale');
  const v1 = saveCondition(A, teamId, 0).condition;
  // Edit commits first: the peer approval of v1 is stale for v2.
  const editFirst = await stagedRace('reel-cond-stale-approve',
    {account: A, expression: raceSave(teamId, 1, ['새조건'])},
    {account: B, expression: decideExpr(
      teamId, v1.conditionVersionId, 1, 'approve', key())});
  assert.match(String(editFirst.secondError?.message), /SQLSTATE=PT409/);
  assert.equal(conditionRow(teamId).version, 2);
  assert.equal(conditionRow(teamId).state, 'awaiting_peer');
  assert.equal(getCondition(B, teamId).draft.myDecision, null);
  // Edit commits first: the peer rejection of v2 cannot reject v3.
  const v2 = getCondition(A, teamId).draft;
  const rejectStale = await stagedRace('reel-cond-stale-reject',
    {account: A, expression: raceSave(teamId, 2, ['또새조건'])},
    {account: B, expression: decideExpr(
      teamId, v2.conditionVersionId, 2, 'reject', key())});
  assert.match(String(rejectStale.secondError?.message), /SQLSTATE=PT409/);
  assert.equal(conditionRow(teamId).version, 3);
  assert.equal(conditionRow(teamId).state, 'awaiting_peer');
  // Approval commits first: the edit then creates a fresh awaiting
  // version and the v3 approval does not carry over.
  const v3 = getCondition(A, teamId).draft;
  const approveFirst = await stagedRace('reel-cond-approve-edit',
    {account: B, expression: decideExpr(
      teamId, v3.conditionVersionId, 3, 'approve', key())},
    {account: A, expression: raceSave(teamId, 3, ['승인후수정'])});
  assert.equal(approveFirst.secondError, null);
  assert.equal(conditionRow(teamId).version, 4);
  assert.equal(conditionRow(teamId).state, 'awaiting_peer');
  assert.equal(getCondition(B, teamId).draft.myDecision, null);
  leave(A, teamId);
});

await check('race: both members approve, duplicate approval has no side effect', async () => {
  const {A, B, teamId} = freshTeam('RaceApprove');
  const v1 = saveCondition(A, teamId, 0).condition;
  // Author idempotent approve races the peer approve.
  const both = await stagedRace('reel-cond-both-approve',
    {account: A, expression: decideExpr(
      teamId, v1.conditionVersionId, 1, 'approve', key())},
    {account: B, expression: decideExpr(
      teamId, v1.conditionVersionId, 1, 'approve', key())});
  assert.equal(both.secondError, null);
  assert.equal(conditionRow(teamId).state, 'approved');
  assert.equal(conditionRow(teamId).approvals, 2);
  assert.equal(outboxCount('formation.team.condition_approved', teamId, A), 1);
  // Same actor, same key, concurrent: replay, one notification.
  const v2 = saveCondition(A, teamId, 1).condition;
  const sharedKey = key();
  const sameKey = await stagedRace('reel-cond-same-key-decide',
    {account: B, expression: decideExpr(
      teamId, v2.conditionVersionId, 2, 'approve', sharedKey)},
    {account: B, expression: decideExpr(
      teamId, v2.conditionVersionId, 2, 'approve', sharedKey)});
  assert.equal(sameKey.secondError, null);
  assert.equal(conditionRow(teamId).state, 'approved');
  assert.equal(outboxCount('formation.team.condition_approved', teamId, A), 2);
  // Same actor, different keys, concurrent: one transition, one
  // side-effect-free duplicate success.
  const v3 = saveCondition(A, teamId, 2).condition;
  const diffKey = await stagedRace('reel-cond-diff-key-decide',
    {account: B, expression: decideExpr(
      teamId, v3.conditionVersionId, 3, 'approve', key())},
    {account: B, expression: decideExpr(
      teamId, v3.conditionVersionId, 3, 'approve', key())});
  assert.equal(diffKey.secondError, null);
  assert.equal(conditionRow(teamId).approvals, 6);
  assert.equal(outboxCount('formation.team.condition_approved', teamId, A), 3);
  leave(A, teamId);
});

await check('race: approve vs dissolve and edit vs dissolve, both orders', async () => {
  const first = freshTeam('RaceDissolveFirst');
  const v1 = saveCondition(first.A, first.teamId, 0).condition;
  const dissolveFirst = await stagedRace('reel-cond-dissolve-approve',
    {account: first.A, expression: leaveExpr(first.teamId, key())},
    {account: first.B, expression: decideExpr(
      first.teamId, v1.conditionVersionId, 1, 'approve', key())});
  assert.match(String(dissolveFirst.secondError?.message), /SQLSTATE=PT404/);
  assert.equal(teamRow(first.teamId).state, 'disbanded');
  assert.equal(conditionRow(first.teamId).approvals, 1);

  const second = freshTeam('RaceApproveFirst');
  const w1 = saveCondition(second.A, second.teamId, 0).condition;
  const approveFirst = await stagedRace('reel-cond-approve-dissolve',
    {account: second.B, expression: decideExpr(
      second.teamId, w1.conditionVersionId, 1, 'approve', key())},
    {account: second.A, expression: leaveExpr(second.teamId, key())});
  assert.equal(approveFirst.secondError, null);
  assert.equal(teamRow(second.teamId).state, 'disbanded');
  assert.equal(conditionRow(second.teamId).state, 'approved');

  const third = freshTeam('RaceDissolveEdit');
  saveCondition(third.A, third.teamId, 0);
  const editAfterDissolve = await stagedRace('reel-cond-dissolve-edit',
    {account: third.B, expression: leaveExpr(third.teamId, key())},
    {account: third.A, expression: raceSave(third.teamId, 1, ['해체후'])});
  assert.match(String(editAfterDissolve.secondError?.message), /SQLSTATE=PT404/);
  assert.equal(conditionRow(third.teamId).version, 1);

  const fourth = freshTeam('RaceEditDissolve');
  const editFirst = await stagedRace('reel-cond-edit-dissolve',
    {account: fourth.A, expression: raceSave(fourth.teamId, 0, ['해체전'])},
    {account: fourth.B, expression: leaveExpr(fourth.teamId, key())});
  assert.equal(editFirst.secondError, null);
  assert.equal(teamRow(fourth.teamId).state, 'disbanded');
  assert.equal(conditionRow(fourth.teamId).version, 1);
});

await check('race: edit/approve vs revoke and vs block fixture', async () => {
  const {A, B, teamId} = freshTeam('RaceRevoke');
  const v1 = saveCondition(A, teamId, 0).condition;
  // Revoke fixture holds B's guard UPDATE (the canonical eligibility
  // writer lock) while B's decide waits; after commit it must fail.
  const revoker = session('reel-cond-revoke-first');
  const decider = await actorSession('reel-cond-revoke-second', B);
  try {
    await revoker.send('begin');
    await revoker.send(
      `select reel_private.change_account_guard('${B.id}', true)`);
    const decidePromise = decider.send(`select (${decideExpr(
      teamId, v1.conditionVersionId, 1, 'approve', key())})`);
    decidePromise.catch(() => {});
    await blocked('reel-cond-revoke-second');
    await revoker.send('commit');
    await assert.rejects(decidePromise, /SQLSTATE=PT404/);
  } finally {
    await revoker.close(); await decider.close();
    sql(`select reel_private.change_account_guard('${B.id}', false)`);
  }
  assert.equal(conditionRow(teamId).state, 'awaiting_peer');
  assert.equal(decide(B, teamId, v1, 'approve').condition.state, 'approved');

  // Block fixture (R2-D writer absent): a fixture transaction taking
  // the sorted guards UPDATE and inserting the block row, while A's
  // edit waits. This distinguishes fixture verification from a real
  // R2-D writer race, which remains R2-D scope.
  const blocker = session('reel-cond-block-first');
  const editor = await actorSession('reel-cond-block-second', A);
  try {
    await blocker.send('begin');
    await blocker.send(`select reel_private.formation_lock_guards(
      array['${A.id}'::uuid,'${B.id}'::uuid], true)`);
    await blocker.send(`insert into reel_private.formation_block(blocker,blocked)
      values ('${B.id}','${A.id}')`);
    const editPromise = editor.send(
      `select (${raceSave(teamId, 1, ['차단후수정'])})`);
    editPromise.catch(() => {});
    await blocked('reel-cond-block-second');
    await blocker.send('commit');
    await assert.rejects(editPromise, /SQLSTATE=PT404/);
  } finally {
    await blocker.close(); await editor.close();
    sql(`delete from reel_private.formation_block
      where blocker='${B.id}' and blocked='${A.id}'`);
  }
  assert.equal(conditionRow(teamId).version, 1);
  leave(A, teamId);
});

await check('race: response-loss retry and concurrent same-key save', async () => {
  const {A, B, teamId} = freshTeam('RaceRetry');
  const sharedKey = key();
  const concurrent = await stagedRace('reel-cond-same-key-save',
    {account: A, expression: raceSave(teamId, 0, ['동시저장'], sharedKey)},
    {account: A, expression: raceSave(teamId, 0, ['동시저장'], sharedKey)});
  assert.equal(concurrent.secondError, null);
  assert.equal(
    concurrent.secondResult.data.condition.conditionVersionId,
    concurrent.firstResult.data.condition.conditionVersionId);
  assert.equal(conditionRow(teamId).versions, 1);
  assert.equal(outboxCount('formation.team.condition_saved', teamId, B), 1);
  // Committed, response lost, retried with the same key and payload.
  const retry = saveCondition(A, teamId, 0, {activities: ['동시저장']}, sharedKey);
  assert.equal(retry.condition.version, 1);
  assert.equal(conditionRow(teamId).versions, 1);
  assert.equal(outboxCount('formation.team.condition_saved', teamId, B), 1);
  leave(A, teamId);
});

// Review hardening (.012): the deferred consistency trigger judges
// both Teams of a state-row move, and an approval inserted while its
// version was latest cannot commit after a newer version supersedes it.
await check('review: state cannot move teams, superseded approval cannot commit', async () => {
  const {A, B, teamId} = freshTeam('ReviewMove');
  const C = makeAccount('ReviewMovePartner', {photo: true});
  const otherTeamId = makeTeam(A, C).teamId;
  const v1 = saveCondition(A, teamId, 0).condition;
  // Moving the state row to another Team (with a version prepared
  // there) must not leave the source Team with versions but no state.
  const movedId = id();
  expectSqlState(() => sql(`begin;
    insert into reel_private.team_condition_version(
      id,team_id,version,author,schedule,activities,region_code,anywhere)
    values ('${movedId}','${otherTeamId}',1,'${A.id}',
      ${jsonLit(schedule())},'[]'::jsonb,null,true);
    insert into reel_private.team_condition_approval(
      condition_version_id,team_id,member,decision)
    values ('${movedId}','${otherTeamId}','${A.id}','approved');
    update reel_private.team_condition_state
      set team_id='${otherTeamId}', current_version_id='${movedId}'
      where team_id='${teamId}';
    commit;`), '23514');
  assert.equal(conditionRow(teamId).version, 1);
  assert.equal(conditionRow(teamId).state, 'awaiting_peer');
  assert.equal(conditionRow(otherTeamId), null);
  // A peer approval inserted by a direct writer while v1 is latest
  // cannot commit after the author saves v2: no fabricated approval
  // evidence for the superseded version.
  const direct = session('reel-cond-superseded-approval');
  try {
    await direct.send('begin');
    await direct.send(`insert into reel_private.team_condition_approval(
      condition_version_id,team_id,member,decision)
      values ('${v1.conditionVersionId}','${teamId}','${B.id}','approved')`);
    const v2 = saveCondition(A, teamId, 1, {activities: ['새조건']}).condition;
    assert.equal(v2.version, 2);
    await assert.rejects(direct.send('commit'), /SQLSTATE=23514/);
  } finally {
    await direct.close();
  }
  assert.equal(conditionRow(teamId).version, 2);
  assert.equal(conditionRow(teamId).state, 'awaiting_peer');
  assert.equal(conditionRow(teamId).approvals, 2);
  assert.equal(getCondition(B, teamId).draft.myDecision, null);
  leave(A, teamId);
  leave(A, otherTeamId);
});

restoreRates();
console.log('R2-C team condition DB functional/security/concurrency PASS');
