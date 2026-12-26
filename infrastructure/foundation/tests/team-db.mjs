// Real isolated PostgreSQL R2-B team formation tests. Synthetic accounts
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
    'public.team_choose_teammate(uuid,uuid,uuid)',
    'public.my_teams()',
    'public.team_detail(uuid)',
    'public.team_leave(uuid,uuid)',
  ]) {
    assert.equal(bool(`select has_function_privilege(
      'authenticated','${fn}','EXECUTE')`), true, fn);
    assert.equal(bool(`select has_function_privilege(
      'anon','${fn}','EXECUTE')`), false, fn);
    assert.equal(bool(`select has_function_privilege(
      'service_role','${fn}','EXECUTE')`), false, fn);
  }
  const actor = makeAccount('GrantActor', {photo: true});
  attemptError(actor,
    'to_jsonb((select count(*) from reel_private.team))', '42501');
  attemptError(actor,
    `to_jsonb(reel_private.formation_active_team_count(${uuidLiteral(actor.id)}))`,
    '42501');
  attemptError(null, 'public.my_teams()', '42501');
});

let firstTeam;
await check('choose creates team atomically with team-stage disclosure', () => {
  const A = makeAccount('ChooseInviter', {
    photo: true, pass: 'verified', verifiedAge: 26, verifiedGender: 'male',
    declaredAge: 25, declaredGender: 'male', interests: ['coffee', 'run'],
  });
  const B = makeAccount('ChooseAccepter', {
    photo: true, candidateDisclosure: false,
    declaredAge: 24, declaredGender: 'female', interests: ['book'],
  });
  const w = waiting(A, B);
  // Waiting does not occupy a Team slot.
  assert.equal(registryCount(A), 0);
  const beforeA = myTeams(A);
  assert.equal(beforeA.activeCount, 0);
  assert.equal(beforeA.limit, 4);
  assert.equal(beforeA.waitingChoiceCount, 1);
  assert.equal(myTeams(B).waitingSelectionCount, 1);

  const chosen = choose(A, w.batch, w.acceptance);
  firstTeam = {A, B, ...w, teamId: chosen.team.teamId};
  assert.equal(chosen.myActiveTeamCount, 1);
  assert.equal(chosen.team.state, 'active');
  assert.equal(chosen.team.revision, 1);
  assert.equal(chosen.team.sourceBatchId, w.batch);
  assert.equal(chosen.team.sourceAcceptanceId, w.acceptance);
  assert.equal(chosen.team.teamProfile, null);
  assert.equal(chosen.team.members.length, 2);
  assert.equal(chosen.team.members[0].role, 'inviter');
  assert.equal(chosen.team.members[0].isMe, true);
  assert.equal(chosen.team.members[1].role, 'accepter');
  assert.equal(chosen.team.members[1].isMe, false);
  // Partner summary: candidate disclosure OFF does not gate Team photo;
  // declared age/gender are hidden, intro/region/interests disclosed.
  const partner = chosen.team.partnerProfileSummary;
  assert.equal(partner.nickname, B.nickname);
  assert.equal(partner.photoRef, B.photoId);
  assert.equal('age' in partner, false);
  assert.equal('gender' in partner, false);
  assert.equal(partner.intro, 'synthetic intro');
  assert.equal(partner.region, 'Mapo');
  assert.deepEqual(partner.interestIds, ['book']);

  assert.equal(acceptanceRow(w.acceptance).state, 'selected');
  assert.equal(acceptanceRow(w.acceptance).teamId, chosen.team.teamId);
  assert.equal(pairRegistry(A, B), 1);
  // The batch row is not auto-closed by selection. (The R2-A batch
  // projection derives 'closed' when no open invitation or waiting
  // acceptance remains; that derived label is R2-A semantics.)
  assert.equal(scalar(
    `select state from reel_private.invite_batch where id=$1::uuid`,
    [w.batch]), 'open');
  assert.equal(outboxCount(
    'formation.invitation.selected', w.acceptance, B), 1);
  assert.ok(inbox(B).some(event =>
    event.eventType === 'formation.invitation.selected' &&
    event.destinationId === w.batch));

  const detailB = detail(B, chosen.team.teamId).team;
  assert.equal(detailB.partnerProfileSummary.nickname, A.nickname);
  assert.equal(detailB.partnerProfileSummary.photoRef, A.photoId);
  assert.equal(detailB.partnerProfileSummary.age, 26);
  assert.equal(detailB.partnerProfileSummary.gender, 'male');
  assert.deepEqual(detailB.partnerProfileSummary.interestIds, ['coffee', 'run']);
  assert.equal(detailB.members[0].isMe, false);
  assert.equal(detailB.members[1].isMe, true);

  const listA = myTeams(A);
  assert.equal(listA.activeCount, 1);
  assert.equal(listA.waitingChoiceCount, 0);
  assert.equal(listA.teams.length, 1);
  assert.equal(listA.teams[0].teamId, chosen.team.teamId);
  assert.equal(listA.teams[0].stage, 'active');
  assert.equal(listA.teams[0].partnerUserRef, B.id);
  assert.equal(listA.teams[0].partnerSummary.nickname, B.nickname);
  assert.equal(myTeams(B).activeCount, 1);
  assert.equal(photoAccess(A, B.photoId).ok, true);
  assert.equal(photoAccess(B, A.photoId).ok, true);
});

