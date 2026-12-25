// Real isolated PostgreSQL R2-D block/report safety tests. Synthetic accounts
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
  .then(() => console.log('PASS safety: ' + name));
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

// ---- R2-D helpers ------------------------------------------------------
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
const schedule = () => ({timezone: 'Asia/Seoul',
  days: [{date: datePlus(7), hourSlots: [18, 19]}]});

const blockExpr = (target, k) =>
  `public.safety_block(${uuidLiteral(target.id ?? target)},${uuidLiteral(k)})`;
const unblockExpr = (target, k) =>
  `public.safety_unblock(${uuidLiteral(target.id ?? target)},${uuidLiteral(k)})`;
const block = (actor, target, k = key()) =>
  attemptData(actor, blockExpr(target, k)).block;
const unblock = (actor, target, k = key()) =>
  attemptData(actor, unblockExpr(target, k)).block;
const blockError = (actor, target, sqlstate, message, k = key()) =>
  attemptError(actor, blockExpr(target, k), sqlstate, message);
const safetyList = actor => rpc(actor, 'select public.safety_blocks_reports()');
const safetyTargets = actor =>
  rpc(actor, 'select public.safety_team_targets()').teams;
const unblockError = (actor, target, sqlstate, message, k = key()) =>
  attemptError(actor, unblockExpr(target, k), sqlstate, message);
const insertBlockRow = (a, b) => sql(
  `insert into reel_private.formation_block(blocker,blocked)
   values ($1::uuid,$2::uuid)`, [a.id, b.id]);
const reportExpr = (target, reason, context, statement, k) =>
  `public.safety_report_submit(${uuidLiteral(target.id ?? target)},` +
  `${lit(reason)},${jsonLit(context)},${lit(statement)},${uuidLiteral(k)})`;
const report = (actor, target, reason = 'harassment', context = null,
  statement = null, k = key()) =>
  attemptData(actor, reportExpr(target, reason, context, statement, k)).report;
const reportError = (actor, target, reason, context, statement,
  sqlstate, message, k = key()) => attemptError(actor,
  reportExpr(target, reason, context, statement, k), sqlstate, message);

const profileExpr = (team, name, expected, k) =>
  `public.team_profile_save(${uuidLiteral(team)},${lit(name)},null,` +
  `${expected},${uuidLiteral(k)})`;
const saveProfile = (actor, team, name, expected, k = key()) =>
  attemptData(actor, profileExpr(team, name, expected, k));
const conditionExpr = (team, expected, k) =>
  `public.team_condition_save(${uuidLiteral(team)},${expected},` +
  `${jsonLit(schedule())},${jsonLit(['카페'])},'마포구',false,` +
  `${uuidLiteral(k)})`;
const saveCondition = (actor, team, expected, k = key()) =>
  attemptData(actor, conditionExpr(team, expected, k));
const decideExpr = (team, versionId, version, decision, k) =>
  `public.team_condition_decide(${uuidLiteral(team)},` +
  `${uuidLiteral(versionId)},${version},${lit(decision)},${uuidLiteral(k)})`;
const decide = (actor, team, draft, decision, k = key()) =>
  attemptData(actor, decideExpr(team, draft.conditionVersionId,
    draft.version, decision, k));

const blockRow = (a, b) => bool(
  `select exists(select 1 from reel_private.formation_block
   where blocker=$1::uuid and blocked=$2::uuid)`, [a.id, b.id]);
const invitationRow = invitation => json(
  `select jsonb_build_object('state',state,'revision',revision,
     'channel',channel,'targetAccount',target_account,
     'dispatchAttempt',dispatch_attempt,'terminalReason',terminal_reason)
   from reel_private.invitation where id=$1::uuid`, [invitation]);
const tokenDigest = invitation => scalar(
  `select coalesce(encode(digest,'hex'),'null')
   from reel_private.invitation_token where invitation_id=$1::uuid`,
  [invitation]);
const secretCount = invitation => Number(scalar(
  `select count(*) from reel_private.invitation_delivery_secret
   where invitation_id=$1::uuid`, [invitation]));
const intentCount = invitation => Number(scalar(
  `select count(*) from reel_private.invitation_delivery_intent
   where invitation_id=$1::uuid`, [invitation]));
const inboxEvents = (actor, eventType) => inbox(actor)
  .filter(e => !eventType || e.eventType === eventType);
const conditionCounts = team => json(
  `select jsonb_build_object(
     'profiles',(select count(*) from reel_private.team_profile
                 where team_id=$1::uuid),
     'versions',(select count(*) from reel_private.team_condition_version
                 where team_id=$1::uuid),
     'approvals',(select count(*) from reel_private.team_condition_approval
                  where team_id=$1::uuid),
     'state',(select state from reel_private.team_condition_state
              where team_id=$1::uuid))`, [team]);
const freshPair = prefix => {
  const A = makeAccount(prefix + 'A', {photo: true, phone: nextPhone()});
  const B = makeAccount(prefix + 'B', {photo: true, phone: nextPhone()});
  return {A, B};
};
const freshTeam = prefix => {
  const {A, B} = freshPair(prefix);
  const w = waiting(A, B);
  const chosen = choose(A, w.batch, w.acceptance);
  return {A, B, teamId: chosen.team.teamId, ...w};
};
const respondRaw = (actor, token, action, k = key()) => attempt(actor,
  `public.invite_respond(${lit(token)},${lit(action)},${uuidLiteral(k)})`);
const manageRaw = (actor, action, batch, invitation, k = key()) =>
  attempt(actor, `public.invite_manage(${lit(action)},` +
    `${uuidLiteral(batch)},${invitation ? uuidLiteral(invitation) : 'null'},` +
    `null,${uuidLiteral(k)},${lit(secretKey)})`);
const previewRaw = (actor, token) =>
  attempt(actor, `public.invite_preview(${lit(token)})`);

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

await check('grants, RLS and RPC privileges', () => {
  assert.equal(scalar(`select count(*) from pg_roles r
    cross join pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where r.rolname in ('anon','authenticated','service_role')
      and n.nspname='reel_private'
      and has_function_privilege(r.oid,p.oid,'EXECUTE')`), '0');
  for (const fn of [
    'public.safety_block(uuid,uuid)',
    'public.safety_unblock(uuid,uuid)',
    'public.safety_report_submit(uuid,text,jsonb,text,uuid)',
    'public.safety_blocks_reports()',
    'public.safety_team_targets()']) {
    assert.equal(bool(`select has_function_privilege(
      'authenticated','${fn}','EXECUTE')
      and not has_function_privilege('anon','${fn}','EXECUTE')
      and not has_function_privilege('service_role','${fn}','EXECUTE')`),
      true, fn);
  }
  assert.equal(bool(`select relrowsecurity from pg_class
    where oid='reel_private.safety_report'::regclass`), true);
  assert.equal(scalar(`select count(*) from pg_policies
    where schemaname='reel_private' and tablename='safety_report'`), '0');
  // Internal cascade primitives are not client-callable.
  const {A, B} = freshPair('Grant');
  for (const expr of [
    `reel_private.safety_terminate_pair(${uuidLiteral(A.id)},` +
      `${uuidLiteral(B.id)})`,
    `reel_private.formation_team_dissolve_internal(${uuidLiteral(id())},` +
      `${uuidLiteral(A.id)},'block_cascade')`,
    `reel_private.safety_revoke_relation_inbox(${uuidLiteral(A.id)},` +
      `${uuidLiteral(B.id)})`,
    `reel_private.formation_require_safety(${uuidLiteral(A.id)})`,
    `reel_private.safety_block_authorized(${uuidLiteral(A.id)},` +
      `${uuidLiteral(B.id)})`,
    `reel_private.formation_lock_guards_present(` +
      `array[${uuidLiteral(A.id)}],true)`]) {
    const result = attempt(A, expr);
    assert.equal(result.ok, false, expr);
    assert.equal(result.sqlstate, '42501', expr);
  }
  // Anon cannot call the SAFETY RPCs at all.
  assert.equal(attempt(null, blockExpr(B, key())).sqlstate, '42501');
  assert.equal(attempt(null, 'public.safety_blocks_reports()').sqlstate,
    '42501');
  assert.equal(attempt(null, 'public.safety_team_targets()').sqlstate,
    '42501');
});

await check('block/unblock directional, duplicate and list semantics', () => {
  const {A, B, teamId} = freshTeam('Basic');
  const blockKey = key();
  const first = block(A, B, blockKey);
  assert.equal(first.state, 'blocked');
  assert.equal(first.targetUserRef, B.id);
  assert.ok(first.blockedAt);
  assert.equal(teamRow(teamId).state, 'disbanded');
  // Same-key replay and new-key duplicate are idempotent successes with
  // the original blockedAt and exactly one directional row.
  assert.equal(block(A, B, blockKey).blockedAt, first.blockedAt);
  assert.equal(block(A, B).blockedAt, first.blockedAt);
  assert.equal(scalar(`select count(*) from reel_private.formation_block
    where blocker=$1::uuid and blocked=$2::uuid`, [A.id, B.id]), '1');
  // The target's own list does not reveal the incoming block, and a
  // reverse-block-only relation does not authorize B to block back:
  // the response is the uniform PT404.
  assert.deepEqual(safetyList(B).blocks, []);
  blockError(B, A, 'PT404', 'RESOURCE_NOT_FOUND');
  const listA = safetyList(A);
  assert.equal(listA.blocks.length, 1);
  assert.equal(listA.blocks[0].targetUserRef, B.id);
  assert.equal(listA.blocks[0].nickname, B.nickname);
  assert.equal('photoRef' in listA.blocks[0], false);
  // A pre-existing reverse row (fixture boundary) is preserved by A's
  // unblock and never revealed in A's projection or list.
  insertBlockRow(B, A);
  assert.equal(unblock(A, B).state, 'unblocked');
  assert.equal(blockRow(A, B), false);
  assert.equal(blockRow(B, A), true);
  // New-key duplicate unblock is the uniform PT404, not a success.
  unblockError(A, B, 'PT404', 'RESOURCE_NOT_FOUND');
  assert.deepEqual(safetyList(A).blocks, []);
  // Replay of the original block key reports current directional state
  // without re-blocking; a fresh block now needs a new relation.
  assert.equal(block(A, B, blockKey).state, 'unblocked');
  assert.equal(blockRow(A, B), false);
  blockError(A, B, 'PT404', 'RESOURCE_NOT_FOUND');
  unblock(B, A);
});

