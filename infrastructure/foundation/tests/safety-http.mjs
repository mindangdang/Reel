// Real local Auth/PostgREST/Edge R2-D block/report safety tests. Synthetic
// accounts only; credentials, tokens and secret keys are not printed.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash, randomUUID as key} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {fixturePNG} from './png-fixture.mjs';
import {LocalWorkerPort} from '../local-worker.ts';
import {localWorkerTransactions} from '../local-worker-db.ts';
import {runInvitationWorkerOnce} from '../invitation-worker.ts';
import {pgDiagnostic} from './pg-diagnostic.mjs';

const cfg = JSON.parse(execFileSync('npm',
  ['exec', '--offline', '--package=supabase@3.5.0', '--', 'supabase',
   '--workdir', process.cwd(), 'status', '-o', 'json'],
  {encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore']}));
const base = 'http://127.0.0.1:55321';
assert.equal(cfg.API_URL, base);
const anon = cfg.PUBLISHABLE_KEY ?? cfg.ANON_KEY;
const admin = cfg.SERVICE_ROLE_KEY;
assert.ok(anon && admin);

const envText = readFileSync('supabase/functions/.env', 'utf8');
const secretKey = envText.match(/^REEL_INVITATION_SECRET_KEY=([0-9a-f]{64})$/m)?.[1];
assert.ok(secretKey, 'local invitation Edge secret missing; restart via local.sh start');

const psqlArgs = ['-X', '-h', '127.0.0.1', '-p', '55322', '-U', 'postgres',
  '-d', 'postgres', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose', '-qAt'];
const psqlEnv = {
  PATH: process.env.PATH, PGPASSWORD: 'postgres',
  PGCONNECT_TIMEOUT: '5', PGSSLMODE: 'disable',
  PGOPTIONS: '-c statement_timeout=15000',
};
function sql(statement, params = []) {
  assert.ok(params.every(p => typeof p === 'string' &&
    /^[a-zA-Z0-9_+.-]+$/.test(p)), 'unsafe fixture parameter');
  const input = params.length
    ? statement + '\n\\bind ' + params.join(' ') + '\n\\g\n'
    : statement + ';\n';
  try {
    return execFileSync('psql', psqlArgs, {
      env: psqlEnv, input, encoding: 'utf8',
      stdio: ['pipe', 'pipe', 'pipe'], timeout: 20000,
    }).trim();
  } catch (error) {
    throw new Error(pgDiagnostic('statement', error.stderr, error.code));
  }
}
const digest = createHash('sha256').update(secretKey).digest('hex');
sql(`update reel_private.formation_invitation_config
  set secret_key_digest=decode($1,'hex'), updated_at=clock_timestamp()
  where singleton`, [digest]);
sql(`update reel_private.formation_rate_config
  set window_seconds=3600, max_attempts=10000;
  delete from reel_private.formation_rate_bucket`);

const workerDb = localWorkerTransactions((statement, params) => sql(statement, params));
const workerPort = new LocalWorkerPort(workerDb, 60, 0);
const workerTransactions = {
  async describe(eventId) {
    const value = sql(`select jsonb_build_object(
      'eventId',o.id,'eventType',o.event_type,
      'channel',d.channel,'invitationId',d.invitation_id,
      'issuerId',d.issuer,'generation',d.generation,
      'attempt',d.attempt)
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
    const value = sql(
      'select reel_private.invitation_secret_get($1::uuid,$2::uuid,$3)',
      [invitationId, issuerId, runtimeKey]);
    return value ? JSON.parse(value) : null;
  },
};
async function drainWorker() {
  for (let i = 0; i < 300; i++) {
    const result = await runInvitationWorkerOnce(
      workerPort, workerTransactions, 'accepted', secretKey);
    if (result === 'idle') return;
    assert.notEqual(result, 'stale');
    if (result === 'retry') {
      sql(`update reel_private.outbox
        set available_at=clock_timestamp()-interval '1 second'
        where acked_at is null`);
    }
  }
  throw new Error('worker drain did not become idle');
}

async function rawRequest(path, token, body, method = 'POST',
  type = 'application/json', apiKey = anon) {
  return fetch(base + path, {
    method, redirect: 'error',
    headers: {
      apikey: apiKey,
      ...(token ? {authorization: 'Bearer ' + token} : {}),
      'content-type': type,
    },
    ...(body === undefined ? {} : {
      body: type === 'application/json' ? JSON.stringify(body) : body,
    }),
  });
}
async function refresh(account) {
  const response = await rawRequest('/auth/v1/token?grant_type=refresh_token',
    null, {refresh_token: account.refresh});
  assert.ok(response.ok, 'token refresh failed');
  const session = await response.json();
  account.token = session.access_token;
  account.refresh = session.refresh_token;
}
async function request(account, path, body, method = 'POST',
  type = 'application/json') {
  let response = await rawRequest(path, account?.token || null, body, method, type);
  if (account && response.status === 401) {
    await refresh(account);
    response = await rawRequest(path, account.token, body, method, type);
  }
  return response;
}
const rpc = (account, name, body = {}) =>
  request(account, '/rest/v1/rpc/' + name, body);
const edge = (account, body) =>
  request(account, '/functions/v1/invitation', body);
async function ok(response, label) {
  if (!response.ok) {
    const body = await response.json().catch(() => ({}));
    assert.fail(label + ' HTTP ' + response.status + ' ' +
      (body.message ?? body.error?.code ?? 'unknown'));
  }
  return (await response.json()).data;
}
async function no(response, status, code) {
  assert.equal(response.ok, false);
  if (status) assert.equal(response.status, status);
  if (code) {
    const body = await response.json();
    assert.equal(body.message ?? body.error?.code, code);
  }
}
async function makeAccount(nickname, options = {}) {
  const credentials = {
    email: 'synthetic-' + key() + '@example.invalid', password: key(),
  };
  assert.ok((await rawRequest('/auth/v1/admin/users', admin,
    {...credentials, email_confirm: true}, 'POST', 'application/json', admin)).ok);
  const sessionResponse = await rawRequest(
    '/auth/v1/token?grant_type=password', null, credentials);
  assert.ok(sessionResponse.ok);
  const session = await sessionResponse.json();
  const account = {
    token: session.access_token, refresh: session.refresh_token,
    authId: session.user.id, nickname,
  };
  const capability = await ok(await rpc(account, 'identity_ensure_account'),
    'ensure account');
  account.id = capability.accountId;
  for (const policy of ['terms', 'privacy', 'location', 'disclosure']) {
    await ok(await rpc(account, 'policy_consent_record', {
      p_policy_id: policy, p_version: 'local-v1', p_granted: true,
      p_idempotency_key: key(),
    }), 'consent');
  }
  await ok(await rpc(account, 'profile_save', {
    p_patch: {
      nickname, intro: 'synthetic team profile', region: '마포구',
      interestIds: ['coffee', 'run', 'book'],
      age: options.declaredAge ?? 25,
      gender: options.declaredGender ?? 'male',
    },
    p_revision: 0, p_idempotency_key: key(),
  }), 'profile save');
  const photoId = (await ok(await rpc(account, 'profile_photo_reserve',
    {p_idempotency_key: key()}), 'photo reserve')).photoId;
  account.photoId = photoId;
  assert.ok((await request(account,
    '/functions/v1/profile-photo?photoId=' + photoId,
    fixturePNG(), 'POST', 'image/png')).ok, 'photo upload');
  await ok(await rpc(account, 'profile_photo_commit',
    {p_photo_id: photoId, p_idempotency_key: key()}), 'photo commit');
  await ok(await rpc(account, 'registration_complete',
    {p_idempotency_key: key()}), 'registration complete');
  if (options.candidateDisclosure === false) {
    sql(`update reel_private.profile set candidate_photo_disclosure=false
      where account_id=$1::uuid`, [account.id]);
  }
  if (options.verifiedAge) {
    sql(`begin;
      select reel_private.change_account_guard('${account.id}', false);
      update reel_private.user_account
      set pass_status='verified', verified_age=${options.verifiedAge},
          verified_gender='${options.verifiedGender}'
      where id='${account.id}';
      commit;`);
  }
  return account;
}

await drainWorker();
const A = await makeAccount('HttpSafetyInviter', {
  verifiedAge: 26, verifiedGender: 'male',
});
const B = await makeAccount('HttpSafetyAccepter', {
  candidateDisclosure: false, declaredAge: 24, declaredGender: 'female',
});
const C = await makeAccount('HttpSafetyOther');


const datePlus = days => {
  const now = new Date(Date.now() + 9 * 3600 * 1000);
  const today = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
  return new Date(today + days * 86400000).toISOString().slice(0, 10);
};
const schedule = {timezone: 'Asia/Seoul',
  days: [{date: datePlus(7), hourSlots: [18, 19]}]};


// Anon and service-role cannot call SAFETY RPCs.
await no(await rpc(null, 'safety_blocks_reports', {}));
await no(await rawRequest('/rest/v1/rpc/safety_blocks_reports', admin,
  {}, 'POST', 'application/json', admin));
await no(await rpc(null, 'safety_block',
  {p_target_user_ref: B.id, p_idempotency_key: key()}));
await no(await rawRequest('/rest/v1/rpc/safety_block', admin,
  {p_target_user_ref: B.id, p_idempotency_key: key()},
  'POST', 'application/json', admin));
await no(await rpc(null, 'safety_team_targets', {}));
await no(await rawRequest('/rest/v1/rpc/safety_team_targets', admin,
  {}, 'POST', 'application/json', admin));

// Build an active Team with an approved condition over real HTTP.
const link = await ok(await edge(A,
  {action: 'create_link', idempotencyKey: key()}), 'edge create link');
const accepted = await ok(await rpc(B, 'invite_respond', {
  p_invite_token: link.linkUrl.split('#invite_token=')[1],
  p_action: 'accept', p_idempotency_key: key(),
}), 'accept link');
const chosen = await ok(await rpc(A, 'team_choose_teammate', {
  p_invite_batch_id: link.inviteBatchId,
  p_acceptance_id: accepted.acceptanceId, p_idempotency_key: key(),
}), 'choose teammate');
const teamId = chosen.team.teamId;
const saved = await ok(await rpc(A, 'team_condition_save', {
  p_team_id: teamId, p_expected_base_version: 0, p_schedule: schedule,
  p_activities: ['카페', '산책'], p_region_code: '마포구',
  p_anywhere: false, p_idempotency_key: key(),
}), 'condition save');
await ok(await rpc(B, 'team_condition_decide', {
  p_team_id: teamId,
  p_condition_version_id: saved.condition.conditionVersionId,
  p_version: 1, p_decision: 'approve', p_idempotency_key: key(),
}), 'condition approve');
// Partner photo is reachable through the Edge function before block.
assert.ok((await request(A,
  '/functions/v1/profile-photo?photoId=' + B.photoId,
  undefined, 'GET')).ok, 'photo before block');

// Report alone changes nothing and stays private.
const reported = await ok(await rpc(A, 'safety_report_submit', {
  p_target_user_ref: B.id, p_reason_code: 'harassment',
  p_context: {team_id: teamId}, p_statement: 'synthetic http statement',
  p_idempotency_key: key(),
}), 'report submit');
assert.equal(reported.report.state, 'submitted');
const detailAfterReport = await ok(await rpc(B, 'team_detail',
  {p_team_id: teamId}), 'detail after report');
assert.equal(detailAfterReport.team.state, 'active');
const safetyB = await ok(await rpc(B, 'safety_blocks_reports', {}),
  'target safety list');
assert.deepEqual(safetyB.reports, []);
assert.deepEqual(safetyB.blocks, []);
const safetyA = await ok(await rpc(A, 'safety_blocks_reports', {}),
  'reporter safety list');
assert.equal(safetyA.reports.length, 1);
assert.equal('targetUserRef' in safetyA.reports[0], false);
assert.equal('statement' in safetyA.reports[0], false);

// Validation and non-disclosure over HTTP status mapping.
await no(await rpc(A, 'safety_block',
  {p_target_user_ref: A.id, p_idempotency_key: key()}),
  422, 'VALIDATION_FAILED');
await no(await rpc(A, 'safety_block',
  {p_target_user_ref: key(), p_idempotency_key: key()}),
  404, 'RESOURCE_NOT_FOUND');
// An unrelated existing account is the same uniform 404 (Q5 oracle
// closure over HTTP), as is a fresh unblock with no own block row.
await no(await rpc(A, 'safety_block',
  {p_target_user_ref: C.id, p_idempotency_key: key()}),
  404, 'RESOURCE_NOT_FOUND');
await no(await rpc(A, 'safety_unblock',
  {p_target_user_ref: C.id, p_idempotency_key: key()}),
  404, 'RESOURCE_NOT_FOUND');
await no(await rpc(A, 'safety_report_submit', {
  p_target_user_ref: C.id, p_reason_code: 'harassment',
  p_context: {team_id: teamId}, p_statement: null,
  p_idempotency_key: key(),
}), 404, 'RESOURCE_NOT_FOUND');

// Block dissolves the Team and closes every relation surface.
const blockKey = key();
const blocked = await ok(await rpc(A, 'safety_block',
  {p_target_user_ref: B.id, p_idempotency_key: blockKey}), 'block');
assert.equal(blocked.block.state, 'blocked');
assert.ok(blocked.block.blockedAt);
const blockedReplay = await ok(await rpc(A, 'safety_block',
  {p_target_user_ref: B.id, p_idempotency_key: blockKey}), 'block replay');
assert.equal(blockedReplay.block.blockedAt, blocked.block.blockedAt);
await no(await rpc(A, 'team_detail', {p_team_id: teamId}),
  404, 'RESOURCE_NOT_FOUND');
await no(await rpc(B, 'team_detail', {p_team_id: teamId}),
  404, 'RESOURCE_NOT_FOUND');
await no(await rpc(A, 'team_condition_get', {p_team_id: teamId}),
  404, 'RESOURCE_NOT_FOUND');
assert.equal((await ok(await rpc(A, 'my_teams', {}), 'my teams A'))
  .teams.length, 0);
assert.equal((await ok(await rpc(B, 'my_teams', {}), 'my teams B'))
  .teams.length, 0);
const photoAfter = await request(A,
  '/functions/v1/profile-photo?photoId=' + B.photoId, undefined, 'GET');
assert.equal(photoAfter.ok, false);
// Inbox: selected notice revoked, disbanded notice delivered once.
await drainWorker();
const inboxB = await ok(await rpc(B, 'formation_inbox_list',
  {p_limit: 100}), 'inbox B');
assert.equal(inboxB.events.filter(
  item => item.eventType === 'formation.team.disbanded').length, 1);
assert.equal(inboxB.events.filter(
  item => item.eventType === 'formation.invitation.selected').length, 0);
const inboxA = await ok(await rpc(A, 'formation_inbox_list',
  {p_limit: 100}), 'inbox A');
assert.equal(inboxA.events.filter(
  item => item.eventType === 'formation.team.disbanded').length, 0);
// Own block list shows the target summary without a photo reference.
const listA = await ok(await rpc(A, 'safety_blocks_reports', {}),
  'block list A');
assert.equal(listA.blocks.length, 1);
assert.equal(listA.blocks[0].targetUserRef, B.id);
assert.equal('photoRef' in listA.blocks[0], false);
const listB = await ok(await rpc(B, 'safety_blocks_reports', {}),
  'block list B');
assert.deepEqual(listB.blocks, []);

// Unblock restores nothing; explicit re-formation creates a new Team.
const unblocked = await ok(await rpc(A, 'safety_unblock',
  {p_target_user_ref: B.id, p_idempotency_key: key()}), 'unblock');
assert.equal(unblocked.block.state, 'unblocked');
await no(await rpc(A, 'team_detail', {p_team_id: teamId}),
  404, 'RESOURCE_NOT_FOUND');
const link2 = await ok(await edge(A,
  {action: 'create_link', idempotencyKey: key()}), 'edge create link 2');
const accepted2 = await ok(await rpc(B, 'invite_respond', {
  p_invite_token: link2.linkUrl.split('#invite_token=')[1],
  p_action: 'accept', p_idempotency_key: key(),
}), 'accept link 2');
const chosen2 = await ok(await rpc(A, 'team_choose_teammate', {
  p_invite_batch_id: link2.inviteBatchId,
  p_acceptance_id: accepted2.acceptanceId, p_idempotency_key: key(),
}), 'choose teammate 2');
assert.notEqual(chosen2.team.teamId, teamId);

// Q6 over HTTP: restrict B; the minimal projection identifies the
// Team, general Formation stays denied, and report/block/list/
// unblock/leave succeed through the safety exception.
sql(`begin;
  select reel_private.change_account_guard('${B.id}', false);
  update reel_private.user_account set account_state='restricted'
  where id='${B.id}';
  commit;`);
const targets = await ok(await rpc(B, 'safety_team_targets', {}),
  'restricted safety targets');
assert.deepEqual(targets.teams, [{
  teamId: chosen2.team.teamId, partnerUserRef: A.id,
  partnerNickname: A.nickname}]);
await no(await rpc(B, 'my_teams', {}), 403, 'ACCOUNT_RESTRICTED');
await no(await rpc(B, 'team_detail', {p_team_id: chosen2.team.teamId}),
  403, 'ACCOUNT_RESTRICTED');
const restrictedReport = await ok(await rpc(B, 'safety_report_submit', {
  p_target_user_ref: A.id, p_reason_code: 'harassment',
  p_context: {team_id: chosen2.team.teamId}, p_statement: null,
  p_idempotency_key: key(),
}), 'restricted report');
assert.equal(restrictedReport.report.state, 'submitted');
const restrictedBlock = await ok(await rpc(B, 'safety_block',
  {p_target_user_ref: A.id, p_idempotency_key: key()}),
  'restricted block');
assert.equal(restrictedBlock.block.state, 'blocked');
assert.deepEqual((await ok(await rpc(B, 'safety_team_targets', {}),
  'restricted targets after block')).teams, []);
assert.equal((await ok(await rpc(B, 'safety_blocks_reports', {}),
  'restricted safety list')).blocks.length, 1);
await ok(await rpc(B, 'safety_unblock',
  {p_target_user_ref: A.id, p_idempotency_key: key()}),
  'restricted unblock');
await no(await rpc(B, 'safety_block',
  {p_target_user_ref: A.id, p_idempotency_key: key()}),
  404, 'RESOURCE_NOT_FOUND');
const restrictedLeave = await ok(await rpc(B, 'team_leave',
  {p_team_id: chosen2.team.teamId, p_idempotency_key: key()}),
  'restricted leave');
assert.equal(restrictedLeave.team.state, 'disbanded');
sql(`begin;
  select reel_private.change_account_guard('${B.id}', false);
  update reel_private.user_account set account_state='normal'
  where id='${B.id}';
  commit;`);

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
await drainWorker();
console.log('R2-D/R2-E-0b safety real JWT/PostgREST/Edge PASS');