await check('same batch forms multiple teams sequentially, batch stays open', () => {
  const A = makeAccount('BatchInviter', {photo: true});
  const B = makeAccount('BatchFirst', {photo: true, phone: nextPhone()});
  const C = makeAccount('BatchSecond', {photo: true, phone: nextPhone()});
  const sent = sendPhones(A, [B.phone, C.phone]);
  const acceptedB = rpc(B, 'select public.invite_respond_member($1::uuid,$2,$3::uuid)',
    [sent.results[0].invitationId, 'accept', key()]);
  const acceptedC = rpc(C, 'select public.invite_respond_member($1::uuid,$2,$3::uuid)',
    [sent.results[1].invitationId, 'accept', key()]);
  const first = choose(A, sent.inviteBatchId, acceptedB.acceptanceId);
  assert.equal(batches(A, sent.inviteBatchId)[0].state, 'open');
  const second = choose(A, sent.inviteBatchId, acceptedC.acceptanceId);
  assert.notEqual(first.team.teamId, second.team.teamId);
  assert.equal(second.myActiveTeamCount, 2);
  assert.equal(scalar(
    `select state from reel_private.invite_batch where id=$1::uuid`,
    [sent.inviteBatchId]), 'open');
  const list = myTeams(A);
  assert.equal(list.teams.length, 2);
  assert.deepEqual(
    list.teams.map(t => t.teamId).sort(),
    [first.team.teamId, second.team.teamId].sort());
  assert.ok(list.teams[0].createdAt >= list.teams[1].createdAt);
});

