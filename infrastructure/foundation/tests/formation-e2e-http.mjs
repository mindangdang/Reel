// R2-F real-stack HTTP journeys (F-03/F-04/F-11/F-12/F-19/F-22 and
// waiting recovery after a fresh sign-in). Real local Auth/PostgREST/Edge
// only; synthetic accounts; credentials, tokens and secret keys are never
// printed. Complements the per-slice suites: same-batch sequential choice
// of several accepters, the four-team limit over HTTP, concurrent choice
// races, and receipt replay after a simulated lost response.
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
const secretKey = readFileSync('supabase/functions/.env', 'utf8')
  .match(/^REEL_INVITATION_SECRET_KEY=([0-9a-f]{64})$/m)?.[1];
assert.ok(secretKey, 'local invitation Edge secret missing');

const psqlArgs = ['-X', '-h', '127.0.0.1', '-p', '55322', '-U', 'postgres',
  '-d', 'postgres', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose', '-qAt'];
const psqlEnv = {PATH: process.env.PATH, PGPASSWORD: 'postgres',
  PGCONNECT_TIMEOUT: '5', PGSSLMODE: 'disable',
  PGOPTIONS: '-c statement_timeout=15000'};
function sql(statement, params = []) {
  assert.ok(params.every(p => typeof p === 'string' &&
    /^[a-zA-Z0-9_+.-]+$/.test(p)), 'unsafe fixture parameter');
  const input = params.length
    ? statement + '\n\\bind ' + params.join(' ') + '\n\\g\n'
    : statement + ';\n';
  try {
    return execFileSync('psql', psqlArgs, {env: psqlEnv, input,
      encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'],
      timeout: 20000}).trim();
  } catch (error) {
    throw new Error(pgDiagnostic('statement', error.stderr, error.code));
  }
}
sql(`update reel_private.formation_invitation_config
  set secret_key_digest=decode($1,'hex'), updated_at=clock_timestamp()
  where singleton`, [createHash('sha256').update(secretKey).digest('hex')]);
sql(`update reel_private.formation_rate_config
  set window_seconds=3600, max_attempts=10000;
  delete from reel_private.formation_rate_bucket`);

const workerPort = new LocalWorkerPort(
  localWorkerTransactions((s, p) => sql(s, p)), 60, 0);
const workerTransactions = {
  async describe(eventId) {
    const value = sql(`select jsonb_build_object(
      'eventId',o.id,'eventType',o.event_type,'channel',d.channel,
      'invitationId',d.invitation_id,'issuerId',d.issuer,
      'generation',d.generation,'attempt',d.attempt)
      from reel_private.outbox o
      left join reel_private.invitation_delivery_intent d
        on d.event_id=o.id
      where o.id=$1::uuid`, [eventId]);
    if (!value) return null;
    const parsed = JSON.parse(value);
    return {...parsed,
      generation: parsed.generation === null ? null : BigInt(parsed.generation),
      attempt: parsed.attempt === null ? null : BigInt(parsed.attempt)};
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
  return fetch(base + path, {method, redirect: 'error',
    headers: {apikey: apiKey,
      ...(token ? {authorization: 'Bearer ' + token} : {}),
      'content-type': type},
    ...(body === undefined ? {} : {
      body: type === 'application/json' ? JSON.stringify(body) : body})});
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
  let response = await rawRequest(path, account?.token || null, body,
    method, type);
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

const phoneBase = 70000000 + Math.floor(Math.random() * 1000000);
const syntheticPhone = offset =>
  '+8210' + String(phoneBase + offset).padStart(8, '0');

async function makeAccount(nickname, options = {}) {
  const credentials = {email: 'synthetic-' + key() + '@example.invalid',
    password: key()};
  assert.ok((await rawRequest('/auth/v1/admin/users', admin,
    {...credentials, email_confirm: true}, 'POST', 'application/json',
    admin)).ok);
  const sessionResponse = await rawRequest(
    '/auth/v1/token?grant_type=password', null, credentials);
  assert.ok(sessionResponse.ok);
  const session = await sessionResponse.json();
  const account = {token: session.access_token,
    refresh: session.refresh_token, credentials,
    authId: session.user.id, nickname};
  account.id = (await ok(await rpc(account, 'identity_ensure_account'),
    'ensure account')).accountId;
  for (const policy of ['terms', 'privacy', 'location', 'disclosure']) {
    await ok(await rpc(account, 'policy_consent_record', {
      p_policy_id: policy, p_version: 'local-v1', p_granted: true,
      p_idempotency_key: key()}), 'consent');
  }
  await ok(await rpc(account, 'profile_save', {
    p_patch: {nickname, intro: 'synthetic e2e profile', region: '마포구',
      interestIds: ['coffee', 'run', 'book'], age: 25, gender: 'male'},
    p_revision: 0, p_idempotency_key: key()}), 'profile save');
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
  if (options.phone) {
    account.phone = options.phone;
    sql(`update auth.users set phone=$2,
      phone_confirmed_at=clock_timestamp() where id=$1::uuid`,
      [account.authId, options.phone.replace('+', '')]);
  }
  return account;
}
// A brand-new sign-in with no local state: waiting must restore from the
// server projection alone.
async function freshSignIn(account) {
  const response = await rawRequest('/auth/v1/token?grant_type=password',
    null, account.credentials);
  assert.ok(response.ok, 'fresh sign-in');
  const session = await response.json();
  return {...account, token: session.access_token,
    refresh: session.refresh_token};
}
async function linkAccept(inviter, accepter) {
  const link = await ok(await edge(inviter,
    {action: 'create_link', idempotencyKey: key()}), 'create link');
  const accepted = await ok(await rpc(accepter, 'invite_respond', {
    p_invite_token: link.linkUrl.split('#invite_token=')[1],
    p_action: 'accept', p_idempotency_key: key()}), 'accept link');
  assert.equal(accepted.state, 'waiting');
  return {link, accepted};
}
const choose = (inviter, batchId, acceptanceId, idempotencyKey = key()) =>
  rpc(inviter, 'team_choose_teammate', {p_invite_batch_id: batchId,
    p_acceptance_id: acceptanceId, p_idempotency_key: idempotencyKey});

await drainWorker();
const A = await makeAccount('E2eInviter', {phone: syntheticPhone(1)});
const B = await makeAccount('E2eFirst', {phone: syntheticPhone(2)});
const C = await makeAccount('E2eSecond', {phone: syntheticPhone(3)});
const D = await makeAccount('E2eThird', {phone: syntheticPhone(4)});
const E = await makeAccount('E2eOtherInviter');

// F-03: one phone batch, three member accepters.
const batch = await ok(await edge(A, {action: 'send_phones',
  targets: [B, C, D].map(member => ({phone_e164: member.phone})),
  idempotencyKey: key()}), 'send phones batch');
assert.equal(batch.results.length, 3);
const acceptanceOf = {};
for (const [index, member] of [B, C, D].entries()) {
  const accepted = await ok(await rpc(member, 'invite_respond_member', {
    p_invitation_id: batch.results[index].invitationId,
    p_action: 'accept', p_idempotency_key: key()}), 'member accept');
  assert.equal(accepted.state, 'waiting');
  acceptanceOf[member.nickname] = accepted.acceptanceId;
}
await drainWorker();

// F-22: B declines another invitation while waiting; the wait is intact.
const otherLink = await ok(await edge(E,
  {action: 'create_link', idempotencyKey: key()}), 'other link');
assert.equal((await ok(await rpc(B, 'invite_respond', {
  p_invite_token: otherLink.linkUrl.split('#invite_token=')[1],
  p_action: 'decline', p_idempotency_key: key()}), 'decline while waiting'))
  .state, 'declined');
assert.equal((await ok(await rpc(B, 'invite_wait_status',
  {p_invite_batch_id: batch.inviteBatchId}), 'wait after decline')).state,
  'waiting');

// Waiting recovery: fresh sign-in, no local cache, server projection only.
const restored = await ok(await rpc(await freshSignIn(B),
  'invite_my_waiting', {}), 'waiting recovery');
assert.deepEqual(restored.acceptances.map(row => row.acceptanceId),
  [acceptanceOf.E2eFirst]);
assert.equal(restored.acceptances[0].inviteBatchId, batch.inviteBatchId);

// F-11/F-12: choose B, then replay the identical key+payload as after a
// lost response. Exactly one team exists and the receipt is returned.
const chooseKey = key();
const chosenB = await ok(await choose(A, batch.inviteBatchId,
  acceptanceOf.E2eFirst, chooseKey), 'choose first');
const replayB = await ok(await choose(A, batch.inviteBatchId,
  acceptanceOf.E2eFirst, chooseKey), 'choose replay after lost response');
assert.equal(replayB.team.teamId, chosenB.team.teamId);
assert.equal(sql(`select count(*) from reel_private.team
  where state='active' and (inviter=$1::uuid or accepter=$1::uuid)`,
  [A.id]), '1', 'replay created a duplicate team effect');

// F-03 continued: choose C from the same batch; batch stays open and D
// keeps waiting with no not-selected notice until the batch closes.
const chosenC = await ok(await choose(A, batch.inviteBatchId,
  acceptanceOf.E2eSecond), 'choose second from same batch');
assert.notEqual(chosenC.team.teamId, chosenB.team.teamId);
assert.equal((await ok(await rpc(A, 'my_teams', {}), 'teams after two'))
  .activeCount, 2);
assert.equal((await ok(await rpc(D, 'invite_wait_status',
  {p_invite_batch_id: batch.inviteBatchId}), 'third still waiting')).state,
  'waiting');
const inboxBeforeClose = await ok(await rpc(D, 'formation_inbox_list',
  {p_limit: 100}), 'third inbox before close');
assert.equal(inboxBeforeClose.events.filter(event =>
  event.destinationKind === 'invitation' &&
  event.destinationId === batch.results[2].invitationId &&
  /not_selected|closed/.test(event.eventType)).length, 0,
  'unselected notice sent before batch close');
await ok(await rpc(A, 'invite_manage', {p_action: 'close_unselected',
  p_invite_batch_id: batch.inviteBatchId, p_invitation_id: null,
  p_expected_revision: null, p_idempotency_key: key(),
  p_secret_key: null}), 'close batch');
assert.equal((await ok(await rpc(D, 'invite_wait_status',
  {p_invite_batch_id: batch.inviteBatchId}), 'third after close')).state,
  'not_selected');
await drainWorker();
const inboxAfterClose = await ok(await rpc(D, 'formation_inbox_list',
  {p_limit: 100}), 'third inbox after close');
assert.equal(inboxAfterClose.events.filter(event =>
  /not_selected|closed/.test(event.eventType)).length, 1,
  'exactly one not-selected notice after close');
console.log('PASS e2e F-03/F-11/F-12/F-22 batch choice, replay, waiting');

// F-04: fill A to four active teams, then a fifth choice is refused with
// TEAM_LIMIT_REACHED and the acceptance survives for later.
const F = await makeAccount('E2eFourth');
const G = await makeAccount('E2eFifth');
const H = await makeAccount('E2eSixth');
for (const member of [F, G]) {
  const {link, accepted} = await linkAccept(A, member);
  await ok(await choose(A, link.inviteBatchId, accepted.acceptanceId),
    'fill team slot');
}
assert.equal((await ok(await rpc(A, 'my_teams', {}), 'four teams'))
  .activeCount, 4);
const fifth = await linkAccept(A, H);
await no(await choose(A, fifth.link.inviteBatchId,
  fifth.accepted.acceptanceId), 409, 'TEAM_LIMIT_REACHED');
assert.equal((await ok(await rpc(H, 'invite_wait_status',
  {p_invite_batch_id: fifth.link.inviteBatchId}),
  'fifth acceptance preserved')).state, 'waiting');
assert.equal((await ok(await rpc(A, 'my_teams', {}), 'still four'))
  .activeCount, 4);
console.log('PASS e2e F-04 four-team limit over HTTP');

// F-19a: concurrent choice of the same acceptance with different keys:
// exactly one success, exactly one active team for the pair.
const I = await makeAccount('E2eRaceInviter');
const J = await makeAccount('E2eRaceAccepter');
const race = await linkAccept(I, J);
const raceResults = await Promise.all([
  choose(I, race.link.inviteBatchId, race.accepted.acceptanceId),
  choose(I, race.link.inviteBatchId, race.accepted.acceptanceId),
]);
assert.equal(raceResults.filter(r => r.ok).length, 1,
  'same-acceptance race must have exactly one winner');
const raceLoser = raceResults.find(r => !r.ok);
assert.ok([404, 409].includes(raceLoser.status),
  'race loser must fail generically, HTTP ' + raceLoser.status);
const raceLoserBody = await raceLoser.json();
assert.ok(['RESOURCE_NOT_FOUND', 'INVALID_STATE', 'ALREADY_SELECTED']
  .includes(raceLoserBody.message),
  'race loser error must not expose partner state: ' +
  raceLoserBody.message);
assert.equal(sql(`select count(*) from reel_private.team
  where state='active'
    and ((inviter=$1::uuid and accepter=$2::uuid)
      or (inviter=$2::uuid and accepter=$1::uuid))`, [I.id, J.id]), '1');

// F-19b: concurrent choice for the last free slot (three active teams,
// two waiting accepters): one success, one TEAM_LIMIT_REACHED, cap holds.
const K = await makeAccount('E2eSlotInviter');
for (const nickname of ['E2eSlotOne', 'E2eSlotTwo', 'E2eSlotThree']) {
  const member = await makeAccount(nickname);
  const {link, accepted} = await linkAccept(K, member);
  await ok(await choose(K, link.inviteBatchId, accepted.acceptanceId),
    'slot fill');
}
const slotA = await linkAccept(K, await makeAccount('E2eSlotFour'));
const slotB = await linkAccept(K, await makeAccount('E2eSlotFive'));
const slotResults = await Promise.all([
  choose(K, slotA.link.inviteBatchId, slotA.accepted.acceptanceId),
  choose(K, slotB.link.inviteBatchId, slotB.accepted.acceptanceId),
]);
assert.equal(slotResults.filter(r => r.ok).length, 1,
  'last-slot race must have exactly one winner');
const loser = slotResults.find(r => !r.ok);
assert.equal(loser.status, 409);
assert.equal((await loser.json()).message, 'TEAM_LIMIT_REACHED');
assert.equal((await ok(await rpc(K, 'my_teams', {}), 'cap holds'))
  .activeCount, 4);
console.log('PASS e2e F-19 concurrent choice races over HTTP');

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
console.log('R2-F formation e2e real JWT/PostgREST/Edge PASS');
