// Sprint 1 S1-F backend integration journey (.017-.021): the full
// signup -> profile -> invite -> Team -> Plan -> Discovery ->
// Application -> all-member consent -> payment_pending tentative
// reservation journey over real RPCs, plus the failure journeys
// (gender hard filter, photo disclosure OFF, block cascade, Plan
// change re-consent, decline result-only, schedule-conflict wait,
// duplicate-request idempotency, reservation expiry promotion).
//
// Fixture boundary (direct SQL, synthetic only): auth provider rows
// (auth.users/sessions), the invitation secret digest ops config,
// the uploaded photo storage object, and provider-verified state
// (PASS/face/verified age/gender) after registration. Photo
// attestation goes through the service-role RPC the Edge relay
// uses. Every product step after that is a public RPC call as the
// authenticated actor. Clock movement for the expiry scenario uses
// the same deadline-fixture pattern as application-db/reservation-db.
// Runs after reservation-db in local.sh; the Plan window (+6 days)
// does not overlap earlier suites' fixtures (+3 days), so discovery
// assertions are isolated by plan id.
import assert from 'node:assert/strict';
import {randomUUID, randomBytes, createHash} from 'node:crypto';
import {execFileSync} from 'node:child_process';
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
const q = (statement, params = []) => {
  assert.ok(params.every(p => typeof p === 'string' &&
    /^[a-zA-Z0-9_+.#:/=-]+$/.test(p)), 'unsafe fixture parameter');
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
const uuid = value => {
  assert.match(value, /^[0-9a-f-]{36}$/);
  return `'${value}'::uuid`;
};
let passed = 0;
const check = (name, action) => {
  action();
  passed += 1;
  console.log('PASS journey: ' + name);
};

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
    .filter(line => line.startsWith('{')).pop()).data;
// Parameter-bound variant for invite token / secret arguments.
function callBound(account, expression, params) {
  const prefix = actorSql(account, '1').replace('select 1; commit;', '');
  const out = run(prefix + q(`select ${expression}`, params) + 'commit;\n');
  return JSON.parse(out.split('\n')
    .filter(line => line.startsWith('{')).pop()).data;
}
function errorSql(account, expression) {
  return actorSql(account, '1').replace('select 1; commit;',
    `create temp table _rpc_error(msg text) on commit drop;
     do $do$ declare v jsonb; begin
       v := ${expression};
       insert into _rpc_error values (v::text);
     exception when others then
       insert into _rpc_error values (sqlstate || ':' || sqlerrm);
     end $do$;
     select msg from _rpc_error; commit;`);
}
function callError(account, expression) {
  const message = run(errorSql(account, expression)).split('\n').pop();
  assert.ok(!message.startsWith('{'),
    'expected RPC error: ' + expression);
  return message;
}
// .022 AUD-S1-05 envelope errors (see application-db.mjs).
function callEnvelope(account, expression, code) {
  const message = run(errorSql(account, expression)).split('\n').pop();
  const result = JSON.parse(message);
  assert.equal(result.error?.code, code, message);
  return result.error;
}

// Ops fixture: invitation secret digest (the Edge secret itself is
// only ever passed as an RPC argument, like the client relay does).
const secretKey = randomBytes(32).toString('hex');
sql(`update reel_private.formation_invitation_config
     set secret_key_digest = decode($1, 'hex'),
         updated_at = clock_timestamp()
     where singleton`,
  [createHash('sha256').update(secretKey).digest('hex')]);

let userSeq = 0;
// Signup journey over RPCs. Direct SQL is limited to the auth
// provider rows, the uploaded storage object, and the
// provider-verified PASS/face/age/gender state.
function makeUser(gender, age = 25) {
  userSeq += 1;
  const account = {
    authId: randomUUID(), sessionId: randomUUID(),
    nickname: 'journey' + userSeq, gender, age,
  };
  sql(`insert into auth.users(id) values (${uuid(account.authId)});
       insert into auth.sessions(id, user_id)
         values (${uuid(account.sessionId)}, ${uuid(account.authId)})`);
  account.id = call(account, 'public.identity_ensure_account()').accountId;
  assert.match(account.id, /^[0-9a-f-]{36}$/);
  for (const policy of ['terms', 'privacy', 'location', 'disclosure']) {
    call(account, `public.policy_consent_record('${policy}', 'local-v1',
      true, ${uuid(randomUUID())})`);
  }
  call(account, `public.profile_save(jsonb_build_object(
      'nickname', '${account.nickname}', 'intro', 'synthetic journey',
      'region', '마포구',
      'interestIds', jsonb_build_array('coffee', 'run', 'book'),
      'age', ${age}, 'gender', '${gender}'),
    0, ${uuid(randomUUID())})`);
  const photoId = call(account,
    `public.profile_photo_reserve(${uuid(randomUUID())})`).photoId;
  const objectName = call(account,
    `public.profile_photo_access(${uuid(photoId)}, 'upload')`).objectName;
  // Uploaded bytes land in storage (Edge/HTTP in production).
  sql(`insert into storage.objects(id, bucket_id, name, version, metadata)
       values (${uuid(randomUUID())}, 'reel-profile-photos',
         '${objectName}', 'v1',
         '{"size": 128, "mimetype": "image/png"}'::jsonb)`);
  // Attestation is the service-role RPC the Edge relay calls.
  scalar(`begin; set local role service_role;
    select public.profile_photo_attest(${uuid(photoId)},
      '${objectName}', 128); commit`);
  call(account, `public.profile_photo_commit(${uuid(photoId)},
    ${uuid(randomUUID())})`);
  account.photoId = photoId;
  const capability = call(account,
    `public.registration_complete(${uuid(randomUUID())})`);
  assert.equal(capability.registrationComplete, true);
  // Provider fixture: PASS identity + face verification results.
  sql(`update reel_private.user_account
       set pass_status = 'verified', face_status = 'verified',
           verified_age = ${age}, verified_gender = '${gender}'
       where id = ${uuid(account.id)}`);
  return account;
}

// Invite -> accept -> choose teammate -> Team, all over RPCs.
function makeTeam(a, b, label) {
  const link = callBound(a, 'public.invite_link_create($1::uuid, $2)',
    [randomUUID(), secretKey]);
  const token = link.linkUrl.split('#invite_token=')[1];
  assert.ok(token, 'invite link carries fragment token');
  const preview = JSON.parse(run(
    `begin; set local role anon;
     select set_config('request.jwt.claim.role', 'anon', true);
     select set_config('request.jwt.claims',
       '{"role":"anon","is_anonymous":true}', true);
` + q('select public.invite_preview($1)', [token]) + 'commit;\n')
    .split('\n').filter(line => line.startsWith('{')).pop()).data;
  assert.ok(preview, 'invite preview');
  const accepted = callBound(b,
    'public.invite_respond($1, $2, $3::uuid)',
    [token, 'accept', randomUUID()]);
  assert.equal(accepted.state, 'waiting');
  const chosen = call(a, `public.team_choose_teammate(
    ${uuid(link.inviteBatchId)}, ${uuid(accepted.acceptanceId)},
    ${uuid(randomUUID())})`);
  const teamId = chosen.team.teamId;
  call(a, `public.team_profile_save(${uuid(teamId)},
    '${label.slice(0, 12)}',
    'synthetic journey team', 0, ${uuid(randomUUID())})`);
  for (const member of [a, b]) {
    const teams = call(member, 'public.my_teams()');
    assert.ok(teams.teams.some(team => team.teamId === teamId
      && team.stage === 'active'), 'active team listed for member');
  }
  return teamId;
}

const day = 24 * 3600 * 1000;
const hour = 3600 * 1000;
const iso = offsetMs => new Date(Date.now() + offsetMs).toISOString();
const starts = iso(6 * day);
const ends = iso(6 * day + 3 * hour);

function publishPlan(teamId, a, b, overrides = {}) {
  const o = {
    codes: `array['coffee','walk']`, starts, ends,
    region: `'마포구'`, anywhere: 'false', gender: 'null', ...overrides,
  };
  const draft = call(a, `public.plan_create(${uuid(teamId)}, ${o.codes},
    '${o.starts}'::timestamptz, '${o.ends}'::timestamptz,
    ${o.region}, ${o.anywhere}, ${o.gender}::jsonb,
    ${uuid(randomUUID())})`);
  assert.equal(draft.publicationState, 'draft');
  const awaiting = call(a, `public.plan_publish(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`);
  // One-sided approval never publishes (Decision 1).
  assert.equal(awaiting.publicationState, 'awaiting_teammate_approval');
  assert.notEqual(awaiting.status, 'published');
  const live = call(b, `public.plan_approve(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`);
  assert.equal(live.status, 'published');
  assert.equal(live.publicationState, 'published');
  return live;
}

function makeJourneyTeam(genderA, genderB, label, planOverrides = {}) {
  const a = makeUser(genderA);
  const b = makeUser(genderB);
  const teamId = makeTeam(a, b, label);
  const plan = publishPlan(teamId, a, b, planOverrides);
  return {a, b, teamId, plan};
}

const list = (account, basisPlanId) => call(account,
  `public.discovery_list(${uuid(basisPlanId)}, null, 50, null)`);
const cardFor = (data, planId) =>
  data.cards.find(card => card.planId === planId);
const decide = (account, applicationId, decision, digest, key) =>
  call(account, `public.application_consent_decide(
    ${uuid(applicationId)}, '${decision}', '${digest}',
    ${uuid(key || randomUUID())})`);
const getApp = (account, applicationId) =>
  call(account, `public.application_get(${uuid(applicationId)})`);
const internalStatus = applicationId => scalar(
  `select status from reel_private.application
   where id = ${uuid(applicationId)}`);
// Contract: no opponent account id anywhere in DTOs or notices,
// for either opponent member.
const assertNoOpponentIds = (payload, opponentTeam) => {
  const text = JSON.stringify(payload);
  for (const member of [opponentTeam.a, opponentTeam.b]) {
    assert.ok(!text.includes(member.id),
      'opponent account id leaked');
  }
};
const workerRun = () => JSON.parse(scalar(
  `begin; set local role service_role;
   select public.reservation_worker_run(500, 'journey-worker');
   commit`).split('\n').filter(line => line.startsWith('{')).pop()).data;

// Apply using the digest the discovery card previewed (Decision 2),
// then consent with the remaining three members.
function applyFromCard(home, away) {
  const card = cardFor(list(home.a, home.plan.planId), away.plan.planId);
  assert.ok(card, 'opponent card visible before applying');
  const digest = card.termsPreview.termsDigest;
  const app = call(home.a, `public.application_create(
    ${uuid(home.plan.planId)}, ${uuid(away.plan.planId)}, '${digest}',
    ${uuid(randomUUID())})`);
  return {app, digest, card};
}
function consentRest(home, away, applicationId, digest) {
  decide(home.b, applicationId, 'consent', digest);
  decide(away.a, applicationId, 'consent', digest);
  return decide(away.b, applicationId, 'consent', digest);
}

// --- Main journey: 4 users -> 2 teams -> tentative reservation ---
const home = makeJourneyTeam('female', 'male', 'j-home');
const away = makeJourneyTeam('female', 'female', 'j-away');
let mainApp; let mainDigest;

check('signup, profile, invite, team, plan publish journey', () => {
  for (const side of [home, away]) {
    const mine = call(side.a,
      `public.plan_list_mine(${uuid(side.teamId)})`).plans;
    assert.ok(mine.some(plan => plan.planId === side.plan.planId
      && plan.status === 'published'));
    const detail = call(side.b,
      `public.team_detail(${uuid(side.teamId)})`).team;
    assert.equal(detail.partnerProfileSummary.nickname,
      side.a.nickname);
  }
});

check('bidirectional discovery with terms preview and photo issue', () => {
  const homeView = list(home.a, home.plan.planId);
  assert.equal(homeView.eligibility.eligible, true);
  const card = cardFor(homeView, away.plan.planId);
  assert.ok(card, 'away plan discoverable from home');
  assert.equal(card.members.length, 2);
  assert.ok(card.members.every(member =>
    member.photos.some(photo => photo.photoKind === 'REAL')));
  assertNoOpponentIds(card, away);
  const awayCard = cardFor(list(away.a, away.plan.planId),
    home.plan.planId);
  assert.ok(awayCard, 'home plan discoverable from away');
  // Same derived terms from both directions.
  assert.equal(awayCard.termsPreview.termsDigest,
    card.termsPreview.termsDigest);
  mainDigest = card.termsPreview.termsDigest;
  // Photo issuance re-authorizes and hides the storage path.
  const photoId = card.members[0].photos[0].photoId;
  const issued = call(home.a, `public.discovery_photo_access(
    ${uuid(home.plan.planId)}, ${uuid(away.plan.planId)},
    ${uuid(photoId)})`);
  assert.equal(issued.photoKind, 'REAL');
  assertNoOpponentIds(issued, away);
  assert.ok(!('objectName' in issued));
});

check('application and all-member consent reach payment_pending', () => {
  mainApp = call(home.a, `public.application_create(
    ${uuid(home.plan.planId)}, ${uuid(away.plan.planId)},
    '${mainDigest}', ${uuid(randomUUID())})`);
  assert.equal(mainApp.reservation, null);
  assert.equal(mainApp.projectionStatus, 'consent_in_progress');
  // Opponent projection: aggregate only, no individual consent.
  const opponentView = getApp(away.a, mainApp.applicationId);
  assert.equal(opponentView.opponentConsent, 'pending');
  assertNoOpponentIds(opponentView, home);
  const done = consentRest(home, away, mainApp.applicationId,
    mainDigest);
  assert.equal(internalStatus(mainApp.applicationId),
    'payment_pending');
  assert.equal(done.status, 'payment_pending');
  assert.equal(done.reservation.state, 'tentative');
  const acquired = Date.parse(done.reservation.acquiredAt);
  const deadline = Date.parse(done.reservation.paymentDeadline);
  // Meeting is 6 days out: deadline is acquired + 1h (Decision 4).
  assert.ok(Math.abs(deadline - acquired - hour) < 5000);
  assert.equal(scalar(
    `select count(*) from reel_private.participant_reservation
     where application_id = ${uuid(mainApp.applicationId)}
       and status = 'tentative'`), '4');
  const inbox = call(home.a, 'public.formation_inbox_list(100)');
  assert.ok(JSON.stringify(inbox).includes('reservation.acquired'));
  assertNoOpponentIds(inbox, away);
});

// --- Failure journeys ---------------------------------------------
check('gender hard filter hides non-matching team both ways', () => {
  // Home-side team only accepts female+female opponents; the
  // female+male team must not see it, nor be seen by it.
  const strict = makeJourneyTeam('female', 'female', 'j-strict', {
    gender: `'{"allowedCompositions":[["female","female"]]}'`,
  });
  const mixed = makeJourneyTeam('female', 'male', 'j-mixed');
  assert.ok(!cardFor(list(mixed.a, mixed.plan.planId),
    strict.plan.planId), 'strict plan hidden from mixed team');
  assert.ok(!cardFor(list(strict.a, strict.plan.planId),
    mixed.plan.planId), 'mixed plan hidden from strict team');
  // Positive control: mixed discovery itself works.
  assert.ok(cardFor(list(mixed.a, mixed.plan.planId),
    away.plan.planId), 'mixed team sees a matching team');
  // The main away team (female+female) still satisfies it.
  assert.ok(cardFor(list(strict.a, strict.plan.planId),
    away.plan.planId), 'matching composition remains visible');
});

check('photo OFF revokes discovery/application, keeps application', () => {
  const h = makeJourneyTeam('female', 'male', 'j-photo-home');
  const w = makeJourneyTeam('female', 'female', 'j-photo-away');
  const {app, digest, card} = applyFromCard(h, w);
  const photoId = card.members[0].photos[0].photoId;
  assert.equal(call(h.a, `public.application_photo_access(
    ${uuid(app.applicationId)}, ${uuid(photoId)})`).photoKind, 'REAL');
  // Withdrawal through the real settings RPC (Decision 9 clarified).
  call(w.a, `public.candidate_photo_disclosure_set(false,
    ${uuid(randomUUID())})`);
  assert.match(callError(h.a, `public.application_photo_access(
    ${uuid(app.applicationId)}, ${uuid(photoId)})`), /PT404/);
  assert.match(callError(h.a, `public.discovery_photo_access(
    ${uuid(h.plan.planId)}, ${uuid(w.plan.planId)},
    ${uuid(photoId)})`), /PT404/);
  assert.ok(!cardFor(list(h.a, h.plan.planId), w.plan.planId),
    'team excluded from discovery while OFF');
  // In-flight application survives and consent may proceed; the
  // Formation (teammate) photo relation is untouched.
  assert.equal(internalStatus(app.applicationId), 'applied');
  assert.equal(call(w.b,
    `public.formation_photo_access(${uuid(w.a.photoId)})`).photoKind,
    'REAL');
  decide(w.a, app.applicationId, 'consent', digest);
  call(w.a, `public.candidate_photo_disclosure_set(true,
    ${uuid(randomUUID())})`);
  assert.equal(call(h.a, `public.application_photo_access(
    ${uuid(app.applicationId)}, ${uuid(photoId)})`).photoKind, 'REAL');
});

check('block invalidates the in-flight application', () => {
  const h = makeJourneyTeam('male', 'female', 'j-block-home');
  const w = makeJourneyTeam('female', 'female', 'j-block-away');
  const {app} = applyFromCard(h, w);
  call(h.a, `public.application_safety_block(
    ${uuid(app.applicationId)}, 'a', ${uuid(randomUUID())})`);
  assert.equal(internalStatus(app.applicationId), 'invalidated');
  const view = getApp(w.a, app.applicationId);
  assert.equal(view.status, 'ended');
  assert.equal(view.projectionStatus, 'ended');
  assert.ok(!cardFor(list(h.a, h.plan.planId), w.plan.planId),
    'blocked team no longer discoverable');
});

check('plan change requires re-consent on new terms', () => {
  const h = makeJourneyTeam('female', 'male', 'j-change-home');
  const w = makeJourneyTeam('female', 'female', 'j-change-away');
  const {app, digest} = applyFromCard(h, w);
  decide(h.b, app.applicationId, 'consent', digest);
  const current = call(h.a,
    `public.plan_get(${uuid(h.plan.planId)})`);
  call(h.a, `public.plan_update(${uuid(h.plan.planId)},
    ${current.revision}, array['coffee','walk'],
    '${iso(6 * day + hour)}'::timestamptz,
    '${iso(6 * day + 4 * hour)}'::timestamptz,
    '마포구', false, null::jsonb, ${uuid(randomUUID())})`);
  assert.equal(internalStatus(app.applicationId),
    'reconsent_required');
  const view = getApp(w.a, app.applicationId);
  assert.equal(view.status, 'reconsent_required');
  assert.notEqual(view.terms.termsDigest, digest);
  assert.equal(view.opponentConsent, 'pending');
  callEnvelope(h.a,
    `public.application_consent_decide(${uuid(app.applicationId)},
      'consent', '${digest}', ${uuid(randomUUID())})`,
    'TERMS_CHANGED');
  // Re-publish (both approvals) then full re-consent completes.
  const changed = call(h.a, `public.plan_get(${uuid(h.plan.planId)})`);
  call(h.a, `public.plan_publish(${uuid(h.plan.planId)},
    ${uuid(changed.version.versionId)}, ${uuid(randomUUID())})`);
  const live = call(h.b, `public.plan_approve(${uuid(h.plan.planId)},
    ${uuid(changed.version.versionId)}, ${uuid(randomUUID())})`);
  assert.equal(live.status, 'published');
  const next = view.terms.termsDigest;
  decide(h.a, app.applicationId, 'consent', next);
  const done = consentRest(h, w, app.applicationId, next);
  assert.equal(done.status, 'payment_pending');
  assert.equal(done.reservation.state, 'tentative');
});

check('decline exposes result only to the applicant team', () => {
  const h = makeJourneyTeam('female', 'male', 'j-decline-home');
  const w = makeJourneyTeam('female', 'female', 'j-decline-away');
  const {app, digest} = applyFromCard(h, w);
  decide(w.a, app.applicationId, 'decline', digest);
  assert.equal(internalStatus(app.applicationId), 'declined');
  const view = getApp(h.a, app.applicationId);
  assert.equal(view.status, 'ended');
  assert.equal(view.projectionStatus, 'ended');
  assertNoOpponentIds(view, w);
  const inbox = call(h.a, 'public.formation_inbox_list(100)');
  assert.ok(JSON.stringify(inbox).includes('application.decided'));
  assertNoOpponentIds(inbox, w);
});

check('duplicate requests are idempotent, key reuse conflicts', () => {
  const h = makeJourneyTeam('female', 'male', 'j-idem-home');
  const w = makeJourneyTeam('female', 'female', 'j-idem-away');
  const card = cardFor(list(h.a, h.plan.planId), w.plan.planId);
  const digest = card.termsPreview.termsDigest;
  const createKey = randomUUID();
  const first = call(h.a, `public.application_create(
    ${uuid(h.plan.planId)}, ${uuid(w.plan.planId)}, '${digest}',
    ${uuid(createKey)})`);
  const replay = call(h.a, `public.application_create(
    ${uuid(h.plan.planId)}, ${uuid(w.plan.planId)}, '${digest}',
    ${uuid(createKey)})`);
  assert.equal(replay.applicationId, first.applicationId);
  assert.equal(scalar(
    `select count(*) from reel_private.application
     where applicant_plan_id = ${uuid(h.plan.planId)}
       and target_plan_id = ${uuid(w.plan.planId)}`), '1');
  // Same key, different payload: conflict, no second application.
  const other = publishPlan(h.teamId, h.a, h.b, {
    codes: `array['meal']`,
  });
  assert.match(callError(h.a, `public.application_create(
    ${uuid(other.planId)}, ${uuid(w.plan.planId)}, '${digest}',
    ${uuid(createKey)})`), /IDEMPOTENCY_KEY_CONFLICT/);
  // Consent replay with the same key is a no-op success.
  const consentKey = randomUUID();
  decide(h.b, first.applicationId, 'consent', digest, consentKey);
  const consentReplay = decide(h.b, first.applicationId, 'consent',
    digest, consentKey);
  assert.equal(consentReplay.applicationId, first.applicationId);
  assert.equal(internalStatus(first.applicationId), 'consenting');
});

check('schedule conflict waits, expiry promotes the waiter', () => {
  const h = makeJourneyTeam('female', 'male', 'j-conflict-home');
  const w1 = makeJourneyTeam('female', 'female', 'j-conflict-1');
  const w2 = makeJourneyTeam('female', 'female', 'j-conflict-2');
  const first = applyFromCard(h, w1);
  const firstDone = consentRest(h, w1, first.app.applicationId,
    first.digest);
  assert.equal(firstDone.status, 'payment_pending');
  // Second plan for the same home team, same window: consent
  // completes but the tentative reservation cannot be acquired
  // while the first holds the participants' interval.
  const plan2 = publishPlan(h.teamId, h.a, h.b, {
    codes: `array['meal']`,
  });
  const card2 = cardFor(list(h.a, plan2.planId), w2.plan.planId);
  assert.ok(card2, 'second opponent discoverable from second plan');
  const second = call(h.a, `public.application_create(
    ${uuid(plan2.planId)}, ${uuid(w2.plan.planId)},
    '${card2.termsPreview.termsDigest}', ${uuid(randomUUID())})`);
  const secondDone = consentRest(h, w2, second.applicationId,
    card2.termsPreview.termsDigest);
  assert.equal(internalStatus(second.applicationId),
    'consent_complete');
  assert.equal(secondDone.reservation, null);
  // Conflict is indistinguishable from consent in progress.
  assert.equal(secondDone.projectionStatus, 'consent_in_progress');
  assert.equal(getApp(w2.a, second.applicationId).projectionStatus,
    'consent_in_progress');
  // Payment deadline passes (clock fixture): worker expires the
  // holder and promotes the FIFO waiter in the same run.
  sql(`update reel_private.application_reservation
       set payment_deadline = clock_timestamp() - interval '1 second'
       where application_id = ${uuid(first.app.applicationId)}
         and status = 'tentative'`);
  workerRun();
  assert.equal(internalStatus(first.app.applicationId), 'expired');
  assert.equal(getApp(h.a, first.app.applicationId).status, 'ended');
  assert.equal(internalStatus(second.applicationId),
    'payment_pending');
  const promoted = getApp(h.a, second.applicationId);
  assert.equal(promoted.reservation.state, 'tentative');
  assert.ok(Date.parse(promoted.reservation.paymentDeadline)
    > Date.now());
  assert.equal(scalar(
    `select count(*) from reel_private.participant_reservation
     where application_id = ${uuid(second.applicationId)}
       and status = 'tentative'`), '4');
});

console.log(`sprint1-journey-db: ${passed} checks passed`);