await check('leave disbands, returns slots, revokes disclosure, notifies once', () => {
  const {A, B, teamId} = firstTeam;
  const leaveKey = key();
  const left = leave(B, teamId, leaveKey);
  assert.equal(left.team.teamId, teamId);
  assert.equal(left.team.state, 'disbanded');
  assert.ok(left.team.disbandedAt);
  assert.equal('members' in left.team, false);
  assert.equal(left.myActiveTeamCount, 0);
  assert.deepEqual(left.preserved, {groupIds: [], appointmentIds: []});
  assert.equal(teamRow(teamId).state, 'disbanded');
  assert.equal(teamRow(teamId).disbandReason, 'member_leave');
  assert.equal(teamRow(teamId).disbandedBy, B.id);
  assert.equal(teamRow(teamId).revision, 2);
  assert.equal(pairRegistry(A, B), 0);
  assert.equal(myTeams(A).activeCount, 0);
  assert.equal(myTeams(A).teams.length, 0);
  detailError(A, teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  detailError(B, teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  assert.equal(photoAccess(A, B.photoId).sqlstate, 'PT404');
  assert.equal(photoAccess(B, A.photoId).sqlstate, 'PT404');
  assert.equal(outboxCount('formation.team.disbanded', teamId, A), 1);
  assert.equal(outboxCount('formation.team.disbanded', teamId, B), 0);
  const notice = inbox(A).find(event =>
    event.eventType === 'formation.team.disbanded' &&
    event.destinationKind === 'team' && event.destinationId === teamId);
  assert.ok(notice, 'partner disband inbox notice');
  assert.equal(rpc(A, 'select public.formation_inbox_mark_read($1::uuid)',
    [notice.eventId]).read, true);
  // Replay and repeat leave are idempotent successes without new notices.
  assert.equal(leave(B, teamId, leaveKey).team.state, 'disbanded');
  assert.equal(leave(A, teamId).team.state, 'disbanded');
  assert.equal(outboxCount('formation.team.disbanded', teamId, A), 1);
  assert.equal(outboxCount('formation.team.disbanded', teamId, B), 0);
  assert.equal(teamRow(teamId).revision, 2);
});

await check('re-formation after disband requires a new acceptance', () => {
  const {A, B, teamId} = firstTeam;
  const w = waiting(A, B);
  const chosen = choose(A, w.batch, w.acceptance);
  assert.notEqual(chosen.team.teamId, teamId);
  assert.equal(chosen.team.state, 'active');
  assert.equal(pairRegistry(A, B), 1);
  assert.equal(teamRow(teamId).state, 'disbanded');
  leave(A, chosen.team.teamId);
  assert.equal(pairRegistry(A, B), 0);
});

await check('duplicate canonical pair rejected, reverse acceptance preserved', () => {
  const A = makeAccount('DupA', {photo: true});
  const B = makeAccount('DupB', {photo: true});
  const forward = waiting(A, B);
  const reverse = waiting(B, A);
  const team = choose(A, forward.batch, forward.acceptance).team;
  chooseError(B, reverse.batch, reverse.acceptance, 'PT409', 'DUPLICATE_TEAM');
  assert.equal(acceptanceRow(reverse.acceptance).state, 'waiting');
  assert.equal(teamCountForAcceptance(reverse.acceptance), 0);
  leave(A, team.teamId);
  const reformed = choose(B, reverse.batch, reverse.acceptance).team;
  assert.equal(reformed.state, 'active');
  assert.equal(reformed.members[0].userRef, B.id);
  leave(B, reformed.teamId);
});

await check('own and partner four-team limits preserve the acceptance', () => {
  const A = makeAccount('LimitOwn', {photo: true});
  const teams = fillTeams(A, 4, 'LimitOwnPartner');
  assert.equal(myTeams(A).activeCount, 4);
  const fifth = makeAccount('LimitOwnFifth', {photo: true});
  const w = waiting(A, fifth);
  chooseError(A, w.batch, w.acceptance, 'PT409', 'TEAM_LIMIT_REACHED');
  assert.equal(acceptanceRow(w.acceptance).state, 'waiting');
  assert.equal(teamCountForAcceptance(w.acceptance), 0);
  leave(A, teams[0].teamId);
  assert.equal(choose(A, w.batch, w.acceptance).myActiveTeamCount, 4);

  const X = makeAccount('LimitPartner', {photo: true});
  const xTeams = fillTeams(X, 4, 'LimitPartnerPartner');
  const I = makeAccount('LimitInviter', {photo: true});
  const wx = waiting(I, X);
  // Partner limit is generic and does not expose the partner's state.
  chooseError(I, wx.batch, wx.acceptance, 'PT409', 'INVALID_STATE');
  assert.equal(acceptanceRow(wx.acceptance).state, 'waiting');
  assert.equal(teamCountForAcceptance(wx.acceptance), 0);
  leave(X, xTeams[0].teamId);
  assert.equal(choose(I, wx.batch, wx.acceptance).team.state, 'active');
});

await check('terminal, expired and closed-batch acceptances cannot be chosen', () => {
  const A = makeAccount('TerminalInviter', {photo: true});
  const B = makeAccount('TerminalAccepter', {photo: true});

  const withdrawn = waiting(A, B);
  rpc(B, 'select public.invite_withdraw($1::uuid,$2::uuid)',
    [withdrawn.acceptance, key()]);
  chooseError(A, withdrawn.batch, withdrawn.acceptance,
    'PT409', 'INVALID_STATE');

  const declineLink = createLink(A);
  respond(B, tokenFromLink(declineLink.linkUrl), 'decline');
  const declinedAcceptance = scalar(
    `select acceptance_id from reel_private.invitation where id=$1::uuid`,
    [declineLink.invitationId]);
  chooseError(A, declineLink.inviteBatchId, declinedAcceptance,
    'PT409', 'INVALID_STATE');

  const expired = waiting(A, B);
  sql(`update reel_private.invite_acceptance
    set wait_expires_at=clock_timestamp()-interval '1 second'
    where id=$1::uuid`, [expired.acceptance]);
  chooseError(A, expired.batch, expired.acceptance, 'PT409', 'INVALID_STATE');
  assert.equal(acceptanceRow(expired.acceptance).state, 'waiting');
  assert.equal(waitStatus(B, expired.batch).state, 'expired');
  chooseError(A, expired.batch, expired.acceptance, 'PT409', 'INVALID_STATE');
  assert.equal(teamCountForAcceptance(expired.acceptance), 0);

  // Batch closed under a still-waiting acceptance (fixture state): the
  // batch gate rejects and preserves the acceptance.
  const closed = waiting(A, B);
  sql(`update reel_private.invite_batch
    set state='closed', closed_at=clock_timestamp(),
        close_reason='manual_close'
    where id=$1::uuid`, [closed.batch]);
  chooseError(A, closed.batch, closed.acceptance, 'PT409', 'INVALID_STATE');
  assert.equal(acceptanceRow(closed.acceptance).state, 'waiting');
  sql(`update reel_private.invite_batch
    set state='open', closed_at=null, close_reason=null
    where id=$1::uuid`, [closed.batch]);
  const team = choose(A, closed.batch, closed.acceptance).team;
  // A second selection of the same acceptance is ALREADY_SELECTED.
  chooseError(A, closed.batch, closed.acceptance,
    'PT409', 'ALREADY_SELECTED');
  leave(A, team.teamId);

  const closeEnded = waiting(A, B);
  manage(A, 'close_unselected', closeEnded.batch);
  assert.equal(acceptanceRow(closeEnded.acceptance).state, 'not_selected');
  chooseError(A, closeEnded.batch, closeEnded.acceptance,
    'PT409', 'INVALID_STATE');
});

await check('nonmembers and the accepter cannot choose, view or leave', () => {
  const A = makeAccount('AuthInviter', {photo: true});
  const B = makeAccount('AuthAccepter', {photo: true});
  const C = makeAccount('AuthOther', {photo: true});
  const w = waiting(A, B);
  chooseError(B, w.batch, w.acceptance, 'PT404', 'RESOURCE_NOT_FOUND');
  chooseError(C, w.batch, w.acceptance, 'PT404', 'RESOURCE_NOT_FOUND');
  chooseError(A, id(), w.acceptance, 'PT404', 'RESOURCE_NOT_FOUND');
  chooseError(A, w.batch, id(), 'PT404', 'RESOURCE_NOT_FOUND');
  attemptError(A,
    `public.team_choose_teammate(null,${uuidLiteral(w.acceptance)},` +
    `${uuidLiteral(key())})`, 'PT422', 'VALIDATION_FAILED');
  attemptError(A, 'public.team_detail(null)', 'PT422', 'VALIDATION_FAILED');
  attemptError(A,
    `public.team_leave(${uuidLiteral(id())},null)`,
    'PT422', 'VALIDATION_FAILED');
  assert.equal(acceptanceRow(w.acceptance).state, 'waiting');

  const team = choose(A, w.batch, w.acceptance).team;
  detailError(C, team.teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  leaveError(C, team.teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  detailError(C, id(), 'PT404', 'RESOURCE_NOT_FOUND');
  assert.equal(teamRow(team.teamId).state, 'active');
  leave(A, team.teamId);
});

await check('restricted, underage, deletion-pending and incomplete accounts', () => {
  const A = makeAccount('CapInviter', {photo: true});
  const B = makeAccount('CapAccepter', {photo: true});
  const w = waiting(A, B);
  for (const state of ['restricted', 'underage', 'deletion_pending']) {
    setAccountState(A, state);
    chooseError(A, w.batch, w.acceptance, 'PT403', 'ACCOUNT_RESTRICTED');
    assert.equal(acceptanceRow(w.acceptance).state, 'waiting');
    setAccountState(A, 'normal');
  }
  // Partner restriction is a generic FORBIDDEN and preserves the wait.
  setAccountState(B, 'restricted');
  chooseError(A, w.batch, w.acceptance, 'PT403', 'FORBIDDEN');
  assert.equal(acceptanceRow(w.acceptance).state, 'waiting');
  setAccountState(B, 'normal');
  const chooseKey = key();
  const team = choose(A, w.batch, w.acceptance, chooseKey).team;
  // Replay while the partner is restricted returns no profile.
  setAccountState(B, 'restricted');
  const replay = choose(A, w.batch, w.acceptance, chooseKey);
  assert.equal(replay.team.teamId, team.teamId);
  assert.equal(replay.team.state, 'active');
  assert.equal('members' in replay.team, false);
  assert.equal('partnerProfileSummary' in replay.team, false);
  // General Formation reads stay denied for a restricted member, but
  // the R2-E Q6 safety exception lets them leave their existing Team.
  attemptError(B, 'public.my_teams()', 'PT403', 'ACCOUNT_RESTRICTED');
  detailError(B, team.teamId, 'PT403', 'ACCOUNT_RESTRICTED');
  assert.equal(leave(B, team.teamId).team.state, 'disbanded');
  assert.equal(pairRegistry(A, B), 0);
  setAccountState(B, 'normal');

  // Registration-incomplete accounts cannot reach a waiting acceptance
  // through the public flow; the reachable Team gate is my_teams.
  const P = makeAccount('CapPending', {photo: true, registration: false});
  attemptError(P, 'public.my_teams()', 'PT403', 'REGISTRATION_INCOMPLETE');
});

await check('block fixture boundary for choose, detail, photo and replay', () => {
  const A = makeAccount('BlockInviter', {photo: true});
  const B = makeAccount('BlockAccepter', {photo: true});
  const w = waiting(A, B);
  sql(`insert into reel_private.formation_block(blocker,blocked)
    values ('${B.id}','${A.id}')`);
  // Generic error: the block is not confirmed to the counterparty.
  chooseError(A, w.batch, w.acceptance, 'PT409', 'INVALID_STATE');
  assert.equal(acceptanceRow(w.acceptance).state, 'waiting');
  sql(`delete from reel_private.formation_block
    where blocker='${B.id}' and blocked='${A.id}'`);
  const chooseKey = key();
  const team = choose(A, w.batch, w.acceptance, chooseKey).team;

  sql(`insert into reel_private.formation_block(blocker,blocked)
    values ('${A.id}','${B.id}')`);
  detailError(A, team.teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  detailError(B, team.teamId, 'PT404', 'RESOURCE_NOT_FOUND');
  assert.equal(photoAccess(A, B.photoId).sqlstate, 'PT404');
  const list = myTeams(A);
  assert.equal(list.teams[0].partnerSummary.nickname, null);
  assert.equal(list.teams[0].partnerSummary.photoRef, null);
  const replay = choose(A, w.batch, w.acceptance, chooseKey);
  assert.equal(replay.team.state, 'active');
  assert.equal('members' in replay.team, false);
  sql(`delete from reel_private.formation_block
    where blocker='${A.id}' and blocked='${B.id}'`);
  assert.equal(detail(A, team.teamId).team.state, 'active');
  leave(A, team.teamId);
});

await check('receipt replay, idempotency conflicts and post-disband replay', () => {
  const A = makeAccount('ReceiptInviter', {photo: true});
  const B = makeAccount('ReceiptAccepter', {photo: true});
  const C = makeAccount('ReceiptSecond', {photo: true});
  const w = waiting(A, B);
  const chooseKey = key();
  const team = choose(A, w.batch, w.acceptance, chooseKey).team;
  const replay = choose(A, w.batch, w.acceptance, chooseKey);
  assert.equal(replay.team.teamId, team.teamId);
  assert.equal(replay.team.partnerProfileSummary.nickname, B.nickname);
  assert.equal(teamCountForAcceptance(w.acceptance), 1);
  assert.equal(outboxCount(
    'formation.invitation.selected', w.acceptance, B), 1);
  const envelope = scalar(`select envelope::text from reel_private.receipt
    where principal_id=$1::uuid and action='team_choose_teammate'
      and idempotency_key=$2::uuid`, [A.id, chooseKey]);
  assert.ok(!envelope.includes(B.nickname));
  assert.ok(!envelope.includes('photoRef'));

  const w2 = waiting(A, C);
  chooseError(A, w2.batch, w2.acceptance,
    'PT422', 'IDEMPOTENCY_KEY_CONFLICT', chooseKey);
  assert.equal(acceptanceRow(w2.acceptance).state, 'waiting');

  const leaveKey = key();
  leave(A, team.teamId, leaveKey);
  const afterDisband = choose(A, w.batch, w.acceptance, chooseKey);
  assert.equal(afterDisband.team.state, 'disbanded');
  assert.equal('members' in afterDisband.team, false);
  assert.equal(leave(A, team.teamId, leaveKey).team.state, 'disbanded');

  const team2 = choose(A, w2.batch, w2.acceptance).team;
  leaveError(A, team2.teamId, 'PT422', 'IDEMPOTENCY_KEY_CONFLICT', leaveKey);
  assert.equal(teamRow(team2.teamId).state, 'active');
  leave(A, team2.teamId);
});

await check('forced failure rollback and registry drift trigger', () => {
  const A = makeAccount('RollbackInviter', {photo: true});
  const B = makeAccount('RollbackAccepter', {photo: true});
  const C = makeAccount('RollbackOther', {photo: true});
  const w = waiting(A, B);
  const teamId = id();
  // Team insert + consume with the wrong accepter fails inside the
  // transaction; neither the Team nor a registry row may survive.
  expectSqlState(() => sql(`begin;
    select reel_private.formation_advisory_inviter('${A.id}');
    select reel_private.formation_lock_guards(
      array['${A.id}'::uuid,'${B.id}'::uuid], true);
    select 1 from reel_private.invite_batch
      where id='${w.batch}' for update;
    insert into reel_private.team(
      id,inviter,accepter,account_low,account_high,
      source_batch_id,source_acceptance_id)
    values ('${teamId}','${A.id}','${B.id}',
      least('${A.id}'::uuid,'${B.id}'::uuid),
      greatest('${A.id}'::uuid,'${B.id}'::uuid),
      '${w.batch}','${w.acceptance}');
    select reel_private.formation_acceptance_consume_selection(
      '${w.batch}','${w.acceptance}','${A.id}','${C.id}','${teamId}');
    commit;`), 'PT404');
  assert.equal(teamRow(teamId), null);
  assert.equal(pairRegistry(A, B), 0);
  assert.equal(acceptanceRow(w.acceptance).state, 'waiting');

  // Active Team without a registry row cannot commit.
  expectSqlState(() => sql(`begin;
    insert into reel_private.team(
      id,inviter,accepter,account_low,account_high,
      source_batch_id,source_acceptance_id)
    values ('${teamId}','${A.id}','${B.id}',
      least('${A.id}'::uuid,'${B.id}'::uuid),
      greatest('${A.id}'::uuid,'${B.id}'::uuid),
      '${w.batch}','${w.acceptance}');
    commit;`), '23514');
  assert.equal(teamRow(teamId), null);

  // Team attached to another pair's acceptance violates the composite FK.
  expectSqlState(() => sql(`insert into reel_private.team(
      inviter,accepter,account_low,account_high,
      source_batch_id,source_acceptance_id)
    values ('${A.id}','${C.id}',
      least('${A.id}'::uuid,'${C.id}'::uuid),
      greatest('${A.id}'::uuid,'${C.id}'::uuid),
      '${w.batch}','${w.acceptance}')`), '23503');

  const team = choose(A, w.batch, w.acceptance).team;
  // Disbanding without deleting the registry row cannot commit.
  expectSqlState(() => sql(`begin;
    update reel_private.team
    set state='disbanded', disbanded_at=clock_timestamp(),
        disbanded_by='${A.id}', disband_reason='member_leave',
        revision=revision+1
    where id='${team.teamId}';
    commit;`), '23514');
  assert.equal(teamRow(team.teamId).state, 'active');
  assert.equal(pairRegistry(A, B), 1);

  // Deleting only the registry row, or only the Team row, cannot commit.
  expectSqlState(() => sql(`begin;
    delete from reel_private.formation_active_team_pair
    where team_id='${team.teamId}';
    commit;`), '23514');
  assert.equal(pairRegistry(A, B), 1);
  expectSqlState(() => sql(`begin;
    delete from reel_private.team where id='${team.teamId}';
    commit;`), '23503');
  assert.equal(teamRow(team.teamId).state, 'active');
  assert.equal(pairRegistry(A, B), 1);

  // R2-D internal primitive: block_cascade dissolution under caller-held
  // sorted guards; a second call is a no-op without duplicate notice.
  const dissolved = json(`begin;
    select reel_private.formation_lock_guards(
      array['${A.id}'::uuid,'${B.id}'::uuid], true);
    select reel_private.formation_team_dissolve_internal(
      '${team.teamId}','${A.id}','block_cascade');
    commit;`);
  assert.equal(dissolved.alreadyDisbanded, false);
  assert.equal(dissolved.team.state, 'disbanded');
  assert.equal(teamRow(team.teamId).disbandReason, 'block_cascade');
  assert.equal(pairRegistry(A, B), 0);
  assert.equal(outboxCount('formation.team.disbanded', team.teamId, B), 1);
  const again = json(`begin;
    select reel_private.formation_lock_guards(
      array['${A.id}'::uuid,'${B.id}'::uuid], true);
    select reel_private.formation_team_dissolve_internal(
      '${team.teamId}','${B.id}','block_cascade');
    commit;`);
  assert.equal(again.alreadyDisbanded, true);
  assert.equal(outboxCount('formation.team.disbanded', team.teamId, B), 1);
  assert.equal(outboxCount('formation.team.disbanded', team.teamId, A), 0);
});

await check('phantom team references and acceptance drift cannot commit', () => {
  const A = makeAccount('PhantomInviter', {photo: true});
  const B = makeAccount('PhantomAccepter', {photo: true});
  const C = makeAccount('PhantomOther', {photo: true});
  const phantom = id();
  // Registry row naming a nonexistent Team (the pre-.010 synthetic
  // fixture shape) violates the team FK.
  expectSqlState(() => sql(`insert into
      reel_private.formation_active_team_pair(account_low,account_high,team_id)
    values (least('${A.id}'::uuid,'${B.id}'::uuid),
      greatest('${A.id}'::uuid,'${B.id}'::uuid),'${phantom}')`), '23503');
  assert.equal(pairRegistry(A, B), 0);

  const w = waiting(A, B);
  // Consume without creating the Team row first cannot commit a phantom
  // registry row or a dangling selected acceptance.
  expectSqlState(() => sql(`begin;
    select reel_private.formation_advisory_inviter('${A.id}');
    select reel_private.formation_lock_guards(
      array['${A.id}'::uuid,'${B.id}'::uuid], true);
    select 1 from reel_private.invite_batch
      where id='${w.batch}' for update;
    select reel_private.formation_acceptance_consume_selection(
      '${w.batch}','${w.acceptance}','${A.id}','${B.id}','${phantom}');
    commit;`), '23503');
  assert.equal(acceptanceRow(w.acceptance).state, 'waiting');
  assert.equal(pairRegistry(A, B), 0);
  assert.equal(teamCountForAcceptance(w.acceptance), 0);

  // Team + registry without consuming the acceptance is acceptance drift.
  const unselectedTeamId = id();
  expectSqlState(() => sql(`begin;
    insert into reel_private.team(
      id,inviter,accepter,account_low,account_high,
      source_batch_id,source_acceptance_id)
    values ('${unselectedTeamId}','${A.id}','${B.id}',
      least('${A.id}'::uuid,'${B.id}'::uuid),
      greatest('${A.id}'::uuid,'${B.id}'::uuid),
      '${w.batch}','${w.acceptance}');
    insert into reel_private.formation_active_team_pair(
      account_low,account_high,team_id)
    values (least('${A.id}'::uuid,'${B.id}'::uuid),
      greatest('${A.id}'::uuid,'${B.id}'::uuid),'${unselectedTeamId}');
    commit;`), '23514');
  assert.equal(teamRow(unselectedTeamId), null);
  assert.equal(acceptanceRow(w.acceptance).state, 'waiting');
  assert.equal(pairRegistry(A, B), 0);

  const team = choose(A, w.batch, w.acceptance).team;
  const w2 = waiting(A, C);
  const team2 = choose(A, w2.batch, w2.acceptance).team;
  // Repointing the selected acceptance at a phantom or at another Team,
  // or unselecting it while its Team exists, cannot commit.
  expectSqlState(() => sql(`update reel_private.invite_acceptance
    set selected_team_id='${phantom}' where id='${w.acceptance}'`), '23503');
  expectSqlState(() => sql(`begin;
    update reel_private.invite_acceptance
    set selected_team_id='${team2.teamId}' where id='${w.acceptance}';
    commit;`), '23514');
  expectSqlState(() => sql(`begin;
    update reel_private.invite_acceptance
    set state='waiting', selected_team_id=null where id='${w.acceptance}';
    commit;`), '23514');
  // A waiting acceptance may not carry another Team's id either.
  const w3 = waiting(B, C);
  expectSqlState(() => sql(`begin;
    update reel_private.invite_acceptance
    set selected_team_id='${team.teamId}' where id='${w3.acceptance}';
    commit;`), '23514');
  assert.equal(acceptanceRow(w.acceptance).state, 'selected');
  assert.equal(acceptanceRow(w.acceptance).teamId, team.teamId);
  assert.equal(acceptanceRow(w3.acceptance).state, 'waiting');
  assert.equal(pairRegistry(A, B), 1);
  leave(A, team.teamId);
  leave(A, team2.teamId);
});

await check('concurrent same acceptance: same key replays, other key loses', async () => {
  const A = makeAccount('RaceSameInviter', {photo: true});
  const B = makeAccount('RaceSameAccepter', {photo: true});
  const w = waiting(A, B);
  const sharedKey = key();
  const first = await actorSession('reel-team-same-first', A);
  const second = await actorSession('reel-team-same-second', A);
  try {
    const firstResult = JSON.parse(await first.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w.batch, w.acceptance, sharedKey]));
    const secondPromise = second.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w.batch, w.acceptance, sharedKey]);
    await blocked('reel-team-same-second');
    await first.send('commit');
    const secondResult = JSON.parse(await secondPromise);
    assert.equal(secondResult.data.team.teamId, firstResult.data.team.teamId);
    await second.send('commit');
    assert.equal(teamCountForAcceptance(w.acceptance), 1);
    assert.equal(outboxCount(
      'formation.invitation.selected', w.acceptance, B), 1);
    leave(A, firstResult.data.team.teamId);
  } finally {
    await first.close(); await second.close();
  }

  const w2 = waiting(A, B);
  const loserKey = key();
  const third = await actorSession('reel-team-diff-first', A);
  const fourth = await actorSession('reel-team-diff-second', A);
  try {
    const firstResult = JSON.parse(await third.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w2.batch, w2.acceptance, key()]));
    const secondPromise = fourth.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w2.batch, w2.acceptance, loserKey]);
    await blocked('reel-team-diff-second');
    await third.send('commit');
    await assert.rejects(secondPromise, /SQLSTATE=PT409/);
    assert.equal(teamCountForAcceptance(w2.acceptance), 1);
    chooseError(A, w2.batch, w2.acceptance,
      'PT409', 'ALREADY_SELECTED', loserKey);
    leave(A, firstResult.data.team.teamId);
  } finally {
    await third.close(); await fourth.close();
  }
});