await check('self, null, nonexistent and capability boundaries', () => {
  const {A, B} = freshPair('Cap');
  blockError(A, A, 'PT422', 'VALIDATION_FAILED');
  attemptError(A, `public.safety_block(null,${uuidLiteral(key())})`,
    'PT422', 'VALIDATION_FAILED');
  attemptError(A, `public.safety_block(${uuidLiteral(B.id)},null)`,
    'PT422', 'VALIDATION_FAILED');
  // An unrelated existing account and a nonexistent UUID are the same
  // uniform PT404 for block and unblock (Q5 existence non-oracle).
  blockError(A, B, 'PT404', 'RESOURCE_NOT_FOUND');
  blockError(A, id(), 'PT404', 'RESOURCE_NOT_FOUND');
  unblockError(A, B, 'PT404', 'RESOURCE_NOT_FOUND');
  attemptError(A, unblockExpr(id(), key()), 'PT404', 'RESOURCE_NOT_FOUND');
  // Restricted/underage actors keep the safety surface (Q6): minimal
  // projection, report, block, list, unblock and repeat leave succeed
  // against their own existing Team.
  for (const state of ['restricted', 'underage']) {
    const R = makeAccount('Cap' + state, {photo: true});
    const team = makeTeam(R, B);
    setAccountState(R, state);
    assert.deepEqual(safetyTargets(R), [{
      teamId: team.teamId, partnerUserRef: B.id,
      partnerNickname: B.nickname}]);
    assert.equal(report(R, B, 'harassment', {team_id: team.teamId}).state,
      'submitted');
    assert.equal(block(R, B).state, 'blocked');
    assert.equal(teamRow(team.teamId).state, 'disbanded');
    assert.deepEqual(safetyTargets(R), []);
    assert.equal(safetyList(R).blocks.length, 1);
    assert.equal(unblock(R, B).state, 'unblocked');
    blockError(R, B, 'PT404', 'RESOURCE_NOT_FOUND');
    assert.equal(leave(R, team.teamId).team.state, 'disbanded');
    setAccountState(R, 'normal');
  }
  // Deletion-pending gets no new safety path.
  const D = makeAccount('CapDeletion', {photo: true});
  const dTeam = makeTeam(D, B);
  setAccountState(D, 'deletion_pending');
  blockError(D, B, 'PT403', 'ACCOUNT_RESTRICTED');
  unblockError(D, B, 'PT403', 'ACCOUNT_RESTRICTED');
  reportError(D, B, 'harassment', null, null,
    'PT403', 'ACCOUNT_RESTRICTED');
  attemptError(D, 'public.safety_blocks_reports()',
    'PT403', 'ACCOUNT_RESTRICTED');
  attemptError(D, 'public.safety_team_targets()',
    'PT403', 'ACCOUNT_RESTRICTED');
  leaveError(D, dTeam.teamId, 'PT403', 'ACCOUNT_RESTRICTED');
  assert.equal(teamRow(dTeam.teamId).state, 'active');
  setAccountState(D, 'normal');
  leave(D, dTeam.teamId);
  // Registration-incomplete: the capability error precedes target
  // existence, so existent and nonexistent targets do not split.
  const incomplete = makeAccount('CapIncomplete',
    {photo: true, registration: false});
  blockError(incomplete, B, 'PT403', 'REGISTRATION_INCOMPLETE');
  blockError(incomplete, id(), 'PT403', 'REGISTRATION_INCOMPLETE');
  unblockError(incomplete, B, 'PT403', 'REGISTRATION_INCOMPLETE');
  const restrictedIncomplete = makeAccount('CapRestrictedIncomplete',
    {photo: true, registration: false, state: 'restricted'});
  blockError(restrictedIncomplete, B, 'PT403', 'REGISTRATION_INCOMPLETE');
  const deletionIncomplete = makeAccount('CapDeletionIncomplete',
    {photo: true, registration: false, state: 'deletion_pending'});
  blockError(deletionIncomplete, B, 'PT403', 'ACCOUNT_RESTRICTED');
  const incompleteMember = makeAccount('CapIncompleteMember',
    {photo: true});
  const incompleteTeam = makeTeam(incompleteMember, B);
  sql(`update reel_private.user_account set registration_complete=false
    where id=$1::uuid`, [incompleteMember.id]);
  leaveError(incompleteMember, incompleteTeam.teamId,
    'PT403', 'REGISTRATION_INCOMPLETE');
  sql(`update reel_private.user_account set registration_complete=true
    where id=$1::uuid`, [incompleteMember.id]);
  leave(incompleteMember, incompleteTeam.teamId);
  reportError(incomplete, B, 'harassment', null, null,
    'PT403', 'REGISTRATION_INCOMPLETE');
  attemptError(incomplete, 'public.safety_blocks_reports()',
    'PT403', 'REGISTRATION_INCOMPLETE');
  attemptError(incomplete, 'public.safety_team_targets()',
    'PT403', 'REGISTRATION_INCOMPLETE');
  // A revoked guard is never re-admitted to the safety surface.
  const revoked = makeAccount('CapRevoked', {photo: true});
  const rTeam = makeTeam(revoked, B);
  setAccountState(revoked, 'normal', true);
  blockError(revoked, B, 'PT404', 'RESOURCE_NOT_FOUND');
  unblockError(revoked, B, 'PT404', 'RESOURCE_NOT_FOUND');
  reportError(revoked, B, 'harassment', null, null,
    'PT404', 'RESOURCE_NOT_FOUND');
  attemptError(revoked, 'public.safety_blocks_reports()',
    'PT404', 'RESOURCE_NOT_FOUND');
  attemptError(revoked, 'public.safety_team_targets()',
    'PT404', 'RESOURCE_NOT_FOUND');
  leaveError(revoked, rTeam.teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  setAccountState(revoked, 'normal', false);
  sql(`insert into reel_private.revoked_session(session_id)
    values ($1::uuid)`, [revoked.sessionId]);
  attemptError(revoked, 'public.safety_team_targets()',
    'PT401', 'UNAUTHENTICATED');
  sql(`delete from reel_private.revoked_session
    where session_id=$1::uuid`, [revoked.sessionId]);
  leave(revoked, rTeam.teamId);
  // Blocking a restricted or revoked Team partner still records the
  // relation and cascades; the target state is not revealed.
  const restrictedTarget = makeAccount('CapTarget', {photo: true});
  makeTeam(A, restrictedTarget);
  setAccountState(restrictedTarget, 'restricted');
  assert.equal(block(A, restrictedTarget).state, 'blocked');
  unblock(A, restrictedTarget);
  const revokedTarget = makeAccount('CapTargetRevoked', {photo: true});
  makeTeam(A, revokedTarget);
  setAccountState(revokedTarget, 'normal', true);
  assert.equal(block(A, revokedTarget).state, 'blocked');
  unblock(A, revokedTarget);
});

await check('open invitation cascade preserves other recipients', async () => {
  const {A, B} = freshPair('OpenInv');
  const C = makeAccount('OpenInvC', {photo: true, phone: nextPhone()});
  // A -> B and B -> A member invitations, plus A -> C in the same batch.
  // The authorizing Team is formed afterwards (reverse direction) so
  // the open member invitations survive until the block cascade.
  const sentAB = sendPhones(A, [B.phone, C.phone]);
  const inviteB = sentAB.results[0], inviteC = sentAB.results[1];
  assert.equal(invitationRow(inviteB.invitationId).channel, 'member_push');
  const sentBA = sendPhones(B, [A.phone]);
  const inviteA = sentBA.results[0];
  makeTeam(B, A);
  assert.equal(inboxEvents(B, 'formation.delivery.member_push').length, 1);
  block(A, B);
  for (const invitation of [inviteB.invitationId, inviteA.invitationId]) {
    assert.equal(invitationRow(invitation).state, 'cancelled');
    assert.equal(tokenDigest(invitation), 'null');
    assert.equal(secretCount(invitation), 0);
  }
  // The other recipient in the same batch is untouched and deliverable.
  assert.equal(invitationRow(inviteC.invitationId).state, 'open');
  assert.notEqual(tokenDigest(inviteC.invitationId), 'null');
  assert.equal(batches(A, sentAB.inviteBatchId)[0].state, 'open');
  // Member invitation inbox projection is revoked for the blocked pair.
  assert.equal(inboxEvents(B, 'formation.delivery.member_push').length, 0);
  // Respond, preview, resend and reissue cannot revive the invitation.
  const respondMember = attempt(B,
    `public.invite_respond_member(${uuidLiteral(inviteB.invitationId)},` +
    `'accept',${uuidLiteral(key())})`);
  assert.equal(respondMember.result.error.code, 'INVITE_INVALID');
  sql(`update reel_private.invitation
    set last_dispatch_at=clock_timestamp()-interval '4 minutes',
      resend_available_at=clock_timestamp()-interval '1 minute'
    where id=$1::uuid`, [inviteB.invitationId]);
  assert.equal(manageRaw(A, 'resend', sentAB.inviteBatchId,
    inviteB.invitationId).message, 'INVALID_STATE');
  assert.equal(manageRaw(A, 'reissue', sentAB.inviteBatchId,
    inviteB.invitationId).message, 'INVALID_STATE');
  assert.equal(invitationRow(inviteB.invitationId).state, 'cancelled');
  // Unblock does not restore the terminated invitations.
  unblock(A, B);
  assert.equal(invitationRow(inviteB.invitationId).state, 'cancelled');
  assert.equal(manageRaw(A, 'resend', sentAB.inviteBatchId,
    inviteB.invitationId).message, 'INVALID_STATE');
  manage(A, 'cancel_batch', sentAB.inviteBatchId);
  manage(B, 'cancel_batch', sentBA.inviteBatchId);
});

await check('waiting acceptance cascade, notice once, summaries nulled', () => {
  const {A, B} = freshPair('Wait');
  const C = makeAccount('WaitC', {photo: true});
  const wB = waiting(A, B);
  const wC = waiting(A, C);
  // Authorizing Team in the reverse direction; wB stays waiting.
  makeTeam(B, A);
  assert.equal(photoAccess(A, B.photoId).ok, true);
  block(A, B);
  assert.equal(acceptanceRow(wB.acceptance).state, 'not_selected');
  assert.equal(invitationRow(wB.invitation).state, 'not_selected');
  assert.equal(tokenDigest(wB.invitation), 'null');
  // Exactly one uniform not_selected notice to the accepter; the
  // accepted relation notice is revoked from the inviter's inbox.
  assert.equal(outboxCount('formation.invitation.not_selected',
    wB.acceptance, B), 1);
  assert.equal(inboxEvents(B, 'formation.invitation.not_selected').length, 1);
  assert.equal(inboxEvents(A, 'formation.invitation.accepted')
    .filter(e => e.destinationId === wB.batch).length, 0);
  // The other waiting accepter in another batch is preserved.
  assert.equal(acceptanceRow(wC.acceptance).state, 'waiting');
  // Wait status and acceptance list expose no partner profile/photo.
  const status = waitStatus(B, wB.batch);
  assert.equal(status.state, 'not_selected');
  assert.equal(status.inviterProfileSummary.nickname, null);
  assert.equal(status.inviterProfileSummary.photoRef, null);
  const acceptances = rpc(A, 'select public.invite_acceptances($1::uuid)',
    [wB.batch]).acceptances;
  assert.equal(acceptances[0].accepterProfileSummary.nickname, null);
  assert.equal(photoAccess(A, B.photoId).sqlstate, 'PT404');
  assert.equal(photoAccess(B, A.photoId).sqlstate, 'PT404');
  // Choose after block cannot create a Team from the terminated wait.
  chooseError(A, wB.batch, wB.acceptance, 'PT409', 'INVALID_STATE');
  assert.equal(teamCountForAcceptance(wB.acceptance), 0);
  // Duplicate block sends no second notice.
  block(A, B);
  assert.equal(outboxCount('formation.invitation.not_selected',
    wB.acceptance, B), 1);
  unblock(A, B);
  assert.equal(acceptanceRow(wB.acceptance).state, 'not_selected');
  // Reverse direction: a new waiting acceptance plus a reverse Team,
  // then the accepter blocks the inviter; the wait ends the same way
  // and no notice reveals who blocked.
  const w2 = waiting(A, B);
  makeTeam(B, A);
  block(B, A);
  assert.equal(acceptanceRow(w2.acceptance).state, 'not_selected');
  assert.equal(outboxCount('formation.invitation.not_selected',
    w2.acceptance, B), 0);
  assert.equal(outboxCount('formation.invitation.withdrawn',
    w2.acceptance, A), 0);
  unblock(B, A);
  manage(A, 'cancel_batch', wC.batch);
});

await check('active team and approved condition cascade is audit-only', () => {
  const {A, B, teamId, batch, acceptance} = freshTeam('TeamCascade');
  const otherPartner = makeAccount('TeamOtherPartner', {photo: true});
  const otherWait = waiting(A, otherPartner);
  const other = {teamId: choose(A, otherWait.batch,
    otherWait.acceptance).team.teamId};
  saveProfile(A, teamId, '차단팀', 0);
  const saved = saveCondition(A, teamId, 0);
  decide(B, teamId, saved.condition, 'approve');
  const before = conditionCounts(teamId);
  assert.deepEqual(before, {profiles: 1, versions: 1, approvals: 2,
    state: 'approved'});
  assert.equal(registryCount(A), 2);
  block(B, A);
  const row = teamRow(teamId);
  assert.equal(row.state, 'disbanded');
  assert.equal(row.disbandReason, 'block_cascade');
  assert.equal(row.disbandedBy, B.id);
  assert.equal(pairRegistry(A, B), 0);
  assert.equal(registryCount(A), 1);
  assert.equal(registryCount(B), 0);
  // Selected acceptance evidence and condition rows are preserved
  // exactly; nothing is rewritten or deleted.
  assert.equal(acceptanceRow(acceptance).state, 'selected');
  assert.equal(acceptanceRow(acceptance).teamId, teamId);
  assert.deepEqual(conditionCounts(teamId), before);
  // Exactly one disbanded notice, to the non-blocker only.
  assert.equal(outboxCount('formation.team.disbanded', teamId, A), 1);
  assert.equal(outboxCount('formation.team.disbanded', teamId, B), 0);
  assert.equal(inboxEvents(A, 'formation.team.disbanded').length, 1);
  // Relation notices (selected, profile, condition) are revoked.
  assert.equal(inboxEvents(B, 'formation.invitation.selected')
    .filter(e => e.destinationId === batch).length, 0);
  assert.equal(inboxEvents(B, 'formation.team.profile_updated').length, 0);
  assert.equal(inboxEvents(B, 'formation.team.condition_saved').length, 0);
  assert.equal(inboxEvents(A, 'formation.team.condition_approved').length, 0);
  // Every relation read/write/replay path fails closed.
  detailError(A, teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  detailError(B, teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  attemptError(A, `public.team_condition_get(${uuidLiteral(teamId)})`,
    'PT404', 'RESOURCE_NOT_FOUND');
  attemptError(A, profileExpr(teamId, '새이름', 1, key()),
    'PT404', 'RESOURCE_NOT_FOUND');
  attemptError(B, conditionExpr(teamId, 1, key()),
    'PT404', 'RESOURCE_NOT_FOUND');
  attemptError(B, decideExpr(teamId, saved.condition.conditionVersionId,
    1, 'approve', key()), 'PT404', 'RESOURCE_NOT_FOUND');
  assert.equal(photoAccess(A, B.photoId).sqlstate, 'PT404');
  assert.equal(myTeams(B).teams.length, 0);
  assert.equal(myTeams(A).teams.length, 1);
  // The other Team is untouched.
  assert.equal(teamRow(other.teamId).state, 'active');
  // Duplicate block: no second dissolution or notice.
  block(B, A);
  assert.equal(outboxCount('formation.team.disbanded', teamId, A), 1);
  assert.equal(teamRow(teamId).revision, row.revision);
  // Unblock restores nothing.
  unblock(B, A);
  assert.equal(teamRow(teamId).state, 'disbanded');
  detailError(A, teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  assert.deepEqual(conditionCounts(teamId), before);
  leave(A, other.teamId);
});

await check('unblock non-restoration and explicit re-formation', () => {
  const {A, B, teamId} = freshTeam('Reform');
  block(A, B);
  assert.equal(teamRow(teamId).state, 'disbanded');
  // While blocked, a new explicit procedure cannot form a Team.
  const link = createLink(A);
  const token = tokenFromLink(link.linkUrl);
  assert.equal(previewRaw(B, token).result.error.code, 'INVITE_INVALID');
  assert.equal(respondRaw(B, token, 'accept').result.error.code,
    'INVITE_INVALID');
  // A reverse block row alone also prevents re-formation after A
  // unblocks (fixture row: B has no authorized relation to create it
  // through the public RPC once the Team is dissolved).
  insertBlockRow(B, A);
  unblock(A, B);
  assert.equal(respondRaw(B, token, 'accept').result.error.code,
    'INVITE_INVALID');
  unblock(B, A);
  // Only with both directions clear does a new explicit accept+choose
  // form a new Team; the old Team and acceptance stay terminated.
  const accepted = respond(B, token, 'accept');
  assert.equal(accepted.state, 'waiting');
  const chosen = choose(A, link.inviteBatchId, accepted.acceptanceId);
  assert.notEqual(chosen.team.teamId, teamId);
  assert.equal(teamRow(teamId).state, 'disbanded');
  assert.equal(teamRow(chosen.team.teamId).state, 'active');
  leave(A, chosen.team.teamId);
  // A block row that never cascaded (direct SQL/fixture boundary) must
  // not resurrect the live Team on unblock: unblock heals the cascade
  // before removing the directional row.
  const heal = freshTeam('UnblockHeal');
  sql(`insert into reel_private.formation_block(blocker, blocked)
    values ($1::uuid, $2::uuid)`, [heal.A.id, heal.B.id]);
  assert.equal(teamRow(heal.teamId).state, 'active');
  unblock(heal.A, heal.B);
  assert.equal(teamRow(heal.teamId).state, 'disbanded');
  assert.equal(blockRow(heal.A, heal.B), false);
});

await check('send to blocked member is uniform and never revives', () => {
  const {A, B} = freshPair('Suppressed');
  insertBlockRow(B, A);
  const sendKey = key();
  const sent = sendPhones(A, [B.phone], sendKey);
  const invite = sent.results[0];
  // Uniform response: indistinguishable from a queued phone invite.
  assert.equal(invite.state, 'open');
  assert.equal(invite.dispatchState, 'queued');
  assert.equal(invite.dispatchAttempt, 1);
  // Stored open with a dead token: no secret, intent or inbox row, so
  // it can never be delivered or responded to.
  assert.equal(invitationRow(invite.invitationId).state, 'open');
  assert.equal(tokenDigest(invite.invitationId), 'null');
  assert.equal(secretCount(invite.invitationId), 0);
  assert.equal(intentCount(invite.invitationId), 0);
  assert.equal(inboxEvents(B, 'formation.delivery.member_push')
    .filter(e => e.destinationId === invite.invitationId).length, 0);
  // Batch projection is uniform too: open batch, open invitation, and
  // dispatch state still queued immediately after send, exactly like a
  // normal invitation whose worker has not committed yet. An instant
  // 'sent' here would reveal the block.
  const projected = batches(A, sent.inviteBatchId)[0];
  assert.equal(projected.state, 'open');
  assert.equal(projected.invitations[0].state, 'open');
  assert.equal(projected.invitations[0].dispatchState, 'queued');
  // Steady state mimics a delivered invitation once the normal worker
  // latency has passed.
  sql(`update reel_private.invitation
    set last_dispatch_at=clock_timestamp()-interval '1 minute'
    where id=$1::uuid`, [invite.invitationId]);
  assert.equal(batches(A, sent.inviteBatchId)[0]
    .invitations[0].dispatchState, 'sent');
  // A duplicate block (heal cascade) must not terminate the suppressed
  // invitation or change its projection: that state change would
  // reveal the block to the inviter.
  block(B, A);
  assert.equal(invitationRow(invite.invitationId).state, 'open');
  assert.equal(batches(A, sent.inviteBatchId)[0].invitations[0].state,
    'open');
  // Same-key replay stays uniform and creates nothing new.
  const replay = sendPhones(A, [B.phone], sendKey);
  assert.equal(replay.results[0].invitationId, invite.invitationId);
  assert.equal(replay.results[0].state, 'open');
  // A second send with a new key is the normal duplicate rejection,
  // not a fresh suppressed invitation (no block oracle).
  const duplicate = attempt(A,
    `public.invite_send_phones(jsonb_build_array(` +
    `jsonb_build_object('phone_e164',${lit(B.phone)})),` +
    `${uuidLiteral(key())},${lit(secretKey)})`);
  assert.equal(duplicate.message, 'DUPLICATE_REQUEST');
  // Resend is too-soon first, then mimics the normal progression
  // without creating token/secret/intent.
  assert.equal(manageRaw(A, 'resend', sent.inviteBatchId,
    invite.invitationId).result.error.code, 'INVITE_RESEND_TOO_SOON');
  sql(`update reel_private.invitation
    set last_dispatch_at=clock_timestamp()-interval '4 minutes',
      resend_available_at=clock_timestamp()-interval '1 minute'
    where id=$1::uuid`, [invite.invitationId]);
  const resent = manage(A, 'resend', sent.inviteBatchId,
    invite.invitationId);
  assert.equal(resent.invitation.state, 'open');
  // The resend response itself must look like a fresh queued attempt,
  // not an already-delivered one.
  assert.equal(resent.invitation.dispatchState, 'queued');
  assert.equal(resent.invitation.dispatchAttempt, 2);
  assert.equal(tokenDigest(invite.invitationId), 'null');
  assert.equal(secretCount(invite.invitationId), 0);
  assert.equal(intentCount(invite.invitationId), 0);
  const reissued = manage(A, 'reissue', sent.inviteBatchId,
    invite.invitationId);
  assert.equal(reissued.invitation.state, 'open');
  assert.equal(reissued.invitation.dispatchState, 'queued');
  assert.equal(reissued.linkAvailable, false);
  assert.equal(tokenDigest(invite.invitationId), 'null');
  assert.equal(intentCount(invite.invitationId), 0);
  // Unblock does not revive it: respond and resend stay dead, and the
  // duplicate guard still applies until expiry or inviter cancel.
  unblock(B, A);
  const respondMember = attempt(B,
    `public.invite_respond_member(${uuidLiteral(invite.invitationId)},` +
    `'accept',${uuidLiteral(key())})`);
  assert.equal(respondMember.result.error.code, 'INVITE_INVALID');
  sql(`update reel_private.invitation
    set last_dispatch_at=clock_timestamp()-interval '4 minutes',
      resend_available_at=clock_timestamp()-interval '1 minute'
    where id=$1::uuid`, [invite.invitationId]);
  manage(A, 'resend', sent.inviteBatchId, invite.invitationId);
  assert.equal(intentCount(invite.invitationId), 0);
  assert.equal(inboxEvents(B, 'formation.delivery.member_push')
    .filter(e => e.destinationId === invite.invitationId).length, 0);
  // Inviter cancel has normal revision parity, and the delivered
  // dispatch state survives termination exactly like a normal
  // invitation cancelled after worker commit (no sent->queued oracle).
  sql(`update reel_private.invitation
    set last_dispatch_at=clock_timestamp()-interval '1 minute'
    where id=$1::uuid`, [invite.invitationId]);
  assert.equal(batches(A, sent.inviteBatchId)[0]
    .invitations[0].dispatchState, 'sent');
  const beforeCancel = invitationRow(invite.invitationId);
  const cancelled = manage(A, 'cancel_invitation', sent.inviteBatchId,
    invite.invitationId);
  assert.equal(cancelled.invitation.state, 'cancelled');
  assert.equal(cancelled.invitation.dispatchState, 'sent');
  assert.equal(cancelled.invitation.revision, beforeCancel.revision + 1);
  // After cancel a fresh send is a new, live invitation.
  const fresh = sendPhones(A, [B.phone]);
  assert.notEqual(fresh.results[0].invitationId, invite.invitationId);
  assert.equal(invitationRow(fresh.results[0].invitationId).state, 'open');
  assert.notEqual(tokenDigest(fresh.results[0].invitationId), 'null');
  manage(A, 'cancel_batch', fresh.inviteBatchId);
});

await check('report independence, privacy and validation', () => {
  const {A, B, teamId, batch, acceptance} = freshTeam('Report');
  const reportKey = key();
  const first = report(A, B, 'harassment', {team_id: teamId},
    'synthetic statement', reportKey);
  assert.equal(first.state, 'submitted');
  assert.ok(first.reportId);
  // Same-key replay returns the same report; a new key is a new
  // submission; same key with a different payload conflicts.
  assert.equal(report(A, B, 'harassment', {team_id: teamId},
    'synthetic statement', reportKey).reportId, first.reportId);
  assert.notEqual(report(A, B, 'harassment', {team_id: teamId},
    'synthetic statement').reportId, first.reportId);
  reportError(A, B, 'spam', null, null,
    'PT422', 'IDEMPOTENCY_KEY_CONFLICT', reportKey);
  // Report alone changes nothing: no block, Team/invitation intact,
  // no notice to the target, target list reveals nothing.
  assert.equal(blockRow(A, B), false);
  assert.equal(teamRow(teamId).state, 'active');
  assert.equal(acceptanceRow(acceptance).state, 'selected');
  assert.deepEqual(safetyList(B).reports, []);
  assert.equal(inbox(B).filter(e => e.destinationId === teamId &&
    e.eventType.includes('report')).length, 0);
  const listA = safetyList(A);
  assert.equal(listA.reports.length, 2);
  assert.equal(listA.reports[0].state, 'submitted');
  assert.equal('targetUserRef' in listA.reports[0], false);
  assert.equal('reasonCode' in listA.reports[0], false);
  assert.equal('statement' in listA.reports[0], false);
  // Validation: self, nonexistent, reason shape, statement bounds,
  // unknown context keys and non-shared team context.
  reportError(A, A, 'harassment', null, null,
    'PT422', 'VALIDATION_FAILED');
  reportError(A, id(), 'harassment', null, null,
    'PT404', 'RESOURCE_NOT_FOUND');
  reportError(A, B, 'Harassment!', null, null,
    'PT422', 'VALIDATION_FAILED');
  reportError(A, B, '', null, null, 'PT422', 'VALIDATION_FAILED');
  reportError(A, B, 'spam\n', null, null, 'PT422', 'VALIDATION_FAILED');
  reportError(A, B, 'harassment', null, 'line\rbreak',
    'PT422', 'VALIDATION_FAILED');
  reportError(A, B, 'harassment', null, 'x'.repeat(2001),
    'PT422', 'VALIDATION_FAILED');
  reportError(A, B, 'harassment', null, '',
    'PT422', 'VALIDATION_FAILED');
  reportError(A, B, 'harassment', {group_id: id()}, null,
    'PT422', 'VALIDATION_FAILED');
  reportError(A, B, 'harassment', {team_id: 'not-a-uuid'}, null,
    'PT422', 'VALIDATION_FAILED');
  const C = makeAccount('ReportC', {photo: true});
  reportError(A, C, 'harassment', {team_id: teamId}, null,
    'PT404', 'RESOURCE_NOT_FOUND');
  reportError(C, B, 'harassment', {team_id: teamId}, null,
    'PT404', 'RESOURCE_NOT_FOUND');
  // Statement is stored only as private evidence.
  assert.equal(scalar(`select statement from reel_private.safety_report
    where id=$1::uuid`, [first.reportId]), 'synthetic statement');
  assert.equal(scalar(`select count(*) from reel_private.receipt
    where principal_id=$1::uuid
      and envelope::text like '%synthetic statement%'`, [A.id]), '0');
  assert.equal(scalar(`select count(*) from reel_private.outbox
    where aggregate_id=$1::uuid`, [first.reportId]), '0');
  leave(A, teamId);
  // Reporting after dissolution with the shared-team context still
  // works as evidence; block and report remain independent both ways.
  assert.equal(report(B, A, 'harassment', {team_id: teamId}).state,
    'submitted');
  // Report history alone is not a block-authorized relation (Q5).
  blockError(A, B, 'PT404', 'RESOURCE_NOT_FOUND');
  assert.equal(report(A, B, 'spam').state, 'submitted');
  assert.equal(safetyList(A).reports.length, 3);
  assert.equal(batch.length, 36);
});

await check('inbox relation backstop and mark-read revocation', () => {
  const {A, B, teamId, batch} = freshTeam('InboxRel');
  saveCondition(A, teamId, 0);
  const selected = inboxEvents(B, 'formation.invitation.selected')[0];
  const condition = inboxEvents(B, 'formation.team.condition_saved')[0];
  assert.ok(selected && condition);
  // Simulate a projection that escaped cascade revocation: the
  // event-aware relation check still fails closed after block, and
  // mark-read revokes it instead of confirming it.
  block(A, B);
  sql(`update reel_private.local_inbox set revoked_at=null
    where event_id in ($1::uuid,$2::uuid)`,
    [selected.eventId, condition.eventId]);
  assert.equal(inboxEvents(B, 'formation.invitation.selected').length, 0);
  assert.equal(inboxEvents(B, 'formation.team.condition_saved').length, 0);
  const mark = attempt(B,
    `public.formation_inbox_mark_read(${uuidLiteral(selected.eventId)})`);
  assert.equal(mark.result.error.code, 'RESOURCE_NOT_FOUND');
  assert.equal(bool(`select revoked_at is not null
    from reel_private.local_inbox where event_id=$1::uuid`,
    [selected.eventId]), true);
  // Termination notice remains listable and markable.
  const disbanded = inboxEvents(B, 'formation.team.disbanded')[0];
  assert.ok(disbanded);
  const read = rpc(B, 'select public.formation_inbox_mark_read($1::uuid)',
    [disbanded.eventId]);
  assert.equal(read.read, true);
  assert.equal(batch.length, 36);
  unblock(A, B);
});

await check('worker claim then block: dispatch revalidation', async () => {
  const claimEvent = event => {
    sql(`update reel_private.outbox
      set available_at=clock_timestamp()+interval '1 day'
      where acked_at is null and id<>$1::uuid`, [event]);
    const claim = json(`select jsonb_build_object(
        'id',id,'fence',fence) from reel_private.outbox_claim(60)
      where id=$1::uuid`, [event]);
    sql(`update reel_private.outbox
      set available_at=clock_timestamp()-interval '1 second'
      where acked_at is null and outcome is null and id<>$1::uuid`,
      [event]);
    return claim;
  };
  const {A, B} = freshPair('Worker');
  const sent = sendPhones(A, [B.phone]);
  makeTeam(B, A);
  const invitation = sent.results[0].invitationId;
  const deliveryEvent = scalar(
    `select event_id from reel_private.invitation_delivery_intent
     where invitation_id=$1::uuid`, [invitation]);
  // Claim the delivery intent, then block, then try to dispatch.
  const claim = claimEvent(deliveryEvent);
  assert.ok(claim.fence);
  block(B, A);
  assert.equal(bool(`select reel_private.outbox_reauthorize(
    $1::uuid,$2::uuid)`, [deliveryEvent, claim.fence]), false);
  assert.equal(bool(`select reel_private.outbox_commit_local(
    $1::uuid,$2::uuid,'accepted',0)`, [deliveryEvent, claim.fence]), true);
  assert.equal(scalar(`select outcome from reel_private.outbox
    where id=$1::uuid`, [deliveryEvent]), 'unauthorized');
  assert.equal(scalar(`select count(*) from reel_private.local_outbox_effect
    where event_id=$1::uuid`, [deliveryEvent]), '0');
  unblock(B, A);

  // Relation notice claimed before block is unauthorized after it;
  // the disbanded termination notice remains dispatchable.
  const team = freshTeam('WorkerTeam');
  saveCondition(team.A, team.teamId, 0);
  const conditionEvent = scalar(`select id from reel_private.outbox
    where event_type='formation.team.condition_saved'
      and aggregate_id=$1::uuid and recipient=$2::uuid`,
    [team.teamId, team.B.id]);
  const conditionClaim = claimEvent(conditionEvent);
  block(team.A, team.B);
  assert.equal(bool(`select reel_private.outbox_commit_local(
    $1::uuid,$2::uuid,'accepted',0)`,
    [conditionEvent, conditionClaim.fence]), true);
  assert.equal(scalar(`select outcome from reel_private.outbox
    where id=$1::uuid`, [conditionEvent]), 'unauthorized');
  const disbandEvent = scalar(`select id from reel_private.outbox
    where event_type='formation.team.disbanded'
      and aggregate_id=$1::uuid and recipient=$2::uuid`,
    [team.teamId, team.B.id]);
  const disbandClaim = claimEvent(disbandEvent);
  assert.equal(bool(`select reel_private.outbox_reauthorize(
    $1::uuid,$2::uuid)`, [disbandEvent, disbandClaim.fence]), true);
  assert.equal(bool(`select reel_private.outbox_commit_local(
    $1::uuid,$2::uuid,'accepted',0)`,
    [disbandEvent, disbandClaim.fence]), true);
  assert.equal(scalar(`select outcome from reel_private.outbox
    where id=$1::uuid`, [disbandEvent]), 'accepted');
  unblock(team.A, team.B);

  // Leave (not block) also closes relation-notice dispatch: the
  // worker re-reads Team state under the guard locks.
  const leaveTeam = freshTeam('WorkerLeave');
  saveCondition(leaveTeam.A, leaveTeam.teamId, 0);
  const leaveEvent = scalar(`select id from reel_private.outbox
    where event_type='formation.team.condition_saved'
      and aggregate_id=$1::uuid and recipient=$2::uuid`,
    [leaveTeam.teamId, leaveTeam.B.id]);
  const leaveClaim = claimEvent(leaveEvent);
  leave(leaveTeam.A, leaveTeam.teamId);
  assert.equal(bool(`select reel_private.outbox_commit_local(
    $1::uuid,$2::uuid,'accepted',0)`,
    [leaveEvent, leaveClaim.fence]), true);
  assert.equal(scalar(`select outcome from reel_private.outbox
    where id=$1::uuid`, [leaveEvent]), 'unauthorized');

  // An accepted notice is not dispatchable once the wait ended.
  const waitPair = freshPair('WorkerAccepted');
  const w = waiting(waitPair.A, waitPair.B);
  const acceptedEvent = scalar(`select id from reel_private.outbox
    where event_type='formation.invitation.accepted'
      and aggregate_id=$1::uuid and recipient=$2::uuid`,
    [w.acceptance, waitPair.A.id]);
  const acceptedClaim = claimEvent(acceptedEvent);
  manage(waitPair.A, 'close_unselected', w.batch);
  assert.equal(bool(`select reel_private.outbox_commit_local(
    $1::uuid,$2::uuid,'accepted',0)`,
    [acceptedEvent, acceptedClaim.fence]), true);
  assert.equal(scalar(`select outcome from reel_private.outbox
    where id=$1::uuid`, [acceptedEvent]), 'unauthorized');
});

await check('cascade forced failure rolls back the whole block', () => {
  const {A, B, teamId, acceptance} = freshTeam('Rollback');
  const sent = sendPhones(B, [A.phone]);
  const openInvite = sent.results[0].invitationId;
  sql(`create function reel_private.test_fail_team_update()
    returns trigger language plpgsql set search_path='' as $$
    begin raise sqlstate 'P0002' using message='forced failure'; end $$;
    create trigger test_fail_team_update before update
    on reel_private.team for each row
    execute function reel_private.test_fail_team_update();`);
  const blockKey = key();
  try {
    blockError(A, B, 'P0002', 'forced failure', blockKey);
    // No partial commit: no block row, Team active, wait intact,
    // registry intact, no disbanded/not_selected notices.
    assert.equal(blockRow(A, B), false);
    assert.equal(teamRow(teamId).state, 'active');
    assert.equal(pairRegistry(A, B), 1);
    assert.equal(acceptanceRow(acceptance).state, 'selected');
    assert.equal(invitationRow(openInvite).state, 'open');
    assert.equal(outboxCount('formation.team.disbanded', teamId, B), 0);
    assert.equal(tokenDigest(openInvite) === 'null', false);
  } finally {
    sql(`drop trigger test_fail_team_update on reel_private.team;
      drop function reel_private.test_fail_team_update();`);
  }
  // The same key retries cleanly after the failure.
  assert.equal(block(A, B, blockKey).state, 'blocked');
  assert.equal(teamRow(teamId).state, 'disbanded');
  assert.equal(invitationRow(openInvite).state, 'cancelled');
  unblock(A, B);
});

await check('relation authorization oracle matrix', () => {
  const A = makeAccount('OracleA', {photo: true, phone: nextPhone()});
  const unrelated = makeAccount('OracleUnrelated', {photo: true});
  const reverseOnly = makeAccount('OracleReverse', {photo: true});
  insertBlockRow(reverseOnly, A);
  const reportOnly = makeAccount('OracleReport', {photo: true});
  report(A, reportOnly, 'spam');
  const waitingOnly = makeAccount('OracleWaiting', {photo: true});
  const w = waiting(A, waitingOnly);
  const inviteOnly = makeAccount('OracleInvite',
    {photo: true, phone: nextPhone()});
  const sent = sendPhones(A, [inviteOnly.phone]);
  const ended = makeAccount('OracleEnded', {photo: true});
  const endedTeam = makeTeam(A, ended);
  leave(A, endedTeam.teamId);
  // Every non-authorized relation class and a nonexistent UUID return
  // the identical PT404 for block and unblock, with no receipt,
  // operation or block row written by the denied attempts.
  for (const target of [unrelated, reverseOnly, reportOnly, waitingOnly,
    inviteOnly, ended, id()]) {
    blockError(A, target, 'PT404', 'RESOURCE_NOT_FOUND');
    unblockError(A, target, 'PT404', 'RESOURCE_NOT_FOUND');
  }
  assert.deepEqual(safetyList(A).blocks, []);
  assert.deepEqual(safetyTargets(A), []);
  assert.equal(scalar(`select count(*) from reel_private.receipt
    where principal_id=$1::uuid and action in
      ('safety_block','safety_unblock')`, [A.id]), '0');
  assert.equal(scalar(`select count(*) from reel_private.operation
    where action in ('safety_block','safety_unblock')
      and target_id in ($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,
        $6::uuid)`,
    [unrelated.id, reverseOnly.id, reportOnly.id, waitingOnly.id,
     inviteOnly.id, ended.id]), '0');
  assert.equal(acceptanceRow(w.acceptance).state, 'waiting');
  assert.equal(invitationRow(sent.results[0].invitationId).state, 'open');
  manage(A, 'cancel_batch', w.batch);
  manage(A, 'cancel_batch', sent.inviteBatchId);
  unblock(reverseOnly, A);
});

await check('restricted safety surface, projection privacy, general denial', () => {
  const R = makeAccount('RestrictedR', {photo: true, phone: nextPhone()});
  const B = makeAccount('RestrictedB', {photo: true, phone: nextPhone()});
  const C = makeAccount('RestrictedC', {photo: true});
  const D = makeAccount('RestrictedD', {photo: true});
  const teamB = makeTeam(R, B);
  const teamC = makeTeam(R, C);
  const pending = waiting(R, D);
  const otherLink = createLink(B);
  saveProfile(R, teamB.teamId, '제한팀', 0);
  const saved = saveCondition(R, teamB.teamId, 0);
  const before = conditionCounts(teamB.teamId);
  setAccountState(R, 'restricted');
  // Minimal projection: own active Teams only, exactly three fields.
  const targets = safetyTargets(R);
  assert.equal(targets.length, 2);
  for (const target of targets) {
    assert.deepEqual(Object.keys(target).sort(),
      ['partnerNickname', 'partnerUserRef', 'teamId']);
  }
  assert.deepEqual(targets.map(t => t.teamId).sort(),
    [teamB.teamId, teamC.teamId].sort());
  assert.equal(targets.find(t => t.teamId === teamB.teamId)
    .partnerNickname, B.nickname);
  // General Formation capability is not restored.
  attemptError(R, 'public.my_teams()', 'PT403', 'ACCOUNT_RESTRICTED');
  detailError(R, teamB.teamId, 'PT403', 'ACCOUNT_RESTRICTED');
  attemptError(R, profileExpr(teamB.teamId, '새이름', 1, key()),
    'PT403', 'ACCOUNT_RESTRICTED');
  attemptError(R, conditionExpr(teamB.teamId, 1, key()),
    'PT403', 'ACCOUNT_RESTRICTED');
  attemptError(R, `public.team_condition_get(${uuidLiteral(teamB.teamId)})`,
    'PT403', 'ACCOUNT_RESTRICTED');
  attemptError(R, decideExpr(teamB.teamId,
    saved.condition.conditionVersionId, 1, 'approve', key()),
    'PT403', 'ACCOUNT_RESTRICTED');
  attemptError(R, `public.invite_link_create(${uuidLiteral(key())},` +
    `${lit(secretKey)})`, 'PT403', 'ACCOUNT_RESTRICTED');
  attemptError(R, `public.invite_send_phones(jsonb_build_array(` +
    `jsonb_build_object('phone_e164',${lit(B.phone)})),` +
    `${uuidLiteral(key())},${lit(secretKey)})`,
    'PT403', 'ACCOUNT_RESTRICTED');
  chooseError(R, pending.batch, pending.acceptance,
    'PT403', 'ACCOUNT_RESTRICTED');
  assert.equal(respondRaw(R, tokenFromLink(otherLink.linkUrl), 'accept')
    .message, 'ACCOUNT_RESTRICTED');
  assert.equal(photoAccess(R, B.photoId).ok, false);
  // Safety actions and leave still work and stay atomic.
  assert.equal(report(R, B, 'harassment', {team_id: teamB.teamId}).state,
    'submitted');
  assert.equal(block(R, B).state, 'blocked');
  assert.deepEqual(safetyTargets(R).map(t => t.teamId), [teamC.teamId]);
  assert.deepEqual(conditionCounts(teamB.teamId), before);
  assert.equal(acceptanceRow(teamB.acceptance).state, 'selected');
  assert.equal(unblock(R, B).state, 'unblocked');
  assert.equal(leave(R, teamC.teamId).team.state, 'disbanded');
  assert.deepEqual(safetyTargets(R), []);
  assert.equal(registryCount(R), 0);
  assert.equal(outboxCount('formation.team.disbanded', teamC.teamId, C), 1);
  setAccountState(R, 'normal');
  manage(R, 'cancel_batch', pending.batch);
  manage(B, 'cancel_batch', otherLink.inviteBatchId);
});

await check('Q7 terminal decision repeat regression', () => {
  const {A, B, teamId} = freshTeam('Q7');
  const saved = saveCondition(A, teamId, 0);
  const decideKey = key();
  assert.equal(decide(B, teamId, saved.condition, 'approve', decideKey)
    .condition.state, 'approved');
  // Same-key replay and new-key repeat are idempotent successes with
  // no new approval evidence or notification.
  assert.equal(decide(B, teamId, saved.condition, 'approve', decideKey)
    .condition.state, 'approved');
  assert.equal(decide(B, teamId, saved.condition, 'approve')
    .condition.state, 'approved');
  assert.equal(conditionCounts(teamId).approvals, 2);
  assert.equal(outboxCount('formation.team.condition_approved', teamId, A), 1);
  // Opposite decision, same-key different payload and stale version
  // stay distinct errors.
  attemptError(B, decideExpr(teamId, saved.condition.conditionVersionId,
    1, 'reject', key()), 'PT409', 'INVALID_STATE');
  attemptError(B, decideExpr(teamId, saved.condition.conditionVersionId,
    1, 'reject', decideKey), 'PT422', 'IDEMPOTENCY_KEY_CONFLICT');
  const v2 = saveCondition(A, teamId, 1).condition;
  attemptError(B, decideExpr(teamId, saved.condition.conditionVersionId,
    1, 'approve', key()), 'PT409', 'VERSION_CONFLICT');
  assert.equal(decide(B, teamId, v2, 'approve').condition.state, 'approved');
  // Replay authorization is current: restricted replay is PT403 (the
  // safety exception does not cover condition decide), and after a
  // block dissolves the Team the same key is PT404.
  setAccountState(B, 'restricted');
  attemptError(B, decideExpr(teamId, saved.condition.conditionVersionId,
    1, 'approve', decideKey), 'PT403', 'ACCOUNT_RESTRICTED');
  setAccountState(B, 'normal');
  block(A, B);
  attemptError(B, decideExpr(teamId, saved.condition.conditionVersionId,
    1, 'approve', decideKey), 'PT404', 'RESOURCE_NOT_FOUND');
  unblock(A, B);
});

await check('block and report rate limits are bounded', () => {
  const {A, B} = freshTeam('Rate');
  const C = makeAccount('RateC', {photo: true});
  const otherTeam = makeTeam(A, C);
  sql(`update reel_private.formation_rate_config
    set window_seconds=60, max_attempts=2
    where scope in ('safety_block_actor','safety_report_actor');
    delete from reel_private.formation_rate_bucket`);
  try {
    assert.equal(block(A, B).state, 'blocked');
    assert.equal(unblock(A, B).state, 'unblocked');
    // Unauthorized targets are PT404 even with the budget exhausted:
    // the relation gate precedes rate consumption (no oracle).
    blockError(A, B, 'PT404', 'RESOURCE_NOT_FOUND');
    blockError(A, id(), 'PT404', 'RESOURCE_NOT_FOUND');
    // An authorized new block at the limit is RATE_LIMITED.
    const limited = attempt(A, blockExpr(C, key()));
    assert.equal(limited.result.error.code, 'RATE_LIMITED');
    assert.equal(blockRow(A, C), false);
    assert.equal(teamRow(otherTeam.teamId).state, 'active');
    // A pre-existing block row heals without consuming rate budget:
    // duplicate block at the limit still cascades.
    insertBlockRow(A, B);
    assert.equal(block(A, B).state, 'blocked');
    sql(`delete from reel_private.formation_block
      where blocker=$1::uuid and blocked=$2::uuid`, [A.id, B.id]);
    assert.equal(report(A, B, 'spam').state, 'submitted');
    assert.equal(report(A, B, 'spam').state, 'submitted');
    const limitedReport = attempt(A,
      reportExpr(B, 'spam', null, null, key()));
    assert.equal(limitedReport.result.error.code, 'RATE_LIMITED');
    assert.equal(scalar(`select count(*) from reel_private.safety_report
      where reporter=$1::uuid and target=$2::uuid`, [A.id, B.id]), '2');
  } finally {
    highRates();
  }
  leave(A, otherTeam.teamId);
});

// ---- Concurrency: real block writer, independent connections, lock
// barrier, both linearization orders for every race in the contract. --
const sendExpr = (phone, k = key()) =>
  `public.invite_send_phones(jsonb_build_array(` +
  `jsonb_build_object('phone_e164',${lit(phone)})),` +
  `${uuidLiteral(k)},${lit(secretKey)})`;
const respondExpr = (token, action, k = key()) =>
  `public.invite_respond(${lit(token)},${lit(action)},${uuidLiteral(k)})`;
const manageExpr = (action, batch, invitation, k = key()) =>
  `public.invite_manage(${lit(action)},${uuidLiteral(batch)},` +
  `${uuidLiteral(invitation)},null,${uuidLiteral(k)},${lit(secretKey)})`;

await check('race: block vs invite issue, both orders', async () => {
  // Issue first: the block cascade terminates the issued invitation.
  const one = freshTeam('RaceIssueOne');
  const issued = await stagedRace('reel-safety-issue-first',
    {account: one.A, expression: sendExpr(one.B.phone)},
    {account: one.B, expression: blockExpr(one.A, key())});
  assert.equal(issued.secondError, null);
  const issuedInvite = issued.firstResult.data.results[0].invitationId;
  assert.equal(invitationRow(issuedInvite).state, 'cancelled');
  assert.equal(tokenDigest(issuedInvite), 'null');
  unblock(one.B, one.A);
  // Block first: issue creates no valid invitation, response uniform.
  const two = freshTeam('RaceIssueTwo');
  const blockedFirst = await stagedRace('reel-safety-block-first-issue',
    {account: two.B, expression: blockExpr(two.A, key())},
    {account: two.A, expression: sendExpr(two.B.phone)});
  assert.equal(blockedFirst.secondError, null);
  const suppressed = blockedFirst.secondResult.data.results[0];
  assert.equal(suppressed.state, 'open');
  assert.equal(suppressed.dispatchState, 'queued');
  assert.equal(invitationRow(suppressed.invitationId).state, 'open');
  assert.equal(tokenDigest(suppressed.invitationId), 'null');
  assert.equal(secretCount(suppressed.invitationId), 0);
  assert.equal(intentCount(suppressed.invitationId), 0);
  unblock(two.B, two.A);
});

await check('race: block vs token reissue/resend, both orders', async () => {
  const one = freshPair('RaceReissueOne');
  const sentOne = sendPhones(one.A, [one.B.phone]);
  makeTeam(one.B, one.A);
  const inviteOne = sentOne.results[0].invitationId;
  const reissued = await stagedRace('reel-safety-reissue-first',
    {account: one.A,
     expression: manageExpr('reissue', sentOne.inviteBatchId, inviteOne)},
    {account: one.B, expression: blockExpr(one.A, key())});
  assert.equal(reissued.secondError, null);
  assert.equal(invitationRow(inviteOne).state, 'cancelled');
  assert.equal(tokenDigest(inviteOne), 'null');
  assert.equal(secretCount(inviteOne), 0);
  unblock(one.B, one.A);
  const two = freshPair('RaceReissueTwo');
  const sentTwo = sendPhones(two.A, [two.B.phone]);
  makeTeam(two.B, two.A);
  const inviteTwo = sentTwo.results[0].invitationId;
  sql(`update reel_private.invitation
    set last_dispatch_at=clock_timestamp()-interval '4 minutes',
      resend_available_at=clock_timestamp()-interval '1 minute'
    where id=$1::uuid`, [inviteTwo]);
  const blockedFirst = await stagedRace('reel-safety-block-first-reissue',
    {account: two.B, expression: blockExpr(two.A, key())},
    {account: two.A,
     expression: manageExpr('reissue', sentTwo.inviteBatchId, inviteTwo)});
  assert.match(String(blockedFirst.secondError?.message), /SQLSTATE=PT409/);
  assert.equal(invitationRow(inviteTwo).state, 'cancelled');
  assert.equal(tokenDigest(inviteTwo), 'null');
  // Resend after the block also cannot revive delivery.
  assert.equal(manageRaw(two.A, 'resend', sentTwo.inviteBatchId,
    inviteTwo).message, 'INVALID_STATE');
  assert.equal(intentCount(inviteTwo), 1);
  unblock(two.B, two.A);
});

await check('race: block vs accept and withdraw, both orders', async () => {
  // Accept first: the waiting relation alone does not authorize a
  // block, so the block is PT404 and the wait is preserved.
  const one = freshPair('RaceAcceptOne');
  const linkOne = createLink(one.A);
  const accepted = await stagedRace('reel-safety-accept-first',
    {account: one.B,
     expression: respondExpr(tokenFromLink(linkOne.linkUrl), 'accept')},
    {account: one.A, expression: blockExpr(one.B, key())});
  assert.match(String(accepted.secondError?.message), /SQLSTATE=PT404/);
  assert.equal(acceptanceRow(accepted.firstResult.data.acceptanceId).state,
    'waiting');
  assert.equal(blockRow(one.A, one.B), false);
  manage(one.A, 'cancel_batch', linkOne.inviteBatchId);
  // Block first: denied for the same reason; the accept then succeeds.
  const two = freshPair('RaceAcceptTwo');
  const linkTwo = createLink(two.A);
  blockError(two.A, two.B, 'PT404', 'RESOURCE_NOT_FOUND');
  const acceptedTwo = respond(two.B, tokenFromLink(linkTwo.linkUrl),
    'accept');
  assert.equal(acceptedTwo.state, 'waiting');
  manage(two.A, 'cancel_batch', linkTwo.inviteBatchId);
  // Withdraw first: withdrawn state is preserved, no not_selected.
  const three = freshPair('RaceWithdrawOne');
  const wThree = waiting(three.A, three.B);
  makeTeam(three.B, three.A);
  const withdrawn = await stagedRace('reel-safety-withdraw-first',
    {account: three.B,
     expression: `public.invite_withdraw(${uuidLiteral(wThree.acceptance)},` +
       `${uuidLiteral(key())})`},
    {account: three.A, expression: blockExpr(three.B, key())});
  assert.equal(withdrawn.secondError, null);
  assert.equal(acceptanceRow(wThree.acceptance).state, 'withdrawn');
  assert.equal(outboxCount('formation.invitation.not_selected',
    wThree.acceptance, three.B), 0);
  assert.equal(outboxCount('formation.invitation.withdrawn',
    wThree.acceptance, three.A), 1);
  unblock(three.A, three.B);
  // Block first: withdraw is the uniform invalid response.
  const four = freshPair('RaceWithdrawTwo');
  const wFour = waiting(four.A, four.B);
  makeTeam(four.B, four.A);
  const blockFirst = await stagedRace('reel-safety-block-first-withdraw',
    {account: four.A, expression: blockExpr(four.B, key())},
    {account: four.B,
     expression: `public.invite_withdraw(${uuidLiteral(wFour.acceptance)},` +
       `${uuidLiteral(key())})`});
  assert.equal(blockFirst.secondResult.error.code, 'INVITE_INVALID');
  assert.equal(acceptanceRow(wFour.acceptance).state, 'not_selected');
  assert.equal(outboxCount('formation.invitation.withdrawn',
    wFour.acceptance, four.A), 0);
  unblock(four.A, four.B);
});

await check('race: block vs choose and leave, both orders', async () => {
  // Choose first: the new Team authorizes the partner block, which
  // dissolves it in the same linearization.
  const one = freshPair('RaceChooseOne');
  const wOne = waiting(one.A, one.B);
  const chosen = await stagedRace('reel-safety-choose-first',
    {account: one.A,
     expression: chooseExpr(wOne.batch, wOne.acceptance, key())},
    {account: one.B, expression: blockExpr(one.A, key())});
  assert.equal(chosen.secondError, null);
  const chosenTeam = chosen.firstResult.data.team.teamId;
  assert.equal(teamRow(chosenTeam).state, 'disbanded');
  assert.equal(teamRow(chosenTeam).disbandReason, 'block_cascade');
  assert.equal(pairRegistry(one.A, one.B), 0);
  assert.equal(outboxCount('formation.team.disbanded', chosenTeam, one.A), 1);
  unblock(one.B, one.A);
  // Block first: a waiting relation alone does not authorize a block
  // (Q5), so the block is the uniform PT404 and choose then succeeds.
  // The denied block transaction holds the pair advisories while the
  // choose waits on the lock barrier.
  const two = freshPair('RaceChooseTwo');
  const wTwo = waiting(two.A, two.B);
  const blockSession = await actorSession('reel-safety-block-first-choose',
    two.B);
  const chooseSession = await actorSession('reel-safety-choose-after-block',
    two.A);
  try {
    const denied = JSON.parse(await blockSession.send(
      `do $$ declare r jsonb; begin
         begin
           r := (${blockExpr(two.A, key())});
           raise exception 'unauthorized block succeeded';
         exception when sqlstate 'PT404' then null;
         end;
       end $$;
       select jsonb_build_object('denied', true)`));
    assert.equal(denied.denied, true);
    // The denied RPC's subtransaction released its locks; re-acquire
    // the pair advisories in the same transaction so the choose below
    // provably waits on the lock barrier until the block commits.
    await blockSession.send(
      `select pg_advisory_xact_lock(hashtextextended(` +
      `'formation-inviter:' || '${two.A.id}', 0)), ` +
      `pg_advisory_xact_lock(hashtextextended(` +
      `'formation-inviter:' || '${two.B.id}', 0))`);
    const choosePromise = chooseSession.send(
      `select (${chooseExpr(wTwo.batch, wTwo.acceptance, key())})`);
    choosePromise.catch(() => {});
    await blocked('reel-safety-choose-after-block');
    await blockSession.send('commit');
    const chooseResult = JSON.parse(await choosePromise);
    await chooseSession.send('commit');
    assert.equal(chooseResult.data.team.state, 'active');
    leave(two.A, chooseResult.data.team.teamId);
  } finally {
    await blockSession.close(); await chooseSession.close();
  }
  assert.equal(blockRow(two.B, two.A), false);
  // Leave first: member_leave wins and the later block has no
  // authorized relation left, so it is PT404 with no second notice.
  const three = freshTeam('RaceLeaveOne');
  const left = await stagedRace('reel-safety-leave-first',
    {account: three.A, expression: leaveExpr(three.teamId, key())},
    {account: three.B, expression: blockExpr(three.A, key())});
  assert.match(String(left.secondError?.message), /SQLSTATE=PT404/);
  assert.equal(teamRow(three.teamId).disbandReason, 'member_leave');
  assert.equal(blockRow(three.B, three.A), false);
  assert.equal(outboxCount('formation.team.disbanded', three.teamId,
    three.B), 1);
  assert.equal(outboxCount('formation.team.disbanded', three.teamId,
    three.A), 0);
  assert.equal(pairRegistry(three.A, three.B), 0);
  // Block first: leave is the idempotent already-disbanded success,
  // slots are returned exactly once.
  const four = freshTeam('RaceLeaveTwo');
  const blockedRace = await stagedRace('reel-safety-block-first-leave',
    {account: four.A, expression: blockExpr(four.B, key())},
    {account: four.B, expression: leaveExpr(four.teamId, key())});
  assert.equal(blockedRace.secondError, null);
  assert.equal(blockedRace.secondResult.data.team.state, 'disbanded');
  assert.equal(teamRow(four.teamId).disbandReason, 'block_cascade');
  assert.equal(outboxCount('formation.team.disbanded', four.teamId,
    four.B), 1);
  assert.equal(registryCount(four.A), 0);
  assert.equal(registryCount(four.B), 0);
  unblock(four.A, four.B);
});

await check('race: block vs profile/condition save and decide', async () => {
  const one = freshTeam('RaceProfileOne');
  const profileFirst = await stagedRace('reel-safety-profile-first',
    {account: one.A, expression: profileExpr(one.teamId, '먼저팀', 0, key())},
    {account: one.B, expression: blockExpr(one.A, key())});
  assert.equal(profileFirst.secondError, null);
  assert.equal(teamRow(one.teamId).state, 'disbanded');
  assert.equal(conditionCounts(one.teamId).profiles, 1);
  unblock(one.B, one.A);
  const two = freshTeam('RaceProfileTwo');
  const blockFirstProfile = await stagedRace('reel-safety-block-first-profile',
    {account: two.B, expression: blockExpr(two.A, key())},
    {account: two.A, expression: profileExpr(two.teamId, '늦은팀', 0, key())});
  assert.match(String(blockFirstProfile.secondError?.message),
    /SQLSTATE=PT404/);
  assert.equal(conditionCounts(two.teamId).profiles, 0);
  unblock(two.B, two.A);
  const three = freshTeam('RaceConditionOne');
  const conditionFirst = await stagedRace('reel-safety-condition-first',
    {account: three.A, expression: conditionExpr(three.teamId, 0, key())},
    {account: three.B, expression: blockExpr(three.A, key())});
  assert.equal(conditionFirst.secondError, null);
  assert.equal(conditionCounts(three.teamId).versions, 1);
  assert.equal(conditionCounts(three.teamId).state, 'awaiting_peer');
  unblock(three.B, three.A);
  const four = freshTeam('RaceConditionTwo');
  const blockFirstCondition = await stagedRace(
    'reel-safety-block-first-condition',
    {account: four.B, expression: blockExpr(four.A, key())},
    {account: four.A, expression: conditionExpr(four.teamId, 0, key())});
  assert.match(String(blockFirstCondition.secondError?.message),
    /SQLSTATE=PT404/);
  assert.equal(conditionCounts(four.teamId).versions, 0);
  unblock(four.B, four.A);
  // Approve first: approval evidence is preserved audit-only.
  const five = freshTeam('RaceApproveOne');
  const savedFive = saveCondition(five.A, five.teamId, 0);
  const approveFirst = await stagedRace('reel-safety-approve-first',
    {account: five.B,
     expression: decideExpr(five.teamId,
       savedFive.condition.conditionVersionId, 1, 'approve', key())},
    {account: five.A, expression: blockExpr(five.B, key())});
  assert.equal(approveFirst.secondError, null);
  assert.equal(conditionCounts(five.teamId).state, 'approved');
  assert.equal(conditionCounts(five.teamId).approvals, 2);
  assert.equal(teamRow(five.teamId).state, 'disbanded');
  unblock(five.A, five.B);
  // Block first: no approval evidence is created after dissolution.
  const six = freshTeam('RaceApproveTwo');
  const savedSix = saveCondition(six.A, six.teamId, 0);
  const blockFirstApprove = await stagedRace(
    'reel-safety-block-first-approve',
    {account: six.A, expression: blockExpr(six.B, key())},
    {account: six.B,
     expression: decideExpr(six.teamId,
       savedSix.condition.conditionVersionId, 1, 'approve', key())});
  assert.match(String(blockFirstApprove.secondError?.message),
    /SQLSTATE=PT404/);
  assert.equal(conditionCounts(six.teamId).approvals, 1);
  assert.equal(conditionCounts(six.teamId).state, 'awaiting_peer');
  unblock(six.A, six.B);
  // Reject first vs block first, same invariant.
  const seven = freshTeam('RaceRejectOne');
  const savedSeven = saveCondition(seven.A, seven.teamId, 0);
  const rejectFirst = await stagedRace('reel-safety-reject-first',
    {account: seven.B,
     expression: decideExpr(seven.teamId,
       savedSeven.condition.conditionVersionId, 1, 'reject', key())},
    {account: seven.A, expression: blockExpr(seven.B, key())});
  assert.equal(rejectFirst.secondError, null);
  assert.equal(conditionCounts(seven.teamId).state, 'rejected');
  unblock(seven.A, seven.B);
});

await check('race: block vs photo/detail/replay authorization', async () => {
  const one = freshTeam('RacePhotoOne');
  const photoFirst = await stagedRace('reel-safety-photo-first',
    {account: one.A,
     expression: `public.formation_photo_access(${uuidLiteral(one.B.photoId)})`},
    {account: one.B, expression: blockExpr(one.A, key())});
  assert.equal(photoFirst.secondError, null);
  assert.ok(photoFirst.firstResult.data.objectName);
  assert.equal(photoAccess(one.A, one.B.photoId).sqlstate, 'PT404');
  unblock(one.B, one.A);
  const two = freshTeam('RacePhotoTwo');
  const blockFirstPhoto = await stagedRace('reel-safety-block-first-photo',
    {account: two.B, expression: blockExpr(two.A, key())},
    {account: two.A,
     expression: `public.formation_photo_access(${uuidLiteral(two.B.photoId)})`});
  assert.match(String(blockFirstPhoto.secondError?.message),
    /SQLSTATE=PT404/);
  unblock(two.B, two.A);
  const three = freshTeam('RaceDetailOne');
  const detailFirst = await stagedRace('reel-safety-detail-first',
    {account: three.A,
     expression: `public.team_detail(${uuidLiteral(three.teamId)})`},
    {account: three.B, expression: blockExpr(three.A, key())});
  assert.equal(detailFirst.secondError, null);
  assert.equal(detailFirst.firstResult.data.team.state, 'active');
  detailError(three.A, three.teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  unblock(three.B, three.A);
  // Receipt replay after block returns no relation payload.
  const four = freshTeam('RaceReplay');
  const saveKey = key();
  saveCondition(four.A, four.teamId, 0, saveKey);
  block(four.B, four.A);
  attemptError(four.A, conditionExpr(four.teamId, 0, saveKey),
    'PT404', 'RESOURCE_NOT_FOUND');
  unblock(four.B, four.A);
});

await check('race: mutual block, block vs unblock, duplicates', async () => {
  // Mutual block race: the first block dissolves the Team, so the
  // second has no authorized relation and is the uniform PT404.
  // Exactly one directional row and one disbanded notice result.
  const one = freshTeam('RaceMutual');
  const mutual = await stagedRace('reel-safety-mutual-block',
    {account: one.A, expression: blockExpr(one.B, key())},
    {account: one.B, expression: blockExpr(one.A, key())});
  assert.match(String(mutual.secondError?.message), /SQLSTATE=PT404/);
  assert.equal(blockRow(one.A, one.B), true);
  assert.equal(blockRow(one.B, one.A), false);
  assert.equal(teamRow(one.teamId).state, 'disbanded');
  assert.equal(outboxCount('formation.team.disbanded', one.teamId, one.B), 1);
  assert.equal(outboxCount('formation.team.disbanded', one.teamId, one.A), 0);
  unblock(one.A, one.B);
  // Unblock first, then block: no relation remains, so the block is
  // PT404 and the final state stays unblocked.
  const two = freshTeam('RaceToggleOne');
  block(two.A, two.B);
  const unblockFirst = await stagedRace('reel-safety-unblock-first',
    {account: two.A, expression: unblockExpr(two.B, key())},
    {account: two.A, expression: blockExpr(two.B, key())});
  assert.match(String(unblockFirst.secondError?.message),
    /SQLSTATE=PT404/);
  assert.equal(blockRow(two.A, two.B), false);
  // Block (duplicate) first, then unblock: final state unblocked.
  makeTeam(two.A, two.B);
  block(two.A, two.B);
  const blockFirst = await stagedRace('reel-safety-block-first-unblock',
    {account: two.A, expression: blockExpr(two.B, key())},
    {account: two.A, expression: unblockExpr(two.B, key())});
  assert.equal(blockFirst.secondError, null);
  assert.equal(blockRow(two.A, two.B), false);
  // Concurrent duplicate block, same key: one row, one notice.
  const three = freshTeam('RaceDupBlock');
  const dupKey = key();
  const dup = await stagedRace('reel-safety-dup-block',
    {account: three.A, expression: blockExpr(three.B, dupKey)},
    {account: three.A, expression: blockExpr(three.B, dupKey)});
  assert.equal(dup.secondError, null);
  assert.equal(dup.firstResult.data.block.blockedAt,
    dup.secondResult.data.block.blockedAt);
  assert.equal(outboxCount('formation.team.disbanded', three.teamId,
    three.B), 1);
  unblock(three.A, three.B);
  // Concurrent duplicate leave, same key: one dissolution, one notice.
  const dupLeaveTeam = freshTeam('RaceDupLeave');
  const leaveKey = key();
  const dupLeave = await stagedRace('reel-safety-dup-leave',
    {account: dupLeaveTeam.A,
     expression: leaveExpr(dupLeaveTeam.teamId, leaveKey)},
    {account: dupLeaveTeam.A,
     expression: leaveExpr(dupLeaveTeam.teamId, leaveKey)});
  assert.equal(dupLeave.secondError, null);
  assert.equal(dupLeave.secondResult.data.team.state, 'disbanded');
  assert.equal(outboxCount('formation.team.disbanded',
    dupLeaveTeam.teamId, dupLeaveTeam.B), 1);
  assert.equal(pairRegistry(dupLeaveTeam.A, dupLeaveTeam.B), 0);
  // Concurrent duplicate report, same key: one report row.
  const four = freshPair('RaceDupReport');
  const reportKey = key();
  const dupReport = await stagedRace('reel-safety-dup-report',
    {account: four.A,
     expression: reportExpr(four.B, 'spam', null, null, reportKey)},
    {account: four.A,
     expression: reportExpr(four.B, 'spam', null, null, reportKey)});
  assert.equal(dupReport.secondError, null);
  assert.equal(dupReport.firstResult.data.report.reportId,
    dupReport.secondResult.data.report.reportId);
  assert.equal(scalar(`select count(*) from reel_private.safety_report
    where reporter=$1::uuid and target=$2::uuid`,
    [four.A.id, four.B.id]), '1');
});

await check('race: block vs revoke and report independence', async () => {
  // Actor revoke first: the block writer observes the revoked guard.
  const one = freshTeam('RaceRevokeOne');
  const revokeSession = session('reel-safety-revoke-first');
  const blockSession = await actorSession('reel-safety-block-after-revoke',
    one.A);
  try {
    await revokeSession.send('begin');
    await revokeSession.send(
      `select reel_private.change_account_guard($1::uuid,true)`, [one.A.id]);
    const blockPromise = blockSession.send(
      `select (${blockExpr(one.B, key())})`);
    blockPromise.catch(() => {});
    await blocked('reel-safety-block-after-revoke');
    await revokeSession.send('commit');
    await assert.rejects(blockPromise, /SQLSTATE=PT404/);
  } finally {
    await revokeSession.close(); await blockSession.close();
  }
  assert.equal(blockRow(one.A, one.B), false);
  sql(`select reel_private.change_account_guard($1::uuid,false)`, [one.A.id]);
  // Block first: a concurrent target revoke linearizes after it and
  // the block relation stands.
  const two = freshTeam('RaceRevokeTwo');
  const blockFirst = await actorSession('reel-safety-block-first-revoke',
    two.A);
  const revokeSecond = session('reel-safety-revoke-after-block');
  try {
    await blockFirst.send(`select (${blockExpr(two.B, key())})`);
    const revokePromise = revokeSecond.send(
      `select reel_private.change_account_guard($1::uuid,true)`, [two.B.id]);
    revokePromise.catch(() => {});
    await blocked('reel-safety-revoke-after-block');
    await blockFirst.send('commit');
    await revokePromise;
  } finally {
    await blockFirst.close(); await revokeSecond.close();
  }
  assert.equal(blockRow(two.A, two.B), true);
  sql(`select reel_private.change_account_guard($1::uuid,false)`, [two.B.id]);
  unblock(two.A, two.B);
  // Report and block racing in either order both succeed and stay
  // independent.
  const three = freshTeam('RaceReportBlockOne');
  const reportFirst = await stagedRace('reel-safety-report-first',
    {account: three.A,
     expression: reportExpr(three.B, 'harassment',
       {team_id: three.teamId}, null, key())},
    {account: three.A, expression: blockExpr(three.B, key())});
  assert.equal(reportFirst.secondError, null);
  assert.equal(teamRow(three.teamId).state, 'disbanded');
  assert.equal(safetyList(three.A).reports.length, 1);
  unblock(three.A, three.B);
  const four = freshTeam('RaceReportBlockTwo');
  const blockFirstReport = await stagedRace('reel-safety-block-first-report',
    {account: four.A, expression: blockExpr(four.B, key())},
    {account: four.A,
     expression: reportExpr(four.B, 'harassment',
       {team_id: four.teamId}, null, key())});
  assert.equal(blockFirstReport.secondError, null);
  assert.equal(blockFirstReport.secondResult.data.report.state, 'submitted');
  unblock(four.A, four.B);
});

await check('race: minimal projection vs block, dissolve and revoke', async () => {
  // Projection first: it linearizes before the block and returns the
  // exact three-field target; afterwards the Team never reappears.
  const one = freshTeam('RaceTargetsOne');
  const targetsFirst = await stagedRace('reel-safety-targets-first',
    {account: one.B, expression: 'public.safety_team_targets()'},
    {account: one.A, expression: blockExpr(one.B, key())});
  assert.equal(targetsFirst.secondError, null);
  assert.deepEqual(targetsFirst.firstResult.data.teams, [{
    teamId: one.teamId, partnerUserRef: one.A.id,
    partnerNickname: one.A.nickname}]);
  assert.deepEqual(safetyTargets(one.B), []);
  unblock(one.A, one.B);
  // Block first: the waiting projection re-reads after the guard lock
  // and returns no stale Team.
  const two = freshTeam('RaceTargetsTwo');
  const blockFirst = await stagedRace('reel-safety-block-first-targets',
    {account: two.A, expression: blockExpr(two.B, key())},
    {account: two.B, expression: 'public.safety_team_targets()'});
  assert.equal(blockFirst.secondError, null);
  assert.deepEqual(blockFirst.secondResult.data.teams, []);
  unblock(two.A, two.B);
  // Dissolve (leave) first: same non-stale projection.
  const three = freshTeam('RaceTargetsThree');
  const leaveFirst = await stagedRace('reel-safety-leave-first-targets',
    {account: three.A, expression: leaveExpr(three.teamId, key())},
    {account: three.B, expression: 'public.safety_team_targets()'});
  assert.equal(leaveFirst.secondError, null);
  assert.deepEqual(leaveFirst.secondResult.data.teams, []);
  // Revoke first: the projection waits on the actor guard and is then
  // denied; no stale projection is returned.
  const four = freshTeam('RaceTargetsFour');
  const revokeSession = session('reel-safety-revoke-first-targets');
  const targetsSession = await actorSession(
    'reel-safety-targets-after-revoke', four.B);
  try {
    await revokeSession.send('begin');
    await revokeSession.send(
      `select reel_private.change_account_guard($1::uuid,true)`,
      [four.B.id]);
    const targetsPromise = targetsSession.send(
      'select (public.safety_team_targets())');
    targetsPromise.catch(() => {});
    await blocked('reel-safety-targets-after-revoke');
    await revokeSession.send('commit');
    await assert.rejects(targetsPromise, /SQLSTATE=PT404/);
  } finally {
    await revokeSession.close(); await targetsSession.close();
  }
  sql(`select reel_private.change_account_guard($1::uuid,false)`,
    [four.B.id]);
  leave(four.A, four.teamId);
});

await check('race: safety actions vs restriction transition and revoke', async () => {
  // Restriction transition first (guard writer holds the actor guard):
  // the waiting block then succeeds under the Q6 safety exception.
  const one = freshTeam('RaceRestrictOne');
  const restrictSession = session('reel-safety-restrict-first');
  const blockSession = await actorSession(
    'reel-safety-block-after-restrict', one.A);
  try {
    await restrictSession.send('begin');
    await restrictSession.send(
      `select reel_private.change_account_guard($1::uuid,false)`,
      [one.A.id]);
    await restrictSession.send(
      `update reel_private.user_account set account_state='restricted'
       where id=$1::uuid`, [one.A.id]);
    const blockPromise = blockSession.send(
      `select (${blockExpr(one.B, key())})`);
    blockPromise.catch(() => {});
    await blocked('reel-safety-block-after-restrict');
    await restrictSession.send('commit');
    const blockResult = JSON.parse(await blockPromise);
    await blockSession.send('commit');
    assert.equal(blockResult.data.block.state, 'blocked');
  } finally {
    await restrictSession.close(); await blockSession.close();
  }
  assert.equal(safetyList(one.A).blocks.length, 1);
  unblock(one.A, one.B);
  setAccountState(one.A, 'normal');
  // Block first, restriction second: the block linearizes as a normal
  // actor and the restriction applies afterwards without undoing it.
  const two = freshTeam('RaceRestrictTwo');
  const blockFirst = await actorSession('reel-safety-block-first-restrict',
    two.A);
  const restrictSecond = session('reel-safety-restrict-after-block');
  try {
    await blockFirst.send(`select (${blockExpr(two.B, key())})`);
    const restrictPromise = restrictSecond.send(
      `begin;
       select reel_private.change_account_guard('${two.A.id}', false);
       update reel_private.user_account set account_state='restricted'
       where id='${two.A.id}';
       commit;`);
    restrictPromise.catch(() => {});
    await blocked('reel-safety-restrict-after-block');
    await blockFirst.send('commit');
    await restrictPromise;
  } finally {
    await blockFirst.close(); await restrictSecond.close();
  }
  assert.equal(blockRow(two.A, two.B), true);
  assert.equal(safetyList(two.A).blocks.length, 1);
  unblock(two.A, two.B);
  setAccountState(two.A, 'normal');
  // Leave vs restriction transition: restriction first, the waiting
  // restricted leave still dissolves atomically.
  const three = freshTeam('RaceRestrictLeave');
  const restrictLeave = session('reel-safety-restrict-first-leave');
  const leaveSession = await actorSession(
    'reel-safety-leave-after-restrict', three.A);
  try {
    await restrictLeave.send('begin');
    await restrictLeave.send(
      `select reel_private.change_account_guard($1::uuid,false)`,
      [three.A.id]);
    await restrictLeave.send(
      `update reel_private.user_account set account_state='restricted'
       where id=$1::uuid`, [three.A.id]);
    const leavePromise = leaveSession.send(
      `select (${leaveExpr(three.teamId, key())})`);
    leavePromise.catch(() => {});
    await blocked('reel-safety-leave-after-restrict');
    await restrictLeave.send('commit');
    const leaveResult = JSON.parse(await leavePromise);
    await leaveSession.send('commit');
    assert.equal(leaveResult.data.team.state, 'disbanded');
  } finally {
    await restrictLeave.close(); await leaveSession.close();
  }
  assert.equal(pairRegistry(three.A, three.B), 0);
  setAccountState(three.A, 'normal');
  // Report vs revoke, both orders: revoke first denies the report;
  // report first stands and the revoke linearizes after it.
  const four = freshTeam('RaceReportRevoke');
  const revokeFirst = session('reel-safety-revoke-first-report');
  const reportSession = await actorSession(
    'reel-safety-report-after-revoke', four.A);
  try {
    await revokeFirst.send('begin');
    await revokeFirst.send(
      `select reel_private.change_account_guard($1::uuid,true)`,
      [four.A.id]);
    const reportPromise = reportSession.send(
      `select (${reportExpr(four.B, 'spam', null, null, key())})`);
    reportPromise.catch(() => {});
    await blocked('reel-safety-report-after-revoke');
    await revokeFirst.send('commit');
    await assert.rejects(reportPromise, /SQLSTATE=PT404/);
  } finally {
    await revokeFirst.close(); await reportSession.close();
  }
  sql(`select reel_private.change_account_guard($1::uuid,false)`,
    [four.A.id]);
  assert.equal(report(four.A, four.B, 'spam').state, 'submitted');
  leave(four.A, four.teamId);
});

restoreRates();
console.log('R2-D/R2-E-0b safety DB functional/security/concurrency PASS');
