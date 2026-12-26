// Real isolated PostgreSQL R2-A invitation tests. Synthetic accounts only;
// token/phone/key arguments use psql extended-protocol bindings.
import assert from 'node:assert/strict';
import {randomUUID, randomBytes, createHash, randomInt} from 'node:crypto';
import {execFileSync, spawn} from 'node:child_process';
import {setTimeout as delay} from 'node:timers/promises';
import {LocalWorkerPort} from '../local-worker.ts';
import {localWorkerTransactions} from '../local-worker-db.ts';
import {runInvitationWorkerOnce} from '../invitation-worker.ts';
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
  PGPASSWORD: process.env.REEL_TEST_PGPASSWORD || 'postgres',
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
const check = (name, action) => Promise.resolve().then(action)
  .then(() => console.log('PASS invitation: ' + name));

// R2-B (.009/.010): a registry row must reference a real Team whose source
// acceptance is selected for that Team, so same-team/limit fixtures build
// the whole batch->invitation->acceptance->team->registry chain in one
// transaction instead of inserting a synthetic registry row.
function insertActiveTeamFixture(inviter, accepter) {
  const fixture = {
    batchId: id(), invitationId: id(), acceptanceId: id(), teamId: id(),
  };
  sql(`begin;
    insert into reel_private.invite_batch(id,inviter,kind)
      values ('${fixture.batchId}','${inviter.id}','link');
    insert into reel_private.invitation_token(
      invitation_id,issuer,digest,expires_at)
      values ('${fixture.invitationId}','${inviter.id}',
        extensions.digest(convert_to('${fixture.teamId}','UTF8'),'sha256'),
        clock_timestamp()+interval '1 day');
    insert into reel_private.invitation(
      id,batch_id,inviter,kind,channel,state,expires_at,terminal_at,
      acceptance_id)
      values ('${fixture.invitationId}','${fixture.batchId}',
        '${inviter.id}','link','link_share','selected',
        clock_timestamp()+interval '1 day',clock_timestamp(),
        '${fixture.acceptanceId}');
    insert into reel_private.invite_acceptance(
      id,batch_id,invitation_id,inviter,accepter,state,wait_expires_at)
      values ('${fixture.acceptanceId}','${fixture.batchId}',
        '${fixture.invitationId}','${inviter.id}','${accepter.id}',
        'waiting',clock_timestamp()+interval '7 days');
    insert into reel_private.team(
      id,inviter,accepter,account_low,account_high,source_batch_id,
      source_acceptance_id)
      values ('${fixture.teamId}','${inviter.id}','${accepter.id}',
        least('${inviter.id}'::uuid,'${accepter.id}'::uuid),
        greatest('${inviter.id}'::uuid,'${accepter.id}'::uuid),
        '${fixture.batchId}','${fixture.acceptanceId}');
    insert into reel_private.formation_active_team_pair(
      account_low,account_high,team_id)
      values (least('${inviter.id}'::uuid,'${accepter.id}'::uuid),
        greatest('${inviter.id}'::uuid,'${accepter.id}'::uuid),
        '${fixture.teamId}');
    update reel_private.invite_acceptance
      set state='selected', selected_team_id='${fixture.teamId}'
      where id='${fixture.acceptanceId}';
    commit;`);
  return fixture;
}
function removeActiveTeamFixture(fixture) {
  sql(`begin;
    delete from reel_private.formation_active_team_pair
      where team_id='${fixture.teamId}';
    update reel_private.invite_acceptance
      set state='not_selected', terminal_at=clock_timestamp(),
        selected_team_id=null
      where id='${fixture.acceptanceId}';
    delete from reel_private.team where id='${fixture.teamId}';
    update reel_private.invitation set acceptance_id=null
      where id='${fixture.invitationId}';
    delete from reel_private.invite_acceptance
      where id='${fixture.acceptanceId}';
    delete from reel_private.invitation where id='${fixture.invitationId}';
    delete from reel_private.invitation_token
      where invitation_id='${fixture.invitationId}';
    delete from reel_private.invite_batch where id='${fixture.batchId}';
    commit;`);
}
// Dissolution-shaped cleanup for a Team created through the consume
// primitive: disband + registry delete in one transaction, acceptance
// stays selected (photo access then fails closed on the missing registry).
function dissolveTeamFixture(teamId, actor) {
  sql(`begin;
    update reel_private.team
      set state='disbanded', disbanded_at=clock_timestamp(),
        disbanded_by='${actor.id}', disband_reason='member_leave',
        revision=revision+1
      where id='${teamId}';
    delete from reel_private.formation_active_team_pair
      where team_id='${teamId}';
    commit;`);
}
// The consume contract requires the caller to create the Team row in the
// same transaction; .010 makes a synthetic team id fail at the registry FK.
const insertTeamRow = (teamId, inviter, accepter, batchId, acceptanceId) =>
  `insert into reel_private.team(
      id,inviter,accepter,account_low,account_high,source_batch_id,
      source_acceptance_id)
    values ('${teamId}','${inviter.id}','${accepter.id}',
      least('${inviter.id}'::uuid,'${accepter.id}'::uuid),
      greatest('${inviter.id}'::uuid,'${accepter.id}'::uuid),
      '${batchId}','${acceptanceId}');`;