await check('concurrent reverse-pair selection creates one active team', async () => {
  const A = makeAccount('RaceReverseA', {photo: true});
  const B = makeAccount('RaceReverseB', {photo: true});
  const forward = waiting(A, B);
  const reverse = waiting(B, A);
  const first = await actorSession('reel-team-reverse-first', A);
  const second = await actorSession('reel-team-reverse-second', B);
  try {
    const firstResult = JSON.parse(await first.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [forward.batch, forward.acceptance, key()]));
    const secondPromise = second.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [reverse.batch, reverse.acceptance, key()]);
    await blocked('reel-team-reverse-second');
    await first.send('commit');
    await assert.rejects(secondPromise, /SQLSTATE=PT409/);
    assert.equal(pairRegistry(A, B), 1);
    assert.equal(acceptanceRow(reverse.acceptance).state, 'waiting');
    leave(A, firstResult.data.team.teamId);
  } finally {
    await first.close(); await second.close();
  }
});

await check('concurrent fourth and fifth team: limit holds at four', async () => {
  const A = makeAccount('RaceLimitOwn', {photo: true});
  fillTeams(A, 3, 'RaceLimitOwnPartner');
  const p4 = makeAccount('RaceLimitOwnFourth', {photo: true});
  const p5 = makeAccount('RaceLimitOwnFifth', {photo: true});
  const w4 = waiting(A, p4);
  const w5 = waiting(A, p5);
  const loserKey = key();
  const first = await actorSession('reel-team-limit-first', A);
  const second = await actorSession('reel-team-limit-second', A);
  try {
    const firstResult = JSON.parse(await first.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w4.batch, w4.acceptance, key()]));
    assert.equal(firstResult.data.myActiveTeamCount, 4);
    const secondPromise = second.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w5.batch, w5.acceptance, loserKey]);
    await blocked('reel-team-limit-second');
    await first.send('commit');
    await assert.rejects(secondPromise, /SQLSTATE=PT409/);
    assert.equal(registryCount(A), 4);
    assert.equal(acceptanceRow(w5.acceptance).state, 'waiting');
    chooseError(A, w5.batch, w5.acceptance,
      'PT409', 'TEAM_LIMIT_REACHED', loserKey);
  } finally {
    await first.close(); await second.close();
  }
});

