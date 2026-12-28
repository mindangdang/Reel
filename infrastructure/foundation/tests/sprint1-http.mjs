// Sprint 1 real-stack HTTP suite (G package): the signup ->
// profile/photo (Edge) -> invite -> Team -> Plan publish ->
// discovery -> photo bytes (Edge discovery path) -> application
// -> all-member consent -> payment_pending journey over real
// Auth/PostgREST/Edge, plus disclosure-withdrawal and block photo
// refusal, and one reservation-worker expiry + FIFO promotion
// driven through reservation-worker-run.mjs (service-role RPC).
// Complements sprint1-journey-db.mjs, which proves the same
// journey at RPC level; this suite proves the HTTP/Edge wiring
// (JWT, PostgREST parameter names, Edge byte relay, worker
// entry-point script) that the DB suite cannot.
//
// Fixture boundary (direct SQL, synthetic only): the invitation
// secret digest ops config, rate-limit relaxation (restored at
// the end), provider-verified PASS/face/age/gender state after
// registration, and the payment-deadline clock move for the
// worker scenario (same pattern as reservation-db/journey-db).
// Credentials, tokens and secret keys are never printed.
//
// Order in local.sh: with the HTTP suites, after
// formation-e2e-http and before the DB suites that install their
// own invitation secret digest (team-db onwards) and long before
// sprint1-journey-db, which replaces the digest and runs the
// global reservation worker and therefore stays last. This suite
// installs the Edge secret digest like the other HTTP suites and
// drains the invitation worker so no delivery intent leaks into
// later suites.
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
function restoreRateConfig() {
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

// Only the opt-in Simulator journey redirects user traffic. Service role
// and worker requests stay on the host. Credentials never enter test logs.
const devices = process.env.REEL_SPRINT3_SIMULATORS === '1'
  ? await import('./sprint3-simulator.mjs') : null;
async function rawRequest(path, token, body, method = 'POST',
  type = 'application/json', apiKey = anon) {
  if (devices && apiKey === anon && token !== admin) {
    const response = await devices.request({path, token, body, method, type, apiKey});
    if (response) return response;
  }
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

async function makeAccount(nickname, gender, age = 25) {
  const credentials = {email: 'synthetic-' + key() + '@example.invalid',
    password: key()};
  devices?.register(credentials.email);
  assert.ok((await rawRequest('/auth/v1/admin/users', admin,
    {...credentials, email_confirm: true}, 'POST', 'application/json',
    admin)).ok, 'auth admin create');
  const sessionResponse = await rawRequest(
    '/auth/v1/token?grant_type=password', null, credentials);
  assert.ok(sessionResponse.ok, 'password sign-in');
  const session = await sessionResponse.json();
  const account = {token: session.access_token,
    refresh: session.refresh_token, credentials,
    authId: session.user.id, nickname, gender, age};
  account.id = (await ok(await rpc(account, 'identity_ensure_account'),
    'ensure account')).accountId;
  devices?.identify(account.token, account.id);
  for (const policy of ['terms', 'privacy', 'location', 'disclosure']) {
    await ok(await rpc(account, 'policy_consent_record', {
      p_policy_id: policy, p_version: 'local-v1', p_granted: true,
      p_idempotency_key: key()}), 'consent');
  }
  await ok(await rpc(account, 'profile_save', {
    p_patch: {nickname, intro: 'synthetic sprint1 http profile',
      region: '마포구', interestIds: ['coffee', 'run', 'book'],
      age, gender},
    p_revision: 0, p_idempotency_key: key()}), 'profile save');
  const photoId = (await ok(await rpc(account, 'profile_photo_reserve',
    {p_idempotency_key: key()}), 'photo reserve')).photoId;
  account.photoId = photoId;
  assert.ok((await request(account,
    '/functions/v1/profile-photo?photoId=' + photoId,
    fixturePNG(), 'POST', 'image/png')).ok, 'photo upload via Edge');
  await ok(await rpc(account, 'profile_photo_commit',
    {p_photo_id: photoId, p_idempotency_key: key()}), 'photo commit');
  await ok(await rpc(account, 'registration_complete',
    {p_idempotency_key: key()}), 'registration complete');
  // Provider fixture: PASS identity + face verification results
  // (no real provider exists in the local stack).
  sql(`update reel_private.user_account
    set pass_status='verified', face_status='verified',
        verified_age=$2::integer, verified_gender=$3
    where id=$1::uuid`, [account.id, String(age), gender]);
  return account;
}

async function makeTeam(a, b, label) {
  const link = await ok(await edge(a,
    {action: 'create_link', idempotencyKey: key()}), 'create link');
  const accepted = await ok(await rpc(b, 'invite_respond', {
    p_invite_token: link.linkUrl.split('#invite_token=')[1],
    p_action: 'accept', p_idempotency_key: key()}), 'accept link');
  assert.equal(accepted.state, 'waiting');
  const chosen = await ok(await rpc(a, 'team_choose_teammate', {
    p_invite_batch_id: link.inviteBatchId,
    p_acceptance_id: accepted.acceptanceId,
    p_idempotency_key: key()}), 'choose teammate');
  const teamId = chosen.team.teamId;
  await ok(await rpc(a, 'team_profile_save', {
    p_team_id: teamId, p_name: label,
    p_intro: 'synthetic sprint1 http team',
    p_expected_revision: 0, p_idempotency_key: key()}),
    'team profile save');
  return teamId;
}

const day = 24 * 3600 * 1000;
const hour = 3600 * 1000;
const startsAt = new Date(Date.now() + 6 * day).toISOString();
const endsAt = new Date(Date.now() + 6 * day + 3 * hour).toISOString();

async function publishPlan(teamId, a, b, activityCodes) {
  const draft = await ok(await rpc(a, 'plan_create', {
    p_team_id: teamId, p_activity_codes: activityCodes,
    p_starts_at: startsAt, p_ends_at: endsAt,
    p_region_code: '마포구', p_anywhere: false,
    p_gender_condition: null, p_idempotency_key: key()}),
    'plan create');
  assert.equal(draft.publicationState, 'draft');
  const awaiting = await ok(await rpc(a, 'plan_publish', {
    p_plan_id: draft.planId, p_version_id: draft.version.versionId,
    p_idempotency_key: key()}), 'plan publish intent');
  // One-sided approval never publishes (Decision 1).
  assert.equal(awaiting.publicationState, 'awaiting_teammate_approval');
  const live = await ok(await rpc(b, 'plan_approve', {
    p_plan_id: draft.planId, p_version_id: draft.version.versionId,
    p_idempotency_key: key()}), 'plan approve');
  assert.equal(live.status, 'published');
  assert.equal(live.publicationState, 'published');
  return live;
}

const discoveryList = async (account, basisPlanId) =>
  ok(await rpc(account, 'discovery_list', {
    p_basis_plan_id: basisPlanId, p_cursor: null, p_limit: 50,
    p_filter: null}), 'discovery list');
const cardFor = (data, planId) =>
  data.cards.find(card => card.planId === planId);
const assertNoOpponentIds = (payload, opponents) => {
  const text = JSON.stringify(payload);
  for (const member of opponents) {
    assert.ok(!text.includes(member.id), 'opponent account id leaked');
  }
};
const photoBytes = (account, photoId, basisPlanId, opponentPlanId) =>
  request(account, '/functions/v1/profile-photo?photoId=' + photoId +
    '&basisPlanId=' + basisPlanId + '&opponentPlanId=' + opponentPlanId,
    undefined, 'GET');
async function assertPhotoRefused(account, photoId, basisPlanId,
    opponentPlanId, label) {
  const response = await photoBytes(
    account, photoId, basisPlanId, opponentPlanId);
  assert.equal(response.status, 404, label);
  const body = await response.json();
  assert.equal(body.error?.code, 'RESOURCE_NOT_FOUND', label);
}
const decide = async (account, applicationId, digest) =>
  ok(await rpc(account, 'application_consent_decide', {
    p_application_id: applicationId, p_decision: 'consent',
    p_terms_digest: digest, p_idempotency_key: key()}),
    'consent decide');
const getApp = async (account, applicationId) =>
  ok(await rpc(account, 'application_get',
    {p_application_id: applicationId}), 'application get');

async function main(extend) {
  const prefix = extend ? 'S2' + key().slice(0, 6) : 'Sprint1Http';
  await drainWorker();
  const A = await makeAccount(prefix + 'A', 'female');
  const B = await makeAccount(prefix + 'B', 'male');
  const C = await makeAccount(prefix + 'C', 'female');
  const D = await makeAccount(prefix + 'D', 'female');
  const homeTeamId = await makeTeam(A, B, 'http-home');
  const awayTeamId = await makeTeam(C, D, 'http-away');
  await drainWorker();
  const homePlan = await publishPlan(
    homeTeamId, A, B, ['coffee', 'walk']);
  const awayPlan = await publishPlan(
    awayTeamId, C, D, ['coffee', 'walk']);
  console.log('PASS sprint1-http accounts, teams, plan publish');

  // Discovery over HTTP: card, terms preview, no opponent ids.
  const homeView = await discoveryList(A, homePlan.planId);
  assert.equal(homeView.eligibility.eligible, true);
  const card = cardFor(homeView, awayPlan.planId);
  assert.ok(card, 'away plan discoverable from home');
  assert.equal(card.members.length, 2);
  assert.ok(card.members.every(member =>
    member.photos.some(photo => photo.photoKind === 'REAL')));
  assertNoOpponentIds(card, [C, D]);
  const awayCard = cardFor(
    await discoveryList(C, awayPlan.planId), homePlan.planId);
  assert.ok(awayCard, 'home plan discoverable from away');
  assert.equal(awayCard.termsPreview.termsDigest,
    card.termsPreview.termsDigest);
  const digest = card.termsPreview.termsDigest;

  // Photo bytes through the Edge discovery path.
  const ownerMember = card.members.find(
    member => member.nickname === C.nickname);
  assert.ok(ownerMember, 'photo owner on card');
  const photoId = ownerMember.photos[0].photoId;
  assert.equal(photoId, C.photoId);
  const issued = await photoBytes(A, photoId,
    homePlan.planId, awayPlan.planId);
  assert.equal(issued.status, 200, 'discovery photo bytes');
  assert.equal(issued.headers.get('x-photo-kind'), 'REAL');
  assert.match(issued.headers.get('content-type') ?? '',
    /^image\/png/);
  assert.ok(Buffer.from(await issued.arrayBuffer())
    .equals(fixturePNG()), 'photo bytes round-trip');
  console.log('PASS sprint1-http discovery and photo bytes');

  // Disclosure withdrawal revokes issuance and discovery at once
  // (Decision 9 clarified); re-disclosure re-evaluates.
  await ok(await rpc(C, 'candidate_photo_disclosure_set', {
    p_enabled: false, p_idempotency_key: key()}), 'disclosure off');
  await assertPhotoRefused(A, photoId, homePlan.planId,
    awayPlan.planId, 'photo refused after disclosure withdrawal');
  assert.ok(!cardFor(await discoveryList(A, homePlan.planId),
    awayPlan.planId), 'team excluded from discovery while OFF');
  await ok(await rpc(C, 'candidate_photo_disclosure_set', {
    p_enabled: true, p_idempotency_key: key()}), 'disclosure on');
  assert.equal((await photoBytes(A, photoId,
    homePlan.planId, awayPlan.planId)).status, 200,
    'photo issued again after re-disclosure');
  console.log('PASS sprint1-http disclosure withdrawal refusal');

  // Application with the card digest, then all-member consent.
  const app = await ok(await rpc(A, 'application_create', {
    p_my_plan_id: homePlan.planId,
    p_opponent_plan_id: awayPlan.planId,
    p_terms_digest: digest, p_idempotency_key: key()}),
    'application create');
  assert.equal(app.reservation, null);
  assert.equal(app.projectionStatus, 'consent_in_progress');
  assertNoOpponentIds(app, [C, D]);
  const opponentView = await getApp(C, app.applicationId);
  assert.equal(opponentView.opponentConsent, 'pending');
  assertNoOpponentIds(opponentView, [A, B]);
  if (extend) {
    const changed = await rpc(B, 'application_consent_decide', {
      p_application_id: app.applicationId, p_decision: 'consent',
      p_terms_digest: '0'.repeat(64), p_idempotency_key: key(),
    });
    assert.equal(changed.status, 409);
    const failure = await changed.json();
    assert.deepEqual(failure.error, {code: 'TERMS_CHANGED', message: 'TERMS_CHANGED'});
    assert.equal(failure.data, undefined);
  }
  await decide(B, app.applicationId, digest);
  await decide(C, app.applicationId, digest);
  const done = await decide(D, app.applicationId, digest);
  assert.equal(done.status, 'payment_pending');
  assert.equal(done.reservation.state, 'tentative');
  const acquired = Date.parse(done.reservation.acquiredAt);
  const deadline = Date.parse(done.reservation.paymentDeadline);
  assert.ok(Math.abs(deadline - acquired - hour) < 5000,
    'paymentDeadline = acquiredAt + 1h');
  console.log('PASS sprint1-http application consent payment_pending');

  if (extend) {
    await extend({A, B, C, D, appId: app.applicationId});
    await drainWorker();
    return;
  }

  // Second application from a second home plan waits in
  // consent_complete (participants overlap the tentative
  // reservation); the worker then expires the holder and promotes
  // the waiter in one run, driven through the real entry-point
  // script against PostgREST with the service-role key.
  const homePlan2 = await publishPlan(homeTeamId, A, B, ['meal']);
  const card2 = cardFor(await discoveryList(A, homePlan2.planId),
    awayPlan.planId);
  assert.ok(card2, 'away discoverable from second home plan');
  const digest2 = card2.termsPreview.termsDigest;
  const waiter = await ok(await rpc(A, 'application_create', {
    p_my_plan_id: homePlan2.planId,
    p_opponent_plan_id: awayPlan.planId,
    p_terms_digest: digest2, p_idempotency_key: key()}),
    'waiter application create');
  await decide(B, waiter.applicationId, digest2);
  await decide(C, waiter.applicationId, digest2);
  const waiterDone = await decide(D, waiter.applicationId, digest2);
  assert.equal(waiterDone.reservation, null);
  assert.equal(waiterDone.projectionStatus, 'consent_in_progress');
  // Clock fixture: the holder's payment deadline passes.
  sql(`update reel_private.application_reservation
    set payment_deadline=clock_timestamp()-interval '1 second'
    where application_id=$1::uuid and status='tentative'`,
    [app.applicationId]);
  const workerOutput = execFileSync('node',
    ['reservation-worker-run.mjs', '--once'], {
      encoding: 'utf8',
      env: {PATH: process.env.PATH, SUPABASE_URL: base,
        SUPABASE_SERVICE_ROLE_KEY: admin},
      stdio: ['ignore', 'pipe', 'pipe'], timeout: 30000,
    });
  const workerLog = JSON.parse(workerOutput.trim().split('\n').pop());
  assert.equal(workerLog.event, 'reservation_worker_run');
  // >= 1, not == 1: on a stack reused without reset, stale due
  // rows from an earlier run may expire in the same batch. The
  // application_get assertions below pin this suite's own rows.
  assert.ok(workerLog.expired >= 1, 'worker expired the holder');
  assert.ok(workerLog.acquired >= 1, 'worker promoted the waiter');
  assert.equal(workerLog.failed, 0);
  assert.equal((await getApp(A, app.applicationId)).status, 'ended');
  const promoted = await getApp(A, waiter.applicationId);
  assert.equal(promoted.status, 'payment_pending');
  assert.equal(promoted.reservation.state, 'tentative');
  assert.ok(Date.parse(promoted.reservation.paymentDeadline)
    > Date.now());
  console.log('PASS sprint1-http worker expiry and promotion');

  // Block refusal last (it invalidates the in-flight application):
  // photo issuance and discovery both close, result only.
  await ok(await rpc(A, 'application_safety_block', {
    p_application_id: waiter.applicationId, p_slot: 'a',
    p_idempotency_key: key()}), 'application safety block');
  assert.equal((await getApp(C, waiter.applicationId)).status,
    'ended');
  await assertPhotoRefused(A, photoId, homePlan.planId,
    awayPlan.planId, 'photo refused after block');
  assert.ok(!cardFor(await discoveryList(A, homePlan.planId),
    awayPlan.planId), 'blocked team no longer discoverable');
  console.log('PASS sprint1-http block photo refusal');

  await drainWorker();
}

export {admin, base, key, makeAccount, ok, rawRequest, request, rpc, sql};

export async function runJourney(extend) {
  try {
    await main(extend);
  } finally {
    try {
      restoreRateConfig();
    } catch {
      console.error('rate config restore failed');
      process.exitCode = 1;
    }
    await devices?.finish();
  }
}

if (import.meta.main) {
  await runJourney();
  console.log('Sprint 1 HTTP Auth/PostgREST/Edge PASS');
}