function claimsPrefix(account) {
  if (!account) {
    return `begin;
set local role anon;
do $$ begin
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', 'anon', true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('role', 'anon', 'is_anonymous', true)::text, true);
end $$;
`;
  }
  return `begin;
set local role authenticated;
do $$ begin
  perform set_config('request.jwt.claim.sub', '${account.authId}', true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', '${account.authId}', 'session_id', '${account.sessionId}',
    'role', 'authenticated', 'is_anonymous', false)::text, true);
end $$;
`;
}
function rpcRaw(account, expression, params = []) {
  const statement = `select jsonb_build_object(
    'envelope', (${expression}),
    'status', current_setting('response.status', true))`;
  return JSON.parse(run(claimsPrefix(account) + q(statement, params) + 'commit;\n'));
}
function rpc(account, expression, params = []) {
  const result = rpcRaw(account, expression, params);
  assert.ok(result.envelope.data, 'RPC returned error envelope');
  return result.envelope.data;
}
function rpcError(account, expression, params, status, code) {
  const result = rpcRaw(account, expression, params);
  assert.equal(result.status, String(status));
  assert.equal(result.envelope.error?.code, code);
  return result.envelope.error;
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

const workerDb = localWorkerTransactions((statement, params) => sql(statement, params));
const workerPort = new LocalWorkerPort(workerDb, 60, 0);
const workerTransactions = {
  async describe(eventId) {
    const value = scalar(`select jsonb_build_object(
      'eventId', o.id, 'eventType', o.event_type,
      'channel', d.channel, 'invitationId', d.invitation_id,
      'issuerId', d.issuer, 'generation', d.generation,
      'attempt', d.attempt)
      from reel_private.outbox o
      left join reel_private.invitation_delivery_intent d on d.event_id=o.id
      where o.id=$1::uuid`, [eventId]);
    if (!value) return null;
    const parsed = JSON.parse(value);
    return {
      ...parsed,
      generation: parsed.generation === null ? null : BigInt(parsed.generation),
      attempt: parsed.attempt === null ? null : BigInt(parsed.attempt),
    };
  },
  async secret(invitationId, issuerId, runtimeKey) {
    const value = scalar(
      'select reel_private.invitation_secret_get($1::uuid,$2::uuid,$3)',
      [invitationId, issuerId, runtimeKey]);
    return value ? JSON.parse(value) : null;
  },
};
async function drainWorker(outcome = 'accepted', runtimeKey = secretKey) {
  for (let i = 0; i < 300; i++) {
    const result = await runInvitationWorkerOnce(
      workerPort, workerTransactions, outcome, runtimeKey);
    if (result === 'idle') return;
    assert.notEqual(result, 'stale', 'worker drain went stale');
    if (result === 'retry') {
      sql(`update reel_private.outbox
        set available_at=clock_timestamp()-interval '1 second'
        where acked_at is null`);
    }
  }
  throw new Error('worker drain did not become idle');
}

function makeAccount(nickname, options = {}) {
  const account = {
    id: id(), authId: id(), sessionId: id(), nickname,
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
    values ('${account.id}','${nickname}','synthetic intro','Mapo',
      ${options.candidateDisclosure === false ? 'false' : 'true'},
      ${options.declaredAge ?? 'null'},
      ${options.declaredGender ? `'${options.declaredGender}'` : 'null'})`);
  if (account.phone) {
    sql(`update auth.users set phone=$2, phone_confirmed_at=clock_timestamp()
      where id=$1::uuid`, [account.authId, account.phone.replace('+', '')]);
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
function setRate(scope, maxAttempts, windowSeconds = 3600) {
  sql(`update reel_private.formation_rate_config
    set max_attempts=$2::integer, window_seconds=$3::integer
    where scope=$1`, [scope, String(maxAttempts), String(windowSeconds)]);
  sql('delete from reel_private.formation_rate_bucket');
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
function highRates() {
  sql(`update reel_private.formation_rate_config
    set window_seconds=3600, max_attempts=10000;
    delete from reel_private.formation_rate_bucket`);
}

const A = makeAccount('InviterA', {
  phone: syntheticPhone(1), photo: true, pass: 'verified',
  verifiedAge: 26, verifiedGender: 'male',
  declaredAge: 25, declaredGender: 'male',
});
const B = makeAccount('AccepterB', {
  phone: syntheticPhone(2), photo: true, candidateDisclosure: false,
  declaredAge: 24, declaredGender: 'female',
});
const C = makeAccount('OtherC', {photo: true});
const D = makeAccount('BlockedD', {phone: syntheticPhone(4), photo: true});
const E = makeAccount('ExtraE', {photo: true});
const F = makeAccount('ExtraF', {photo: true});
const R = makeAccount('RestrictedR', {
  phone: syntheticPhone(3), state: 'restricted', photo: true,
});
const P = makeAccount('PendingP', {registration: false, photo: true});

const createLink = (actor = A, idempotencyKey = key()) => rpc(actor,
  'select public.invite_link_create($1::uuid,$2)', [idempotencyKey, secretKey]);
const tokenFromLink = link => {
  assert.match(link, /^reel:\/\/invite#invite_token=[0-9a-f]{64}$/);
  return link.split('#invite_token=')[1];
};
const preview = token => rpc(null,
  'select public.invite_preview($1)', [token]);
const previewError = token => rpcError(null,
  'select public.invite_preview($1)', [token], 404, 'INVITE_INVALID');
const respond = (actor, token, action, idempotencyKey = key()) => rpc(actor,
  'select public.invite_respond($1,$2,$3::uuid)',
  [token, action, idempotencyKey]);
const respondRaw = (actor, token, action, idempotencyKey = key()) => rpcRaw(actor,
  'select public.invite_respond($1,$2,$3::uuid)',
  [token, action, idempotencyKey]);
const manage = (actor, action, batch, invitation = null,
  expectedRevision = null, idempotencyKey = key()) => rpc(actor,
  `select public.invite_manage(
    $1,$2::uuid,
    nullif($3::uuid,'00000000-0000-4000-8000-000000000000'::uuid),
    nullif($4::bigint,0),$5::uuid,$6)`,
  [action, batch,
   invitation || '00000000-0000-4000-8000-000000000000',
   expectedRevision === null ? '0' : String(expectedRevision),
   idempotencyKey, secretKey]);
const manageRaw = (actor, action, batch, invitation = null,
  expectedRevision = null, idempotencyKey = key()) => rpcRaw(actor,
  `select public.invite_manage(
    $1,$2::uuid,
    nullif($3::uuid,'00000000-0000-4000-8000-000000000000'::uuid),
    nullif($4::bigint,0),$5::uuid,$6)`,
  [action, batch,
   invitation || '00000000-0000-4000-8000-000000000000',
   expectedRevision === null ? '0' : String(expectedRevision),
   idempotencyKey, secretKey]);
const sendPhones = (actor, phones, idempotencyKey = key()) => {
  const targets = phones.map((_, index) =>
    `jsonb_build_object('phone_e164',$${index + 1}::text)`).join(',');
  return rpc(actor,
    `select public.invite_send_phones(
      jsonb_build_array(${targets}),$${phones.length + 1}::uuid,$${phones.length + 2})`,
    [...phones, idempotencyKey, secretKey]);
};
const batches = (actor, batch = null) => rpc(actor,
  `select public.invite_batches(
    nullif($1::uuid,'00000000-0000-4000-8000-000000000000'::uuid),50)`,
  [batch || '00000000-0000-4000-8000-000000000000']).batches;
const acceptances = (actor, batch) => rpc(actor,
  'select public.invite_acceptances($1::uuid)', [batch]).acceptances;
const waitStatus = (actor, batch) => rpc(actor,
  'select public.invite_wait_status($1::uuid)', [batch]);
const inbox = actor => rpc(actor,
  'select public.formation_inbox_list(100)').events;
const invitationRow = invitation => json(
  `select jsonb_build_object(
    'state',state,'channel',channel,'revision',revision,
    'dispatchAttempt',dispatch_attempt,'acceptanceId',acceptance_id,
    'expiresAt',expires_at,'targetAccount',target_account)
   from reel_private.invitation where id=$1::uuid`, [invitation]);
const acceptanceRow = acceptance => json(
  `select jsonb_build_object(
    'state',state,'revision',revision,'waitExpiresAt',wait_expires_at,
    'teamId',selected_team_id)
   from reel_private.invite_acceptance where id=$1::uuid`, [acceptance]);

await drainWorker();
sql(`update reel_private.formation_invitation_config
  set secret_key_digest=null where singleton`);
highRates();

await check('grants, RLS and fail-closed secret configuration', () => {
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
  assert.equal(bool(`select has_function_privilege(
    'anon','public.invite_preview(text)','EXECUTE')`), true);
  assert.equal(bool(`select has_function_privilege(
    'anon','public.invite_link_create(uuid,text)','EXECUTE')`), false);
  assert.equal(bool(`select has_function_privilege(
    'service_role','public.invite_preview(text)','EXECUTE')`), false);
  assert.equal(bool(`select has_function_privilege(
    'authenticated','public.invite_respond(text,text,uuid)','EXECUTE')`), true);
  expectSqlState(() => createLink(), 'PT503');
  configureSecret();
  expectSqlState(() => rpc(A,
    'select public.invite_link_create($1::uuid,$2)',
    [key(), '0'.repeat(64)]), 'PT503');
});

let firstLink;
await check('link create, preview, accept, disclosure, photo and withdraw', async () => {
  const createKey = key();
  firstLink = createLink(A, createKey);
  const token = tokenFromLink(firstLink.linkUrl);
  assert.equal(firstLink.state, 'open');
  assert.equal(firstLink.dispatchState, 'queued');
  assert.equal(firstLink.linkAvailable, true);
  const replay = createLink(A, createKey);
  assert.equal(replay.invitationId, firstLink.invitationId);
  assert.equal(replay.linkUrl, null);
  assert.equal(replay.reissueRequired, true);
  assert.deepEqual(preview(token), {
    inviterNickname: 'InviterA', state: 'valid',
    isTeamFormationInvite: true, expiresAt: firstLink.expiresAt,
  });
  previewError('f'.repeat(64));
  previewError('not-a-token');

  const acceptKey = key();
  const accepted = respond(B, token, 'accept', acceptKey);
  assert.equal(accepted.state, 'waiting');
  assert.equal(accepted.inviteBatchId, firstLink.inviteBatchId);
  assert.equal(accepted.inviterProfileSummary.nickname, 'InviterA');
  assert.equal(accepted.inviterProfileSummary.photoRef, A.photoId);
  assert.equal(accepted.inviterProfileSummary.age, 26);
  assert.equal(accepted.inviterProfileSummary.gender, 'male');
  assert.equal(respond(B, token, 'accept', acceptKey).acceptanceId,
    accepted.acceptanceId);
  assert.equal(respond(B, token, 'accept').acceptanceId, accepted.acceptanceId);
  assert.equal(respondRaw(B, token, 'decline').envelope.error.code, 'INVITE_ALREADY_RESPONDED');
  previewError(token);

  const listed = acceptances(A, firstLink.inviteBatchId);
  assert.equal(listed.length, 1);
  assert.equal(listed[0].accepterProfileSummary.nickname, 'AccepterB');
  assert.equal(listed[0].accepterProfileSummary.photoRef, B.photoId);
  assert.equal('age' in listed[0].accepterProfileSummary, false);
  assert.equal('gender' in listed[0].accepterProfileSummary, false);
  expectSqlState(() => acceptances(C, firstLink.inviteBatchId), 'PT404');
  expectSqlState(() => batches(C, firstLink.inviteBatchId), 'PT404');
  assert.equal(waitStatus(B, firstLink.inviteBatchId).state, 'waiting');
  expectSqlState(() => waitStatus(C, firstLink.inviteBatchId), 'PT404');

  assert.ok(rpc(A, 'select public.formation_photo_access($1::uuid)',
    [B.photoId]).objectName.endsWith(B.photoId + '.png'));
  assert.ok(rpc(B, 'select public.formation_photo_access($1::uuid)',
    [A.photoId]).objectName.endsWith(A.photoId + '.png'));
  expectSqlState(() => rpc(C,
    'select public.formation_photo_access($1::uuid)', [B.photoId]), 'PT404');
  expectSqlState(() => manage(A, 'cancel_invitation',
    firstLink.inviteBatchId, firstLink.invitationId), 'PT409');

  const withdrawn = rpc(B, 'select public.invite_withdraw($1::uuid,$2::uuid)',
    [accepted.acceptanceId, key()]);
  assert.equal(withdrawn.state, 'withdrawn');
  assert.equal(waitStatus(B, firstLink.inviteBatchId).state, 'withdrawn');
  expectSqlState(() => rpc(A,
    'select public.formation_photo_access($1::uuid)', [B.photoId]), 'PT404');
  assert.equal(respondRaw(B, token, 'accept').envelope.error.code, 'INVITE_ALREADY_RESPONDED');
  await drainWorker();
});

await check('batch close ends wait once; first acceptance does not close batch', async () => {
  const link = createLink();
  const token = tokenFromLink(link.linkUrl);
  const accepted = respond(B, token, 'accept');
  assert.equal(batches(A, link.inviteBatchId)[0].state, 'open');
  const closeKey = key();
  const closed = manage(A, 'close_unselected', link.inviteBatchId,
    null, null, closeKey);
  assert.equal(closed.batches[0].state, 'closed');
  assert.equal(waitStatus(B, link.inviteBatchId).state, 'not_selected');
  assert.equal(acceptanceRow(accepted.acceptanceId).state, 'not_selected');
  manage(A, 'close_unselected', link.inviteBatchId, null, null, closeKey);
  manage(A, 'cancel_batch', link.inviteBatchId);
  assert.equal(scalar(`select count(*) from reel_private.outbox
    where event_type='formation.invitation.not_selected'
      and aggregate_id=$1::uuid and recipient=$2::uuid`,
    [accepted.acceptanceId, B.id]), '1');
  assert.ok(inbox(B).some(event =>
    event.eventType === 'formation.invitation.not_selected' &&
    event.destinationId === link.inviteBatchId));
  await drainWorker();
});

await check('decline, individual cancel, reissue, resend and expiry', async () => {
  const declinedLink = createLink();
  const declinedToken = tokenFromLink(declinedLink.linkUrl);
  assert.equal(respond(C, declinedToken, 'decline').state, 'declined');
  previewError(declinedToken);
  assert.equal(respondRaw(C, declinedToken, 'accept').envelope.error.code, 'INVITE_ALREADY_RESPONDED');

  const cancelledLink = createLink();
  const cancelledToken = tokenFromLink(cancelledLink.linkUrl);
  manage(A, 'cancel_invitation', cancelledLink.inviteBatchId,
    cancelledLink.invitationId, cancelledLink.revision);
  previewError(cancelledToken);
  assert.equal(respondRaw(B, cancelledToken, 'accept').envelope.error.code,
    'INVITE_INVALID');
  expectSqlState(() => manage(A, 'cancel_invitation',
    cancelledLink.inviteBatchId, cancelledLink.invitationId, 999), 'PT409');

  const reissueLink = createLink();
  const oldToken = tokenFromLink(reissueLink.linkUrl);
  const oldExpiry = scalar(`select expires_at from reel_private.invitation_token
    where invitation_id=$1::uuid`, [reissueLink.invitationId]);
  const reissued = manage(A, 'reissue', reissueLink.inviteBatchId,
    reissueLink.invitationId, reissueLink.revision);
  const newToken = tokenFromLink(reissued.linkUrl);
  assert.notEqual(newToken, oldToken);
  previewError(oldToken);
  assert.equal(preview(newToken).state, 'valid');
  assert.equal(scalar(`select expires_at from reel_private.invitation_token
    where invitation_id=$1::uuid`, [reissueLink.invitationId]), oldExpiry);
  const tooSoon = manageRaw(A, 'resend', reissueLink.inviteBatchId,
    reissueLink.invitationId);
  assert.equal(tooSoon.status, '429');
  assert.equal(tooSoon.envelope.error.code, 'INVITE_RESEND_TOO_SOON');
  sql(`update reel_private.invitation
    set last_dispatch_at=clock_timestamp()-interval '4 minutes',
      resend_available_at=clock_timestamp()-interval '1 minute'
    where id=$1::uuid`, [reissueLink.invitationId]);
  const resent = manage(A, 'resend', reissueLink.inviteBatchId,
    reissueLink.invitationId);
  assert.equal(resent.invitation.dispatchAttempt, 3);
  assert.equal(preview(newToken).state, 'valid');
  await drainWorker();
  assert.equal(batches(A, reissueLink.inviteBatchId)[0]
    .invitations[0].dispatchState, 'sent');
  manage(A, 'cancel_invitation', reissueLink.inviteBatchId,
    reissueLink.invitationId);

  const expiredLink = createLink();
  const expiredToken = tokenFromLink(expiredLink.linkUrl);
  sql(`update reel_private.invitation
      set expires_at=clock_timestamp()-interval '1 second'
      where id=$1::uuid`, [expiredLink.invitationId]);
  sql(`update reel_private.invitation_token
      set expires_at=clock_timestamp()-interval '1 second'
      where invitation_id=$1::uuid`, [expiredLink.invitationId]);
  assert.equal(preview(expiredToken).state, 'expired');
  const expired = respondRaw(B, expiredToken, 'accept');
  assert.equal(expired.status, '410');
  assert.equal(expired.envelope.error.code, 'INVITE_EXPIRED');
  assert.equal(invitationRow(expiredLink.invitationId).state, 'expired');
  assert.equal(scalar(`select count(*) from reel_private.invitation_delivery_secret
    where invitation_id=$1::uuid`, [expiredLink.invitationId]), '0');
  await drainWorker();
});

let phoneBatch;
await check('phone member/nonmember uniformity, inbox accept and duplicate prevention', async () => {
  expectSqlState(() => sendPhones(A, [A.phone]), 'PT422');
  expectSqlState(() => sendPhones(A, [B.phone, '010-' + B.phone.slice(5, 9) + '-' + B.phone.slice(9)]), 'PT422');
  expectSqlState(() => sendPhones(A,
    ['+821000000001', '+821000000002', '+821000000003',
     '+821000000004', '+821000000005', '+821000000006']), 'PT422');
  const nonmemberPhone = syntheticPhone(5);
  phoneBatch = sendPhones(A, [B.phone, nonmemberPhone]);
  assert.equal(phoneBatch.results.length, 2);
  assert.deepEqual(Object.keys(phoneBatch.results[0]).sort(),
    Object.keys(phoneBatch.results[1]).sort());
  const serialized = JSON.stringify(phoneBatch);
  assert.ok(!serialized.includes(B.phone));
  assert.ok(!serialized.includes(nonmemberPhone));
  assert.ok(!serialized.includes('member_push'));
  assert.ok(!serialized.includes('sms'));
  const [memberInvite, smsInvite] = phoneBatch.results;
  assert.equal(invitationRow(memberInvite.invitationId).channel, 'member_push');
  assert.equal(invitationRow(smsInvite.invitationId).channel, 'sms');
  const memberInbox = inbox(B).find(event =>
    event.destinationKind === 'invitation' &&
    event.destinationId === memberInvite.invitationId);
  assert.ok(memberInbox);
  assert.equal(rpc(B, 'select public.formation_inbox_mark_read($1::uuid)',
    [memberInbox.eventId]).read, true);
  expectSqlState(() => sendPhones(A, [B.phone, nonmemberPhone]), 'PT409');
  assert.equal(invitationRow(memberInvite.invitationId).dispatchAttempt, 1);
  assert.equal(invitationRow(smsInvite.invitationId).dispatchAttempt, 1);

  const accepted = rpc(B,
    'select public.invite_respond_member($1::uuid,$2,$3::uuid)',
    [memberInvite.invitationId, 'accept', key()]);
  assert.equal(accepted.state, 'waiting');
  expectSqlState(() => sendPhones(A, [B.phone]), 'PT409');

  const secret = await workerTransactions.secret(
    smsInvite.invitationId, A.id, secretKey);
  assert.equal(secret.phone, nonmemberPhone);
  assert.equal(preview(secret.token).state, 'valid');
  assert.equal(respond(C, secret.token, 'accept').state, 'waiting');
  assert.equal(acceptances(A, phoneBatch.inviteBatchId).length, 2);
  await drainWorker();
  const closed = manage(A, 'cancel_batch', phoneBatch.inviteBatchId);
  assert.equal(closed.batches[0].state, 'cancelled');
  assert.equal(waitStatus(B, phoneBatch.inviteBatchId).state, 'not_selected');
  assert.equal(waitStatus(C, phoneBatch.inviteBatchId).state, 'not_selected');
  await drainWorker();
});

await check('phone resend/reissue, blocked target and same-team boundary', async () => {
  const smsPhone = syntheticPhone(6);
  const sent = sendPhones(A, [smsPhone]);
  const invite = sent.results[0];
  const firstSecret = await workerTransactions.secret(
    invite.invitationId, A.id, secretKey);
  assert.equal(manageRaw(A, 'resend', sent.inviteBatchId,
    invite.invitationId).envelope.error.code, 'INVITE_RESEND_TOO_SOON');
  sql(`update reel_private.invitation
    set last_dispatch_at=clock_timestamp()-interval '4 minutes',
      resend_available_at=clock_timestamp()-interval '1 minute'
    where id=$1::uuid`, [invite.invitationId]);
  manage(A, 'resend', sent.inviteBatchId, invite.invitationId);
  assert.equal((await workerTransactions.secret(
    invite.invitationId, A.id, secretKey)).token, firstSecret.token);
  const reissued = manage(A, 'reissue', sent.inviteBatchId,
    invite.invitationId);
  assert.equal(reissued.linkUrl, null);
  const secondSecret = await workerTransactions.secret(
    invite.invitationId, A.id, secretKey);
  assert.notEqual(secondSecret.token, firstSecret.token);
  assert.equal(secondSecret.phone, smsPhone);
  previewError(firstSecret.token);
  assert.equal(preview(secondSecret.token).state, 'valid');
  manage(A, 'cancel_invitation', sent.inviteBatchId, invite.invitationId);
  await drainWorker();

  sql(`insert into reel_private.formation_block(blocker,blocked)
    values ('${D.id}','${A.id}') on conflict do nothing`);
  const blockedSent = sendPhones(A, [D.phone]);
  const blockedInvite = blockedSent.results[0];
  assert.equal(blockedInvite.dispatchState, 'queued');
  assert.equal(invitationRow(blockedInvite.invitationId).dispatchAttempt, 1);
  assert.equal(scalar(`select count(*) from reel_private.invitation_delivery_intent
    where invitation_id=$1::uuid`, [blockedInvite.invitationId]), '0');
  // R2-D: a phone invitation to a known blocked member is stored
  // suppressed-open with a dead token (no secret, no delivery intent)
  // while the uniform queued response above is preserved.
  assert.equal(await workerTransactions.secret(
    blockedInvite.invitationId, A.id, secretKey), null);
  assert.equal(invitationRow(blockedInvite.invitationId).state, 'open');
  assert.equal(scalar(`select count(*) from reel_private.invitation_token
    where invitation_id=$1::uuid and digest is not null`,
    [blockedInvite.invitationId]), '0');
  sql(`delete from reel_private.formation_block
    where blocker='${D.id}' and blocked='${A.id}'`);
  manage(A, 'cancel_batch', blockedSent.inviteBatchId);
  await drainWorker();

  const sameTeam = insertActiveTeamFixture(A, C);
  const sameTeamLink = createLink();
  assert.equal(respondRaw(C, tokenFromLink(sameTeamLink.linkUrl), 'accept')
    .envelope.error.code, 'INVITE_INVALID');
  removeActiveTeamFixture(sameTeam);
  manage(A, 'cancel_batch', sameTeamLink.inviteBatchId);
  await drainWorker();
});

await check('capability, restricted issuer and limit warning', async () => {
  expectSqlState(() => createLink(R), 'PT403');
  expectSqlState(() => createLink(P), 'PT403');
  const link = createLink();
  const token = tokenFromLink(link.linkUrl);
  expectSqlState(() => respond(R, token, 'accept'), 'PT403');
  expectSqlState(() => respond(P, token, 'accept'), 'PT403');
  setAccountState(A, 'restricted');
  previewError(token);
  assert.equal(respondRaw(B, token, 'accept').envelope.error.code,
    'INVITE_INVALID');
  setAccountState(A, 'normal');
  assert.equal(preview(token).state, 'valid');
  manage(A, 'cancel_batch', link.inviteBatchId);

  const dummyTeams = [B, C, D, E].map(dummy =>
    insertActiveTeamFixture(A, dummy));
  const warned = createLink();
  assert.equal(warned.limitWarning.limit, 4);
  assert.ok(warned.limitWarning.activeTeamCount >= 4);
  manage(A, 'cancel_batch', warned.inviteBatchId);
  for (const fixture of dummyTeams) removeActiveTeamFixture(fixture);
  await drainWorker();
});

await check('rate limits are atomic configuration, not product policy', async () => {
  setRate('invite_preview_global', 2, 60);
  previewError('e'.repeat(64));
  previewError('d'.repeat(64));
  const limited = rpcRaw(null, 'select public.invite_preview($1)',
    ['c'.repeat(64)]);
  assert.equal(limited.status, '429');
  assert.equal(limited.envelope.error.code, 'RATE_LIMITED');
  assert.ok(limited.envelope.error.retryAfterSeconds >= 1);

  highRates();
  setRate('invite_respond_actor', 2, 60);
  assert.equal(respondRaw(B, 'e'.repeat(64), 'accept')
    .envelope.error.code, 'INVITE_INVALID');
  assert.equal(respondRaw(B, 'd'.repeat(64), 'accept')
    .envelope.error.code, 'INVITE_INVALID');
  assert.equal(respondRaw(B, 'c'.repeat(64), 'accept')
    .envelope.error.code, 'RATE_LIMITED');

  highRates();
  setRate('invite_create_actor', 1, 3600);
  const created = createLink();
  const limitedCreate = rpcRaw(A,
    'select public.invite_link_create($1::uuid,$2)', [key(), secretKey]);
  assert.equal(limitedCreate.status, '429');
  assert.equal(limitedCreate.envelope.error.code, 'RATE_LIMITED');
  highRates();
  manage(A, 'cancel_batch', created.inviteBatchId);
  await drainWorker();
});

await check('worker secret resolution and cancel-before-commit', async () => {
  await drainWorker();
  const sent = sendPhones(A, [syntheticPhone(7)]);
  const invite = sent.results[0];
  assert.equal(await runInvitationWorkerOnce(
    workerPort, workerTransactions, 'accepted', '0'.repeat(64)), 'acked');
  assert.equal(batches(A, sent.inviteBatchId)[0]
    .invitations[0].dispatchState, 'failed');
  sql(`update reel_private.invitation
    set last_dispatch_at=clock_timestamp()-interval '4 minutes',
      resend_available_at=clock_timestamp()-interval '1 minute'
    where id=$1::uuid`, [invite.invitationId]);
  manage(A, 'resend', sent.inviteBatchId, invite.invitationId);
  assert.equal(await runInvitationWorkerOnce(
    workerPort, workerTransactions, 'accepted', secretKey), 'acked');
  assert.equal(batches(A, sent.inviteBatchId)[0]
    .invitations[0].dispatchState, 'sent');
  manage(A, 'cancel_batch', sent.inviteBatchId);
  await drainWorker();

  const cancelled = sendPhones(A, [syntheticPhone(8)]);
  const claim = await workerDb.claim(60);
  assert.ok(claim);
  manage(A, 'cancel_batch', cancelled.inviteBatchId);
  assert.ok(await workerDb.commitLocal(
    claim.intent.id, claim.fence, 'accepted', 0));
  assert.equal(scalar(`select outcome from reel_private.outbox
    where id=$1::uuid`, [claim.intent.id]), 'unauthorized');
  assert.equal(scalar(`select count(*) from reel_private.local_outbox_effect
    where event_id=$1::uuid`, [claim.intent.id]), '0');
  assert.ok(await workerDb.ack(claim.intent.id, claim.fence));
  await drainWorker();
});

await check('selection consumes one acceptance and batch remains open', async () => {
  const sent = sendPhones(A, [B.phone, C.phone || syntheticPhone(9)]);
  // C has no confirmed phone in this fixture, so the second invite is SMS;
  // accept it through its protected token to create the second waiter.
  const [first, second] = sent.results;
  const firstAccepted = rpc(B,
    'select public.invite_respond_member($1::uuid,$2,$3::uuid)',
    [first.invitationId, 'accept', key()]);
  const secondSecret = await workerTransactions.secret(
    second.invitationId, A.id, secretKey);
  const secondAccepted = respond(C, secondSecret.token, 'accept');
  const teamId = id();
  sql(`begin;
    select reel_private.formation_advisory_inviter('${A.id}');
    select reel_private.formation_lock_guards(
      array['${A.id}'::uuid,'${B.id}'::uuid], true);
    select 1 from reel_private.invite_batch
      where id='${sent.inviteBatchId}' for update;
    ${insertTeamRow(teamId, A, B, sent.inviteBatchId,
      firstAccepted.acceptanceId)}
    select reel_private.formation_acceptance_consume_selection(
      '${sent.inviteBatchId}','${firstAccepted.acceptanceId}',
      '${A.id}','${B.id}','${teamId}');
    commit;`);
  assert.equal(acceptanceRow(firstAccepted.acceptanceId).state, 'selected');
  assert.equal(acceptanceRow(secondAccepted.acceptanceId).state, 'waiting');
  assert.equal(batches(A, sent.inviteBatchId)[0].state, 'open');
  rpcError(B, 'select public.invite_withdraw($1::uuid,$2::uuid)',
    [firstAccepted.acceptanceId, key()], 409, 'INVALID_STATE');
  manage(A, 'close_unselected', sent.inviteBatchId);
  assert.equal(acceptanceRow(firstAccepted.acceptanceId).state, 'selected');
  assert.equal(acceptanceRow(secondAccepted.acceptanceId).state, 'not_selected');
  dissolveTeamFixture(teamId, A);
  await drainWorker();
});

await check('acceptance expiry notice is exactly once', async () => {
  const link = createLink();
  const accepted = respond(B, tokenFromLink(link.linkUrl), 'accept');
  sql(`update reel_private.invite_acceptance
    set wait_expires_at=clock_timestamp()-interval '1 second'
    where id=$1::uuid`, [accepted.acceptanceId]);
  assert.equal(waitStatus(B, link.inviteBatchId).state, 'expired');
  assert.equal(acceptances(A, link.inviteBatchId)[0].state, 'expired');
  sql('select reel_private.formation_expire_due(100)');
  assert.equal(scalar(`select count(*) from reel_private.outbox
    where event_type='formation.invitation.not_selected'
      and aggregate_id=$1::uuid and recipient=$2::uuid`,
    [accepted.acceptanceId, B.id]), '1');
  await drainWorker();
});

await check('secrets do not enter ordinary domain, receipt, outbox or inbox rows', async () => {
  const phone = syntheticPhone(12);
  const sent = sendPhones(A, [phone]);
  const invite = sent.results[0];
  const secret = await workerTransactions.secret(
    invite.invitationId, A.id, secretKey);
  const count = scalar(`select count(*) from (
      select to_jsonb(x)::text body from reel_private.invite_batch x
      union all select to_jsonb(x)::text from reel_private.invitation x
      union all select to_jsonb(x)::text from reel_private.invite_acceptance x
      union all select to_jsonb(x)::text from reel_private.receipt x
      union all select to_jsonb(x)::text from reel_private.outbox x
      union all select to_jsonb(x)::text from reel_private.local_inbox x
      union all select to_jsonb(x)::text from reel_private.formation_rate_bucket x
      union all select to_jsonb(x)::text from reel_private.invitation_delivery_intent x
    ) bodies
    where strpos(body,$1)>0 or strpos(body,$2)>0 or strpos(body,$3)>0`,
    [secret.token, phone, secretKey]);
  assert.equal(count, '0');
  manage(A, 'cancel_batch', sent.inviteBatchId);
  await drainWorker();
});

await check('concurrent same-token acceptance has one winner', async () => {
  const link = createLink();
  const token = tokenFromLink(link.linkUrl);
  const first = await actorSession('reel-invite-accept-first', B);
  const second = await actorSession('reel-invite-accept-second', C);
  try {
    const firstResult = JSON.parse(await first.send(
      `select public.invite_respond($1,'accept',$2::uuid)`, [token, key()]));
    assert.equal(firstResult.data.state, 'waiting');
    const secondPromise = second.send(
      `select public.invite_respond($1,'accept',$2::uuid)`, [token, key()]);
    await blocked('reel-invite-accept-second');
    await first.send('commit');
    const secondResult = JSON.parse(await secondPromise);
    assert.equal(secondResult.error.code, 'INVITE_INVALID');
    await second.send('commit');
  } finally {
    await first.close(); await second.close();
  }
  assert.equal(scalar(`select count(*) from reel_private.invite_acceptance
    where invitation_id=$1::uuid`, [link.invitationId]), '1');
  manage(A, 'cancel_batch', link.inviteBatchId);
  await drainWorker();
});

await check('accept versus cancel and accept versus reissue serialize', async () => {
  const link = createLink();
  const token = tokenFromLink(link.linkUrl);
  const accepter = await actorSession('reel-invite-accept-cancel', B);
  const canceller = await actorSession('reel-invite-cancel-second', A);
  try {
    const accepted = JSON.parse(await accepter.send(
      `select public.invite_respond($1,'accept',$2::uuid)`, [token, key()]));
    assert.equal(accepted.data.state, 'waiting');
    const cancelPromise = canceller.send(
      `select public.invite_manage(
        'cancel_invitation',$1::uuid,$2::uuid,null,$3::uuid,$4)`,
      [link.inviteBatchId, link.invitationId, key(), secretKey]);
    await blocked('reel-invite-cancel-second');
    await accepter.send('commit');
    await assert.rejects(cancelPromise, /SQLSTATE=PT409/);
  } finally {
    await accepter.close(); await canceller.close();
  }
  manage(A, 'cancel_batch', link.inviteBatchId);
  await drainWorker();

  const reissueLink = createLink();
  const oldToken = tokenFromLink(reissueLink.linkUrl);
  const reissuer = await actorSession('reel-invite-reissue-first', A);
  const lateAccepter = await actorSession('reel-invite-old-token-second', C);
  try {
    const reissued = JSON.parse(await reissuer.send(
      `select public.invite_manage(
        'reissue',$1::uuid,$2::uuid,null,$3::uuid,$4)`,
      [reissueLink.inviteBatchId, reissueLink.invitationId, key(), secretKey]));
    const newToken = tokenFromLink(reissued.data.linkUrl);
    const acceptPromise = lateAccepter.send(
      `select public.invite_respond($1,'accept',$2::uuid)`, [oldToken, key()]);
    await blocked('reel-invite-old-token-second');
    await reissuer.send('commit');
    const rejected = JSON.parse(await acceptPromise);
    assert.equal(rejected.error.code, 'INVITE_INVALID');
    await lateAccepter.send('commit');
    assert.equal(respond(C, newToken, 'accept').state, 'waiting');
  } finally {
    await reissuer.close(); await lateAccepter.close();
  }
  manage(A, 'cancel_batch', reissueLink.inviteBatchId);
  await drainWorker();
});

await check('concurrent duplicate phone creation returns one invitation', async () => {
  const phone = syntheticPhone(13);
  const first = await actorSession('reel-invite-phone-first', A);
  const second = await actorSession('reel-invite-phone-second', A);
  const statement = `select public.invite_send_phones(
    jsonb_build_array(jsonb_build_object('phone_e164',$1::text)),$2::uuid,$3)`;
  try {
    const firstResult = JSON.parse(await first.send(
      statement, [phone, key(), secretKey]));
    const secondPromise = second.send(statement, [phone, key(), secretKey]);
    await blocked('reel-invite-phone-second');
    await first.send('commit');
    await assert.rejects(secondPromise, /SQLSTATE=PT409/);
    assert.equal(scalar(`select count(*) from reel_private.invitation
      where batch_id=$1::uuid`, [firstResult.data.inviteBatchId]), '1');
    manage(A, 'cancel_batch', firstResult.data.inviteBatchId);
  } finally {
    await first.close(); await second.close();
  }
  await drainWorker();
});

await check('withdraw versus selection and revoke versus accept serialize', async () => {
  const link = createLink();
  const accepted = respond(B, tokenFromLink(link.linkUrl), 'accept');
  const withdrawer = await actorSession('reel-invite-withdraw-first', B);
  const selector = session('reel-invite-selection-second');
  const teamId = id();
  try {
    const withdrawn = JSON.parse(await withdrawer.send(
      'select public.invite_withdraw($1::uuid,$2::uuid)',
      [accepted.acceptanceId, key()]));
    assert.equal(withdrawn.data.state, 'withdrawn');
    await selector.send('begin');
    const selectionPromise = selector.send(`select reel_private.formation_advisory_inviter('${A.id}');
      select reel_private.formation_lock_guards(
        array['${A.id}'::uuid,'${B.id}'::uuid], true);
      select 1 from reel_private.invite_batch
        where id='${link.inviteBatchId}' for update;
      ${insertTeamRow(teamId, A, B, link.inviteBatchId,
        accepted.acceptanceId)}
      select reel_private.formation_acceptance_consume_selection(
        '${link.inviteBatchId}','${accepted.acceptanceId}',
        '${A.id}','${B.id}','${teamId}')`);
    await blocked('reel-invite-selection-second');
    await withdrawer.send('commit');
    await assert.rejects(selectionPromise, /SQLSTATE=PT409/);
  } finally {
    await withdrawer.close(); await selector.close();
  }
  await drainWorker();

  const revokeLink = createLink();
  const revokeToken = tokenFromLink(revokeLink.linkUrl);
  const revoker = session('reel-invite-revoke-first');
  const accepter = await actorSession('reel-invite-revoke-accept-second', C);
  try {
    await revoker.send('begin');
    await revoker.send(
      `select reel_private.change_account_guard('${A.id}', true)`);
    const acceptPromise = accepter.send(
      `select public.invite_respond($1,'accept',$2::uuid)`,
      [revokeToken, key()]);
    await blocked('reel-invite-revoke-accept-second');
    await revoker.send('commit');
    const rejected = JSON.parse(await acceptPromise);
    assert.equal(rejected.error.code, 'INVITE_INVALID');
    await accepter.send('commit');
  } finally {
    await revoker.close(); await accepter.close();
    sql(`select reel_private.change_account_guard('${A.id}', false)`);
  }
  manage(A, 'cancel_batch', revokeLink.inviteBatchId);
  await drainWorker();
});

await check('rollback hides invitation, receipt and outbox', async () => {
  const creator = await actorSession('reel-invite-rollback', A);
  try {
    const created = JSON.parse(await creator.send(
      'select public.invite_link_create($1::uuid,$2)', [key(), secretKey]));
    const token = tokenFromLink(created.data.linkUrl);
    previewError(token);
    await creator.send('rollback');
    previewError(token);
    assert.equal(scalar(`select count(*) from reel_private.invitation
      where id=$1::uuid`, [created.data.invitationId]), '0');
    assert.equal(scalar(`select count(*) from reel_private.outbox
      where aggregate_id=$1::uuid`, [created.data.invitationId]), '0');
  } finally {
    await creator.close();
  }
});

await check('review regressions: duplicate terminal, receipt, selected disclosure, revoked notify', async () => {
  const first = createLink();
  const accepted = respond(B, tokenFromLink(first.linkUrl), 'accept');
  const duplicate = createLink();
  const duplicateAccepted = respond(B, tokenFromLink(duplicate.linkUrl), 'accept');
  assert.equal(duplicateAccepted.duplicateWaiting, true);
  assert.equal(duplicateAccepted.acceptanceId, accepted.acceptanceId);
  manage(A, 'close_unselected', first.inviteBatchId);
  assert.equal(invitationRow(first.invitationId).state, 'not_selected');
  assert.equal(invitationRow(duplicate.invitationId).state, 'not_selected');
  await drainWorker();

  const receiptLink = createLink();
  const receiptToken = tokenFromLink(receiptLink.linkUrl);
  const receiptKey = key();
  const receiptAccepted = respond(B, receiptToken, 'accept', receiptKey);
  const receiptEnvelope = scalar(`select envelope::text
    from reel_private.receipt
    where principal_id=$1::uuid and action='invite_respond'
      and target_id=$2::uuid and idempotency_key=$3::uuid`,
    [B.id, receiptLink.invitationId, receiptKey]);
  assert.ok(!receiptEnvelope.includes('InviterA'));
  assert.ok(!receiptEnvelope.includes('photoRef'));
  assert.ok(!receiptEnvelope.includes('"age"'));
  assert.ok(!receiptEnvelope.includes('"gender"'));
  sql(`insert into reel_private.formation_block(blocker,blocked)
    values ('${B.id}','${A.id}') on conflict do nothing`);
  assert.equal(respondRaw(B, receiptToken, 'accept', receiptKey)
    .envelope.error.code, 'INVITE_INVALID');
  sql(`delete from reel_private.formation_block
    where blocker='${B.id}' and blocked='${A.id}'`);
  manage(A, 'cancel_batch', receiptLink.inviteBatchId);
  await drainWorker();

  const selectedLink = createLink();
  const selected = respond(C, tokenFromLink(selectedLink.linkUrl), 'accept');
  const teamId = id();
  sql(`begin;
    select reel_private.formation_advisory_inviter('${A.id}');
    select reel_private.formation_lock_guards(
      array['${A.id}'::uuid,'${C.id}'::uuid], true);
    select 1 from reel_private.invite_batch
      where id='${selectedLink.inviteBatchId}' for update;
    ${insertTeamRow(teamId, A, C, selectedLink.inviteBatchId,
      selected.acceptanceId)}
    select reel_private.formation_acceptance_consume_selection(
      '${selectedLink.inviteBatchId}','${selected.acceptanceId}',
      '${A.id}','${C.id}','${teamId}');
    commit;`);
  assert.equal(waitStatus(C, selectedLink.inviteBatchId)
    .inviterProfileSummary.photoRef, A.photoId);
  dissolveTeamFixture(teamId, A);
  const dissolved = waitStatus(C, selectedLink.inviteBatchId);
  assert.equal(dissolved.inviterProfileSummary.photoRef, null);
  assert.equal('age' in dissolved.inviterProfileSummary, false);
  await drainWorker();

  const revokedLink = createLink();
  const revokedAccepted = respond(B, tokenFromLink(revokedLink.linkUrl), 'accept');
  sql(`select reel_private.change_account_guard('${B.id}', true)`);
  try {
    manage(A, 'close_unselected', revokedLink.inviteBatchId);
  } finally {
    sql(`select reel_private.change_account_guard('${B.id}', false)`);
  }
  assert.equal(acceptanceRow(revokedAccepted.acceptanceId).state, 'not_selected');
  await drainWorker();

  const withdrawLink = createLink();
  const withdrawAccepted = respond(B, tokenFromLink(withdrawLink.linkUrl), 'accept');
  sql(`select reel_private.change_account_guard('${A.id}', true)`);
  try {
    assert.equal(rpc(B, 'select public.invite_withdraw($1::uuid,$2::uuid)',
      [withdrawAccepted.acceptanceId, key()]).state, 'withdrawn');
  } finally {
    sql(`select reel_private.change_account_guard('${A.id}', false)`);
  }
  await drainWorker();
});

await check('same idempotency key with different payload conflicts', async () => {
  const phoneKey = key();
  const sent = sendPhones(A, [syntheticPhone(14)], phoneKey);
  expectSqlState(() => sendPhones(A, [syntheticPhone(15)], phoneKey), 'PT422');
  manage(A, 'cancel_batch', sent.inviteBatchId);

  const link = createLink();
  const token = tokenFromLink(link.linkUrl);
  const respondKey = key();
  assert.equal(respond(B, token, 'accept', respondKey).state, 'waiting');
  assert.equal(respondRaw(B, token, 'decline', respondKey).envelope.error.code,
    'IDEMPOTENCY_KEY_CONFLICT');

  const manageKey = key();
  manage(A, 'close_unselected', link.inviteBatchId, null, null, manageKey);
  expectSqlState(() => manage(A, 'cancel_batch', link.inviteBatchId,
    null, null, manageKey), 'PT422');
  await drainWorker();
});

await check('review: null action never mutates and duplicate token replay keeps acceptance DTO', async () => {
  const first = createLink();
  const token = tokenFromLink(first.linkUrl);
  expectSqlState(() => rpc(B, 'select public.invite_respond($1,null,$2::uuid)',
    [token, key()]), 'PT422');
  expectSqlState(() => rpc(A,
    'select public.invite_manage(null,$1::uuid,null,null,$2::uuid,$3)',
    [first.inviteBatchId, key(), secretKey]), 'PT422');
  assert.equal(invitationRow(first.invitationId).state, 'open');
  assert.equal(acceptances(A, first.inviteBatchId).length, 0);
  const original = respond(B, token, 'accept');
  const alias = createLink();
  const aliasToken = tokenFromLink(alias.linkUrl);
  const aliasKey = key();
  const initial = respond(B, aliasToken, 'accept', aliasKey);
  assert.equal(initial.acceptanceId, original.acceptanceId);
  assert.deepEqual(respond(B, aliasToken, 'accept', aliasKey), initial);
  assert.equal(respond(B, aliasToken, 'accept').acceptanceId, original.acceptanceId);
  assert.equal(respondRaw(C, aliasToken, 'accept').envelope.error.code, 'INVITE_INVALID');
  sql(`select reel_private.change_account_guard('${A.id}', true)`);
  try {
    assert.equal(respondRaw(B, aliasToken, 'accept', aliasKey)
      .envelope.error.code, 'INVITE_INVALID');
    expectSqlState(() => rpc(B, 'select public.formation_photo_access($1::uuid)',
      [A.photoId]), 'PT404');
  } finally {
    sql(`select reel_private.change_account_guard('${A.id}', false)`);
  }
  assert.equal(respond(B, aliasToken, 'withdraw').state, 'withdrawn');
  assert.equal(invitationRow(first.invitationId).state, 'withdrawn');
  assert.equal(invitationRow(alias.invitationId).state, 'withdrawn');
  await drainWorker();
});

await check('review: blocked previews and responses, invalid member IDs and receipt conflicts are bounded', async () => {
  const link = createLink();
  const token = tokenFromLink(link.linkUrl);
  sql(`insert into reel_private.formation_block(blocker,blocked)
    values ('${B.id}','${A.id}')`);
  try {
    rpcError(B, 'select public.invite_preview($1)', [token], 404, 'INVITE_INVALID');
    setRate('invite_respond_actor', 2, 60);
    for (let i = 0; i < 2; i++)
      assert.equal(respondRaw(B, token, 'accept').envelope.error.code, 'INVITE_INVALID');
    assert.equal(respondRaw(B, token, 'accept').envelope.error.code, 'RATE_LIMITED');
  } finally {
    sql(`delete from reel_private.formation_block
      where blocker='${B.id}' and blocked='${A.id}'`);
    highRates();
  }
  setRate('invite_respond_actor', 1, 60);
  rpcError(C, 'select public.invite_respond_member($1::uuid,$2,$3::uuid)',
    [id(), 'accept', key()], 404, 'INVITE_INVALID');
  assert.equal(respondRaw(C, token, 'accept').envelope.error.code, 'RATE_LIMITED');
  highRates();
  const receiptKey = key();
  respond(B, token, 'accept', receiptKey);
  setRate('invite_respond_actor', 1, 60);
  assert.equal(respondRaw(B, token, 'decline', receiptKey)
    .envelope.error.code, 'IDEMPOTENCY_KEY_CONFLICT');
  assert.equal(respondRaw(B, token, 'accept', receiptKey)
    .envelope.error.code, 'RATE_LIMITED');
  highRates();
  manage(A, 'cancel_batch', link.inviteBatchId);
  await drainWorker();
});

await check('review: phone send receipt reflects terminal state', async () => {
  const phone = syntheticPhone(16);
  const phoneKey = key();
  const initial = sendPhones(A, [phone], phoneKey);
  manage(A, 'cancel_batch', initial.inviteBatchId);
  const replay = sendPhones(A, [phone], phoneKey);
  assert.equal(replay.results[0].invitationId, initial.results[0].invitationId);
  assert.equal(replay.results[0].state, 'cancelled');
  await drainWorker();
});

// .016 waiting recovery: the accepter's own live waits are
// rediscoverable from the server alone (new device / cache loss),
// with the invite_wait_status gate and counterparty disclosure and
// no terminal, blocked, closed-batch or other-account rows.
await check('waiting recovery list: own live waits only, minimal DTO, gates, expiry, block, concurrency', async () => {
  const myWaiting = actor => rpc(actor,
    'select public.invite_my_waiting()').acceptances;
  const waitingCount = actor => rpc(actor,
    'select public.my_teams()').waitingSelectionCount;
  const inviter1 = makeAccount('WaitInviter1', {
    photo: true, pass: 'verified', verifiedAge: 27, verifiedGender: 'female',
  });
  const inviter2 = makeAccount('WaitInviter2', {photo: true});
  const accepter = makeAccount('WaitAccepter', {photo: true});
  const other = makeAccount('WaitOther', {photo: true});

  // Grants: authenticated only, never anon/public/service_role.
  assert.equal(bool(`select has_function_privilege(
    'authenticated','public.invite_my_waiting()','EXECUTE')`), true);
  assert.equal(bool(`select has_function_privilege(
    'anon','public.invite_my_waiting()','EXECUTE')`), false);
  assert.equal(bool(`select has_function_privilege(
    'service_role','public.invite_my_waiting()','EXECUTE')`), false);
  assert.equal(bool(`select has_function_privilege(
    'public','public.invite_my_waiting()','EXECUTE')`), false);
  expectSqlState(() => rpc(null, 'select public.invite_my_waiting()'),
    '42501');
  // No live session: uniform PT401 before any account lookup.
  expectSqlState(() => rpc(
    {authId: id(), sessionId: id()},
    'select public.invite_my_waiting()'), 'PT401');
  // Restricted / registration-incomplete keep the formation gate
  // (Q6 safety exception does not extend to waiting recovery).
  expectSqlState(() => myWaiting(R), 'PT403');
  expectSqlState(() => myWaiting(P), 'PT403');

  // Empty is a successful authoritative empty list, not PT404.
  assert.deepEqual(myWaiting(accepter), []);
  assert.equal(waitingCount(accepter), 0);

  // Two live waits from two inviters restore together.
  const link1 = createLink(inviter1);
  const accepted1 = respond(accepter, tokenFromLink(link1.linkUrl), 'accept');
  const link2 = createLink(inviter2);
  const accepted2 = respond(accepter, tokenFromLink(link2.linkUrl), 'accept');
  const restored = myWaiting(accepter);
  assert.equal(restored.length, 2);
  assert.deepEqual(new Set(restored.map(row => row.acceptanceId)),
    new Set([accepted1.acceptanceId, accepted2.acceptanceId]));
  assert.equal(waitingCount(accepter), 2);
  for (const row of restored) {
    // Exact minimal DTO: no invitation/revision/terminal/self or
    // account-id fields ever leave the server.
    assert.deepEqual(Object.keys(row).sort(), [
      'acceptanceId', 'counterpartyProfileSummary', 'inviteBatchId',
      'respondedAt', 'state', 'waitExpiresAt',
    ]);
    assert.equal(row.state, 'waiting');
    assert.ok(row.waitExpiresAt > row.respondedAt);
  }
  const row1 = restored.find(row => row.acceptanceId === accepted1.acceptanceId);
  assert.equal(row1.inviteBatchId, link1.inviteBatchId);
  assert.equal(row1.counterpartyProfileSummary.nickname, 'WaitInviter1');
  assert.equal(row1.counterpartyProfileSummary.photoRef, inviter1.photoId);
  assert.equal(row1.counterpartyProfileSummary.age, 27);
  assert.equal(row1.counterpartyProfileSummary.gender, 'female');
  const row2 = restored.find(row => row.acceptanceId === accepted2.acceptanceId);
  assert.equal(row2.counterpartyProfileSummary.nickname, 'WaitInviter2');
  assert.equal('age' in row2.counterpartyProfileSummary, false);
  assert.equal('gender' in row2.counterpartyProfileSummary, false);
  // Other accounts never see the accepter's waits: neither the
  // inviters nor an unrelated account.
  assert.deepEqual(myWaiting(inviter1), []);
  assert.deepEqual(myWaiting(inviter2), []);
  assert.deepEqual(myWaiting(other), []);
  assert.equal(waitingCount(other), 0);

  // Declining a third invitation keeps both waits (Q3).
  const inviter3 = makeAccount('WaitInviter3', {photo: true});
  const link3 = createLink(inviter3);
  assert.equal(respond(accepter, tokenFromLink(link3.linkUrl), 'decline').state,
    'declined');
  assert.equal(myWaiting(accepter).length, 2);

  // Withdraw removes exactly that wait; the explicit batch query
  // still re-projects the terminal acceptance.
  const withdrawn = rpc(accepter,
    'select public.invite_withdraw($1::uuid,$2::uuid)',
    [accepted1.acceptanceId, key()]);
  assert.equal(withdrawn.state, 'withdrawn');
  assert.deepEqual(myWaiting(accepter).map(row => row.acceptanceId),
    [accepted2.acceptanceId]);
  assert.equal(waitStatus(accepter, link1.inviteBatchId).state, 'withdrawn');

  // Selection removes the wait; the team is the restore target now.
  const chosen = rpc(inviter2,
    'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
    [link2.inviteBatchId, accepted2.acceptanceId, key()]);
  assert.equal(chosen.team.state, 'active');
  assert.deepEqual(myWaiting(accepter), []);
  assert.equal(waitingCount(accepter), 0);
  rpc(accepter, 'select public.team_leave($1::uuid,$2::uuid)',
    [chosen.team.teamId, key()]);

  // Expiry boundary: still listed before the deadline; at/after it
  // the list lazily transitions the wait (one not_selected notice)
  // and never returns it again.
  const link4 = createLink(inviter3);
  const accepted4 = respond(accepter, tokenFromLink(link4.linkUrl), 'accept');
  sql(`update reel_private.invite_acceptance
    set wait_expires_at=clock_timestamp()+interval '1 hour'
    where id='${accepted4.acceptanceId}'`);
  assert.deepEqual(myWaiting(accepter).map(row => row.acceptanceId),
    [accepted4.acceptanceId]);
  sql(`update reel_private.invite_acceptance
    set wait_expires_at=clock_timestamp()-interval '1 second'
    where id='${accepted4.acceptanceId}'`);
  assert.equal(acceptanceRow(accepted4.acceptanceId).state, 'waiting',
    'due wait is untransitioned before the recovery read');
  assert.deepEqual(myWaiting(accepter), []);
  assert.equal(acceptanceRow(accepted4.acceptanceId).state, 'expired');
  assert.deepEqual(myWaiting(accepter), []);
  assert.equal(scalar(`select count(*) from reel_private.local_inbox i
    join reel_private.outbox o on o.id=i.event_id
    where i.recipient='${accepter.id}'
      and o.event_type='formation.invitation.not_selected'
      and o.aggregate_id='${accepted4.acceptanceId}'`), '1');

  // A block row that never cascaded (direct-SQL boundary) hides the
  // wait and its counterparty entirely; the read itself does not
  // terminate the acceptance.
  const inviter4 = makeAccount('WaitInviter4', {photo: true});
  const link5 = createLink(inviter4);
  const accepted5 = respond(accepter, tokenFromLink(link5.linkUrl), 'accept');
  sql(`insert into reel_private.formation_block(blocker,blocked)
    values ('${inviter4.id}','${accepter.id}')`);
  const blockedList = myWaiting(accepter);
  assert.deepEqual(blockedList, []);
  assert.equal(JSON.stringify(blockedList).includes('WaitInviter4'), false);
  assert.equal(waitingCount(accepter), 0);
  assert.equal(acceptanceRow(accepted5.acceptanceId).state, 'waiting');
  sql(`delete from reel_private.formation_block
    where blocker='${inviter4.id}' and blocked='${accepter.id}'`);
  assert.deepEqual(myWaiting(accepter).map(row => row.acceptanceId),
    [accepted5.acceptanceId]);

  // A closed batch (direct-SQL boundary; product close terminates
  // the wait in the same transaction) is likewise never projected.
  sql(`update reel_private.invite_batch
    set state='closed', closed_at=clock_timestamp(),
      close_reason='manual_close'
    where id='${link5.inviteBatchId}'`);
  assert.deepEqual(myWaiting(accepter), []);
  assert.equal(waitingCount(accepter), 0);
  sql(`update reel_private.invite_batch
    set state='open', closed_at=null, close_reason=null
    where id='${link5.inviteBatchId}'`);
  assert.equal(myWaiting(accepter).length, 1);

  // Becoming restricted or revoked hides the list behind the same
  // gate as invite_wait_status/withdraw; restoring the account
  // restores the same server wait (no local state involved).
  setAccountState(accepter, 'restricted');
  expectSqlState(() => myWaiting(accepter), 'PT403');
  setAccountState(accepter, 'normal');
  assert.equal(myWaiting(accepter).length, 1);
  setAccountState(accepter, 'normal', true);
  expectSqlState(() => myWaiting(accepter), 'PT404');
  setAccountState(accepter, 'normal', false);
  assert.equal(myWaiting(accepter).length, 1);
  rpc(accepter, 'select public.invite_withdraw($1::uuid,$2::uuid)',
    [accepted5.acceptanceId, key()]);
  assert.deepEqual(myWaiting(accepter), []);

  // Concurrency: a recovery read holding its locks serializes a
  // concurrent withdraw (no deadlock, no stale projection), and a
  // withdraw that commits first leaves the waiting read empty.
  const link6 = createLink(inviter4);
  const accepted6 = respond(accepter, tokenFromLink(link6.linkUrl), 'accept');
  const listSession = await actorSession('waiting-list', accepter);
  const listed = await listSession.send('select public.invite_my_waiting()');
  assert.ok(listed.includes(accepted6.acceptanceId));
  const withdrawSession = await actorSession('waiting-withdraw', accepter);
  const withdrawPromise = withdrawSession.send(
    `select public.invite_withdraw('${accepted6.acceptanceId}'::uuid,'${key()}'::uuid)`);
  await blocked('waiting-withdraw');
  await listSession.send('commit');
  await listSession.close();
  assert.ok((await withdrawPromise).includes('withdrawn'));
  await withdrawSession.send('commit');
  await withdrawSession.close();
  assert.deepEqual(myWaiting(accepter), []);

  const link7 = createLink(inviter4);
  const accepted7 = respond(accepter, tokenFromLink(link7.linkUrl), 'accept');
  const firstWithdraw = await actorSession('waiting-withdraw-first', accepter);
  const firstResult = await firstWithdraw.send(
    `select public.invite_withdraw('${accepted7.acceptanceId}'::uuid,'${key()}'::uuid)`);
  assert.ok(firstResult.includes('withdrawn'));
  const secondList = await actorSession('waiting-list-second', accepter);
  const secondPromise = secondList.send('select public.invite_my_waiting()');
  await blocked('waiting-list-second');
  await firstWithdraw.send('commit');
  await firstWithdraw.close();
  const secondResult = JSON.parse(await secondPromise);
  assert.deepEqual(secondResult.data.acceptances, []);
  await secondList.send('commit');
  await secondList.close();

  await drainWorker();
});

await drainWorker();
restoreRates();
sql(`delete from reel_private.formation_block
  where blocker in ('${A.id}','${B.id}','${C.id}','${D.id}')
     or blocked in ('${A.id}','${B.id}','${C.id}','${D.id}')`);
console.log('R2-A invitation DB functional/security/concurrency PASS');