await check('concurrent inviters choosing one accepter: partner limit holds', async () => {
  const X = makeAccount('RaceLimitPartner', {photo: true});
  fillTeams(X, 3, 'RaceLimitPartnerPartner');
  const I1 = makeAccount('RaceLimitInviterOne', {photo: true});
  const I2 = makeAccount('RaceLimitInviterTwo', {photo: true});
  const w1 = waiting(I1, X);
  const w2 = waiting(I2, X);
  const loserKey = key();
  const first = await actorSession('reel-team-partner-first', I1);
  const second = await actorSession('reel-team-partner-second', I2);
  try {
    JSON.parse(await first.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w1.batch, w1.acceptance, key()]));
    const secondPromise = second.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w2.batch, w2.acceptance, loserKey]);
    await blocked('reel-team-partner-second');
    await first.send('commit');
    await assert.rejects(secondPromise, /SQLSTATE=PT409/);
    assert.equal(registryCount(X), 4);
    assert.equal(acceptanceRow(w2.acceptance).state, 'waiting');
    // Generic code: I2 does not learn that X hit the limit.
    chooseError(I2, w2.batch, w2.acceptance,
      'PT409', 'INVALID_STATE', loserKey);
  } finally {
    await first.close(); await second.close();
  }
});

await check('withdraw versus choose and batch close versus choose serialize', async () => {
  const A = makeAccount('RaceWithdrawInviter', {photo: true});
  const B = makeAccount('RaceWithdrawAccepter', {photo: true});
  const w = waiting(A, B);
  const withdrawer = await actorSession('reel-team-withdraw-first', B);
  const chooser = await actorSession('reel-team-choose-second', A);
  try {
    const withdrawn = JSON.parse(await withdrawer.send(
      'select public.invite_withdraw($1::uuid,$2::uuid)',
      [w.acceptance, key()]));
    assert.equal(withdrawn.data.state, 'withdrawn');
    const choosePromise = chooser.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w.batch, w.acceptance, key()]);
    await blocked('reel-team-choose-second');
    await withdrawer.send('commit');
    await assert.rejects(choosePromise, /SQLSTATE=PT409/);
    assert.equal(teamCountForAcceptance(w.acceptance), 0);
    assert.equal(acceptanceRow(w.acceptance).state, 'withdrawn');
  } finally {
    await withdrawer.close(); await chooser.close();
  }

  const w2 = waiting(A, B);
  const chooserFirst = await actorSession('reel-team-choose-first', A);
  const withdrawerSecond = await actorSession('reel-team-withdraw-second', B);
  try {
    const chosen = JSON.parse(await chooserFirst.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w2.batch, w2.acceptance, key()]));
    const withdrawPromise = withdrawerSecond.send(
      'select public.invite_withdraw($1::uuid,$2::uuid)',
      [w2.acceptance, key()]);
    await blocked('reel-team-withdraw-second');
    await chooserFirst.send('commit');
    const withdrawn = JSON.parse(await withdrawPromise);
    assert.equal(withdrawn.error.code, 'INVALID_STATE');
    await withdrawerSecond.send('commit');
    assert.equal(acceptanceRow(w2.acceptance).state, 'selected');
    leave(A, chosen.data.team.teamId);
  } finally {
    await chooserFirst.close(); await withdrawerSecond.close();
  }

  const w3 = waiting(A, B);
  const closer = await actorSession('reel-team-close-first', A);
  const lateChooser = await actorSession('reel-team-close-choose-second', A);
  try {
    JSON.parse(await closer.send(
      `select public.invite_manage(
        'close_unselected',$1::uuid,null,null,$2::uuid,$3)`,
      [w3.batch, key(), secretKey]));
    const choosePromise = lateChooser.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w3.batch, w3.acceptance, key()]);
    await blocked('reel-team-close-choose-second');
    await closer.send('commit');
    await assert.rejects(choosePromise, /SQLSTATE=PT409/);
    assert.equal(teamCountForAcceptance(w3.acceptance), 0);
    assert.equal(acceptanceRow(w3.acceptance).state, 'not_selected');
  } finally {
    await closer.close(); await lateChooser.close();
  }
});

