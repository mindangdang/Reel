// Real local Auth/PostgREST/Edge R2-C team profile/condition tests. Synthetic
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
const A = await makeAccount('HttpCondInviter', {
  verifiedAge: 26, verifiedGender: 'male',
});
const B = await makeAccount('HttpCondAccepter', {
  candidateDisclosure: false, declaredAge: 24, declaredGender: 'female',
});
const C = await makeAccount('HttpCondOther');


const datePlus = days => {
  const now = new Date(Date.now() + 9 * 3600 * 1000);
  const today = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
  return new Date(today + days * 86400000).toISOString().slice(0, 10);
};
const schedule = {timezone: 'Asia/Seoul',
  days: [{date: datePlus(7), hourSlots: [18, 19]}]};

await no(await rpc(null, 'team_condition_get', {p_team_id: key()}));
await no(await rawRequest('/rest/v1/rpc/team_condition_get', admin,
  {p_team_id: key()}, 'POST', 'application/json', admin));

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
assert.equal(chosen.team.teamProfile, null);
assert.equal(chosen.team.teamCondition, null);

// Team profile save through PostgREST; partner sees it in TEAM-10.
const profile = await ok(await rpc(A, 'team_profile_save', {
  p_team_id: teamId, p_name: '주말러너즈', p_intro: '같이 뛰어요',
  p_expected_revision: 0, p_idempotency_key: key(),
}), 'profile save');
assert.equal(profile.team.teamProfile.name, '주말러너즈');
assert.equal(profile.team.teamProfile.revision, 1);
const detailB = await ok(await rpc(B, 'team_detail', {p_team_id: teamId}),
  'partner detail');
assert.equal(detailB.team.teamProfile.name, '주말러너즈');
await no(await rpc(B, 'team_profile_save', {
  p_team_id: teamId, p_name: '낡은수정', p_intro: null,
  p_expected_revision: 0, p_idempotency_key: key(),
}), 409, 'VERSION_CONFLICT');

// Condition save, peer approve, COND-02 read.
const saved = await ok(await rpc(A, 'team_condition_save', {
  p_team_id: teamId, p_expected_base_version: 0, p_schedule: schedule,
  p_activities: ['카페', '산책'], p_region_code: '마포구',
  p_anywhere: false, p_idempotency_key: key(),
}), 'condition save');
assert.equal(saved.condition.state, 'awaiting_peer');
assert.equal(saved.condition.myDecision, 'approved');
assert.equal(saved.condition.peerDecision, null);
assert.equal(saved.applied, null);
const draftB = await ok(await rpc(B, 'team_condition_get',
  {p_team_id: teamId}), 'condition get');
assert.equal(draftB.draft.version, 1);
assert.equal(draftB.draft.myDecision, null);
assert.deepEqual(draftB.draft.schedule, schedule);
const approved = await ok(await rpc(B, 'team_condition_decide', {
  p_team_id: teamId,
  p_condition_version_id: saved.condition.conditionVersionId,
  p_version: 1, p_decision: 'approve', p_idempotency_key: key(),
}), 'condition approve');
assert.equal(approved.condition.state, 'approved');
const listA = await ok(await rpc(A, 'my_teams', {}), 'my teams');
assert.equal(listA.teams[0].conditionState, 'approved');
assert.equal(listA.teams[0].conditionVersion, 1);

// Non-member is indistinguishable from a nonexistent Team.
await no(await rpc(C, 'team_condition_get', {p_team_id: teamId}),
  404, 'RESOURCE_NOT_FOUND');
await no(await rpc(C, 'team_profile_save', {
  p_team_id: teamId, p_name: '침입', p_intro: null,
  p_expected_revision: 1, p_idempotency_key: key(),
}), 404, 'RESOURCE_NOT_FOUND');
await no(await rpc(C, 'team_condition_save', {
  p_team_id: teamId, p_expected_base_version: 1, p_schedule: schedule,
  p_activities: [], p_region_code: null, p_anywhere: true,
  p_idempotency_key: key(),
}), 404, 'RESOURCE_NOT_FOUND');
await no(await rpc(C, 'team_condition_decide', {
  p_team_id: teamId,
  p_condition_version_id: saved.condition.conditionVersionId,
  p_version: 1, p_decision: 'reject', p_idempotency_key: key(),
}), 404, 'RESOURCE_NOT_FOUND');

// Invalid input is a validation error, not a state change.
await no(await rpc(A, 'team_condition_save', {
  p_team_id: teamId, p_expected_base_version: 1,
  p_schedule: {...schedule, gps: {lat: 37.5, lng: 127}},
  p_activities: [], p_region_code: null, p_anywhere: true,
  p_idempotency_key: key(),
}), 422, 'VALIDATION_FAILED');

await ok(await rpc(B, 'team_leave',
  {p_team_id: teamId, p_idempotency_key: key()}), 'leave team');
await no(await rpc(A, 'team_condition_get', {p_team_id: teamId}),
  404, 'RESOURCE_NOT_FOUND');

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
console.log('R2-C team condition real JWT/PostgREST/Edge PASS');
