// Real local Auth/PostgREST/Edge R2-A invitation tests. Synthetic accounts
// and phone numbers only; credentials, tokens and secret keys are not printed.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash, randomInt, randomUUID as key} from 'node:crypto';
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
const phoneBase = randomInt(10000000, 89999999);
const syntheticPhone = offset => '+8210' + String(phoneBase + offset).padStart(8, '0');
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
      'eventId',o.id,'eventType',o.event_type,'channel',d.channel,
      'invitationId',d.invitation_id,'issuerId',d.issuer,
      'generation',d.generation,'attempt',d.attempt)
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
  if (options.registration === false) return account;
  for (const policy of ['terms', 'privacy', 'location', 'disclosure']) {
    await ok(await rpc(account, 'policy_consent_record', {
      p_policy_id: policy, p_version: 'local-v1', p_granted: true,
      p_idempotency_key: key(),
    }), 'consent');
  }
  await ok(await rpc(account, 'profile_save', {
    p_patch: {
      nickname, intro: 'synthetic invitation profile', region: '마포구',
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
  if (options.phone) {
    account.phone = options.phone;
    sql(`update auth.users set phone=$2,
      phone_confirmed_at=clock_timestamp() where id=$1::uuid`,
      [account.authId, options.phone.replace('+', '')]);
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
  if (options.state) {
    sql(`begin;
      select reel_private.change_account_guard('${account.id}', false);
      update reel_private.user_account set account_state='${options.state}'
      where id='${account.id}';
      commit;`);
  }
  return account;
}

await drainWorker();
const A = await makeAccount('HttpInviter', {
  phone: syntheticPhone(21), verifiedAge: 26, verifiedGender: 'male',
});
const B = await makeAccount('HttpAccepter', {
  phone: syntheticPhone(22), candidateDisclosure: false,
  declaredAge: 24, declaredGender: 'female',
});
const C = await makeAccount('HttpOther');
const R = await makeAccount('HttpRestricted', {state: 'restricted'});
const P = await makeAccount('HttpPending', {registration: false});

await no(await rpc(null, 'invite_preview', {p_invite_token: 'f'.repeat(64)}),
  404, 'INVITE_INVALID');
await no(await rpc(null, 'invite_link_create',
  {p_idempotency_key: key(), p_secret_key: secretKey}));
await no(await rawRequest('/rest/v1/rpc/invite_preview', admin,
  {p_invite_token: 'f'.repeat(64)}, 'POST', 'application/json', admin));
await no(await rpc(A, 'invite_link_create',
  {p_idempotency_key: key(), p_secret_key: '0'.repeat(64)}),
  503, 'PROVIDER_UNAVAILABLE');

const createKey = key();
const link = await ok(await edge(A,
  {action: 'create_link', idempotencyKey: createKey}), 'edge create link');
assert.match(link.linkUrl, /^reel:\/\/invite#invite_token=[0-9a-f]{64}$/);
assert.ok(!link.linkUrl.includes('?'));
const token = link.linkUrl.split('#invite_token=')[1];
const replay = await ok(await edge(A,
  {action: 'create_link', idempotencyKey: createKey}), 'edge create replay');
assert.equal(replay.invitationId, link.invitationId);
assert.equal(replay.linkUrl, null);
assert.equal(replay.reissueRequired, true);
const preview = await ok(await rpc(null, 'invite_preview',
  {p_invite_token: token}), 'anon preview');
assert.deepEqual(Object.keys(preview).sort(),
  ['expiresAt', 'inviterNickname', 'isTeamFormationInvite', 'state']);
assert.equal(preview.inviterNickname, 'HttpInviter');
assert.equal(preview.state, 'valid');

const accepted = await ok(await rpc(B, 'invite_respond', {
  p_invite_token: token, p_action: 'accept', p_idempotency_key: key(),
}), 'accept link');
assert.equal(accepted.state, 'waiting');
assert.equal(accepted.inviterProfileSummary.age, 26);
const acceptances = await ok(await rpc(A, 'invite_acceptances',
  {p_invite_batch_id: link.inviteBatchId}), 'acceptances');
assert.equal(acceptances.acceptances.length, 1);
assert.equal('age' in acceptances.acceptances[0].accepterProfileSummary, false);
assert.equal((await ok(await rpc(B, 'invite_wait_status',
  {p_invite_batch_id: link.inviteBatchId}), 'wait status')).state, 'waiting');
const photoResponse = await request(A,
  '/functions/v1/profile-photo?photoId=' + B.photoId,
  undefined, 'GET', 'image/png');
assert.ok(photoResponse.ok, 'relationship photo read');
assert.deepEqual(Buffer.from(await photoResponse.arrayBuffer()), fixturePNG());
await no(await request(C, '/functions/v1/profile-photo?photoId=' + B.photoId,
  undefined, 'GET', 'image/png'), 404);
const withdrawn = await ok(await rpc(B, 'invite_withdraw', {
  p_acceptance_id: accepted.acceptanceId, p_idempotency_key: key(),
}), 'withdraw');
assert.equal(withdrawn.state, 'withdrawn');
await no(await request(A, '/functions/v1/profile-photo?photoId=' + B.photoId,
  undefined, 'GET', 'image/png'), 404);
await drainWorker();

const nonmemberPhone = syntheticPhone(25);
const phoneBatch = await ok(await edge(A, {
  action: 'send_phones',
  targets: [{phone_e164: B.phone}, {phone_e164: nonmemberPhone}],
  idempotencyKey: key(),
}), 'edge send phones');
assert.equal(phoneBatch.results.length, 2);
const serialized = JSON.stringify(phoneBatch);
assert.ok(!serialized.includes(B.phone));
assert.ok(!serialized.includes(nonmemberPhone));
assert.ok(!serialized.includes('member_push'));
assert.ok(!serialized.includes('sms'));
const [memberInvite, smsInvite] = phoneBatch.results;
const inbox = await ok(await rpc(B, 'formation_inbox_list', {p_limit: 100}),
  'member inbox');
const memberEvent = inbox.events.find(event =>
  event.destinationKind === 'invitation' &&
  event.destinationId === memberInvite.invitationId);
assert.ok(memberEvent);
await ok(await rpc(B, 'formation_inbox_mark_read',
  {p_event_id: memberEvent.eventId}), 'mark inbox read');
assert.equal((await ok(await rpc(B, 'invite_respond_member', {
  p_invitation_id: memberInvite.invitationId, p_action: 'accept',
  p_idempotency_key: key(),
}), 'member accept')).state, 'waiting');
const smsSecret = await workerTransactions.secret(
  smsInvite.invitationId, A.id, secretKey);
assert.equal(smsSecret.phone, nonmemberPhone);
assert.equal((await ok(await rpc(C, 'invite_respond', {
  p_invite_token: smsSecret.token, p_action: 'accept',
  p_idempotency_key: key(),
}), 'sms token accept')).state, 'waiting');
await drainWorker();
await ok(await rpc(A, 'invite_manage', {
  p_action: 'close_unselected',
  p_invite_batch_id: phoneBatch.inviteBatchId,
  p_invitation_id: null, p_expected_revision: null,
  p_idempotency_key: key(), p_secret_key: null,
}), 'close phone batch');
assert.equal((await ok(await rpc(B, 'invite_wait_status',
  {p_invite_batch_id: phoneBatch.inviteBatchId}), 'closed wait')).state,
  'not_selected');
await drainWorker();

const manageLink = await ok(await edge(A,
  {action: 'create_link', idempotencyKey: key()}), 'manage link create');
const oldToken = manageLink.linkUrl.split('#invite_token=')[1];
await no(await edge(A, {
  action: 'manage', manageAction: 'resend',
  batchId: manageLink.inviteBatchId,
  invitationId: manageLink.invitationId,
  expectedRevision: manageLink.revision, idempotencyKey: key(),
}), 429, 'INVITE_RESEND_TOO_SOON');
sql(`update reel_private.invitation
  set last_dispatch_at=clock_timestamp()-interval '4 minutes',
      resend_available_at=clock_timestamp()-interval '1 minute'
  where id=$1::uuid`, [manageLink.invitationId]);
await ok(await edge(A, {
  action: 'manage', manageAction: 'resend',
  batchId: manageLink.inviteBatchId,
  invitationId: manageLink.invitationId,
  idempotencyKey: key(),
}), 'edge resend');
const reissued = await ok(await edge(A, {
  action: 'manage', manageAction: 'reissue',
  batchId: manageLink.inviteBatchId,
  invitationId: manageLink.invitationId,
  idempotencyKey: key(),
}), 'edge reissue');
const newToken = reissued.linkUrl.split('#invite_token=')[1];
await no(await rpc(null, 'invite_preview', {p_invite_token: oldToken}),
  404, 'INVITE_INVALID');
assert.equal((await ok(await rpc(null, 'invite_preview',
  {p_invite_token: newToken}), 'reissued preview')).state, 'valid');
await drainWorker();
const batches = await ok(await rpc(A, 'invite_batches',
  {p_invite_batch_id: manageLink.inviteBatchId, p_limit: 50}), 'batches');
assert.equal(batches.batches[0].invitations[0].dispatchState, 'sent');
await ok(await rpc(A, 'invite_manage', {
  p_action: 'cancel_batch',
  p_invite_batch_id: manageLink.inviteBatchId,
  p_invitation_id: null, p_expected_revision: null,
  p_idempotency_key: key(), p_secret_key: null,
}), 'cancel manage batch');
await drainWorker();

await no(await edge(R, {action: 'create_link', idempotencyKey: key()}),
  403, 'ACCOUNT_RESTRICTED');
await no(await edge(P, {action: 'create_link', idempotencyKey: key()}),
  403, 'REGISTRATION_INCOMPLETE');

sql(`update reel_private.formation_rate_config
  set window_seconds=60, max_attempts=2
  where scope='invite_preview_global';
  delete from reel_private.formation_rate_bucket`);
await no(await rpc(null, 'invite_preview', {p_invite_token: 'e'.repeat(64)}),
  404, 'INVITE_INVALID');
await no(await rpc(null, 'invite_preview', {p_invite_token: 'd'.repeat(64)}),
  404, 'INVITE_INVALID');
await no(await rpc(null, 'invite_preview', {p_invite_token: 'c'.repeat(64)}),
  429, 'RATE_LIMITED');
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
console.log('R2-A invitation real JWT/PostgREST/Edge PASS');