await check('concurrent leave by both members disbands exactly once', async () => {
  const A = makeAccount('RaceLeaveA', {photo: true});
  const B = makeAccount('RaceLeaveB', {photo: true});
  const team = makeTeam(A, B);
  const first = await actorSession('reel-team-leave-first', A);
  const second = await actorSession('reel-team-leave-second', B);
  try {
    const firstResult = JSON.parse(await first.send(
      'select public.team_leave($1::uuid,$2::uuid)', [team.teamId, key()]));
    assert.equal(firstResult.data.team.state, 'disbanded');
    const secondPromise = second.send(
      'select public.team_leave($1::uuid,$2::uuid)', [team.teamId, key()]);
    await blocked('reel-team-leave-second');
    await first.send('commit');
    const secondResult = JSON.parse(await secondPromise);
    assert.equal(secondResult.data.team.state, 'disbanded');
    await second.send('commit');
    assert.equal(teamRow(team.teamId).revision, 2);
    assert.equal(pairRegistry(A, B), 0);
    assert.equal(outboxCount('formation.team.disbanded', team.teamId, B), 1);
    assert.equal(outboxCount('formation.team.disbanded', team.teamId, A), 0);
  } finally {
    await first.close(); await second.close();
  }
});

await check('dissolution versus re-formation keeps registry consistent', async () => {
  const A = makeAccount('RaceReformA', {photo: true});
  const B = makeAccount('RaceReformB', {photo: true});
  const old = makeTeam(A, B);
  leave(A, old.teamId);
  const w = waiting(A, B);
  const chooser = await actorSession('reel-team-reform-first', A);
  const leaver = await actorSession('reel-team-reform-leave-second', B);
  try {
    const chosen = JSON.parse(await chooser.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w.batch, w.acceptance, key()]));
    const leavePromise = leaver.send(
      'select public.team_leave($1::uuid,$2::uuid)', [old.teamId, key()]);
    await blocked('reel-team-reform-leave-second');
    await chooser.send('commit');
    const left = JSON.parse(await leavePromise);
    assert.equal(left.data.team.state, 'disbanded');
    await leaver.send('commit');
    assert.equal(teamRow(old.teamId).state, 'disbanded');
    assert.equal(teamRow(chosen.data.team.teamId).state, 'active');
    assert.equal(pairRegistry(A, B), 1);
    leave(B, chosen.data.team.teamId);
    assert.equal(pairRegistry(A, B), 0);
  } finally {
    await chooser.close(); await leaver.close();
  }
});

await check('account revoke versus choose prevents unauthorized creation', async () => {
  const A = makeAccount('RevokeInviter', {photo: true});
  const B = makeAccount('RevokeAccepter', {photo: true});
  const w = waiting(A, B);
  const revoker = session('reel-team-revoke-first');
  const chooser = await actorSession('reel-team-revoke-choose-second', A);
  try {
    await revoker.send('begin');
    await revoker.send(
      `select reel_private.change_account_guard('${B.id}', true)`);
    const choosePromise = chooser.send(
      'select public.team_choose_teammate($1::uuid,$2::uuid,$3::uuid)',
      [w.batch, w.acceptance, key()]);
    await blocked('reel-team-revoke-choose-second');
    await revoker.send('commit');
    await assert.rejects(choosePromise, /SQLSTATE=PT403/);
    assert.equal(teamCountForAcceptance(w.acceptance), 0);
    assert.equal(acceptanceRow(w.acceptance).state, 'waiting');
  } finally {
    await revoker.close(); await chooser.close();
    sql(`select reel_private.change_account_guard('${B.id}', false)`);
  }
  const team = choose(A, w.batch, w.acceptance).team;
  leave(A, team.teamId);

  // Revoked actor cannot choose at all.
  const w2 = waiting(A, B);
  sql(`select reel_private.change_account_guard('${A.id}', true)`);
  try {
    chooseError(A, w2.batch, w2.acceptance, 'PT404', 'RESOURCE_NOT_FOUND');
  } finally {
    sql(`select reel_private.change_account_guard('${A.id}', false)`);
  }
  assert.equal(acceptanceRow(w2.acceptance).state, 'waiting');
});

restoreRates();
console.log('R2-B team DB functional/security/concurrency PASS');
