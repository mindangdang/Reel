import assert from 'node:assert/strict';
import { Buffer } from 'node:buffer';
import { execFileSync, spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { createClient } from '@supabase/supabase-js';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';
import { verifyRecruitmentReservations } from './recruitment-concurrency.mjs';

const { env, pgEnv } = verifiedTestStack();
// The memory-photos Edge worker cold-boots by fetching its npm deps, which
// can 503 (BOOT_ERROR/WORKER_ERROR) for tens of seconds on a fresh stack.
// Start warming it up immediately, in parallel with the rest of the suite,
// and await this before the photo assertions instead of burning the time
// (and the subtest) on retries at assertion time. OPTIONS boots the worker
// without touching any data or rate-limit bucket.
const memoryPhotosWarmup = (async () => {
  const transient = /BOOT_ERROR|WORKER_ERROR|WORKER_LIMIT|WORKER_RESOURCE_LIMIT|EARLY_DROP|invalid response was received from the upstream/i;
  // Bounded so a persistently failing boot still reaches the photo
  // assertions (and fails there) instead of eating the whole test timeout.
  const deadline = Date.now() + 80_000;
  let lastFailure = '';
  for (let attempt = 0; Date.now() < deadline; attempt++) {
    try {
      const response = await fetch(env.API_URL + '/functions/v1/memory-photos', {
        method: 'OPTIONS', headers: { apikey: env.PUBLISHABLE_KEY },
      });
      if (response.status !== 503) return;
      lastFailure = await response.text();
      if (!transient.test(lastFailure)) return;
    } catch (error) {
      // Stack still coming up; keep polling until the deadline.
      lastFailure = String(error);
    }
    await new Promise((resolve) => setTimeout(resolve, Math.min(1000 * 2 ** attempt, 8000)));
  }
  console.error('memory-photos warmup did not boot:', lastFailure.slice(0, 300));
})();
const auth = { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false };
const client = () => createClient(env.API_URL, env.PUBLISHABLE_KEY, { auth });
const fixture = (slot) => '10000000-0000-4000-8000-' + String(slot).padStart(12, '0');
const hour = 3_600_000;

async function data(result) {
  const { data: value, error } = await result;
  if (error) throw new Error([error.code, error.message, error.details, error.hint].filter(Boolean).join(' '));
  return value;
}
async function denied(result, expected = 'P0001') {
  const { error } = await result;
  assert.equal(error?.code, expected, error?.message ?? 'Expected the operation to be denied');
}
const rpc = (actor, name, action, body = {}) => actor.rpc(name, { action, body });
const query = (actor, action, body) => data(rpc(actor, 'app_query', action, body));
// app_command shares one per-user 'commands' bucket (80/minute, 120 for
// send_message). This suite issues far more than that from a few accounts
// inside a minute, so periodically clear only that bucket to isolate the
// suite from the production limit; no test here asserts the commands limit
// itself (the group_candidates limit is verified separately below).
let commandCount = 0;
function resetCommandBucket() {
  if (++commandCount % 40 !== 0) return;
  database("delete from app_private.rate_limits where action='commands';");
}
const command = (actor, action, body) => {
  resetCommandBucket();
  return data(rpc(actor, 'app_command', action, body));
};
const rejectCommand = (actor, action, body) => {
  resetCommandBucket();
  return denied(rpc(actor, 'app_command', action, body));
};

async function seed(slot) {
  const actor = client();
  const admin = createClient(env.API_URL, env.SERVICE_ROLE_KEY, { auth });
  const email = 'neighbor' + String(slot).padStart(2, '0') + '@example.invalid';
  const { properties } = await data(admin.auth.admin.generateLink({ type: 'magiclink', email }));
  const { user } = await data(actor.auth.verifyOtp({ token_hash: properties.hashed_token, type: 'magiclink' }));
  assert.equal(user.id, fixture(slot));
  return actor;
}

function databaseProcess(vars = {}) {
  const args = ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1', ...Object.entries(vars).flatMap(([name, value]) => ['-v', name + '=' + value])];
  const options = { stdio: ['pipe', 'pipe', 'ignore'], env: pgEnv };
  return { args, options };
}

function database(sql, vars = {}) {
  const { args, options } = databaseProcess(vars);
  try {
    return execFileSync('psql', args, { ...options, stdio: ['pipe', 'pipe', 'pipe'], input: sql, encoding: 'utf8' }).trim();
  } catch (error) {
    throw new Error(error.stderr?.trim() || error.message);
  }
}

async function formingGroup(owner, name, invitees = []) {
  const { id: uid } = await query(owner, 'self');
  const id = randomUUID();
  database(`
    insert into public.groups(id,creator,name,description) values(:'id',:'uid',:'name','로컬 자동화 테스트');
    insert into public.group_members(group_id,user_id,joined_at,last_read_at) values(:'id',:'uid',app_private.clock(),app_private.clock());
  `, { id, uid, name });
  for (const userId of invitees) await command(owner, 'invite', { groupId: id, userId });
  return id;
}

async function openGroup(owner, others, name) {
  const users = await Promise.all(others.map((actor) => query(actor, 'self')));
  const id = await formingGroup(owner, name, users.map((user) => user.id));
  await Promise.all(others.map((actor) => command(actor, 'accept_invite', { groupId: id })));
  return id;
}

const venue = { place: '테스트 카페', address: '서울 마포구 테스트 장소', lat: 37.555, lon: 126.922 };
async function propose(actor, groupId, startsAt) {
  const { id } = await command(actor, 'propose_meeting', { groupId, title: '이웃 테스트 약속', ...venue, candidates: [startsAt] });
  return id;
}
async function fund(actors, meetingId) {
  const [owner] = actors;
  const { candidates: [{ id: candidateId }] } = await query(owner, 'meeting', { id: meetingId });
  await Promise.all(actors.map((actor) => command(actor, 'vote', { meetingId, candidateId })));
  await command(owner, 'select_candidate', { meetingId, candidateId });
  const { version } = await meeting(owner, meetingId);
  await Promise.all(actors.map((actor) => command(actor, 'attend', { meetingId, version, consent: true })));
}
const pay = async (actor, meetingId, key = randomUUID(), fail = false) =>
  command(actor, 'pay', { meetingId, version: (await meeting(actor, meetingId)).version, key, fail });
const meeting = (actor, id) => query(actor, 'meeting', { id });
const group = (actor, id) => query(actor, 'group', { id });
const future = async (actor, hours) => new Date(Date.parse((await query(actor, 'self')).now) + hours * hour).toISOString();

test('로컬 Supabase 정책과 가입부터 환불까지의 흐름', { timeout: 120_000 }, async (t) => {
  database(readFileSync(new URL('./fixtures.sql', import.meta.url), 'utf8'));
  const [reference, b, c, extra, outsider, admin] = await Promise.all([1, 2, 3, 4, 12, 30].map(seed));
  const a = client();
  let aId;
  let groupId;
  let meetingId;
  const actors = [a, b, c];

  await t.test('초대 후보, 공개 프로필 및 RLS 경계', async () => {
    const self = await query(reference, 'self');
    assert.equal(self.active, true);
    const id = await formingGroup(reference, '초대 후보 조회 테스트');
    const rows = await query(reference, 'group_candidates', { id });
    for (const person of rows) {
      assert.ok([30, 60, 90, 120, 180].includes(person.minutes));
      for (const field of ['coordinates', 'lat', 'lon', 'point', 'address']) assert.ok(!(field in person));
    }
    const runners = await query(reference, 'group_candidates', { id, tag: 'run' });
    assert.ok(runners.length > 0 && runners.every(({ interests }) => interests.includes('러닝')));
    await denied(rpc(reference, 'app_query', 'group_candidates', { id, offset: 481 }));
    const match = (n) => rows.find((row) => row.id === fixture(n));
    assert.equal(match(5)?.age - self.age, 3);
    assert.equal(match(7)?.minutes, 90);
    for (const n of [6, 8, 9, 10, 11]) {
      assert.equal(match(n), undefined, 'Unexpected recommendation ' + n);
      assert.equal(await query(reference, 'profile', { id: fixture(n) }), null);
      assert.deepEqual(await data(reference.from('profiles').select('user_id').eq('user_id', fixture(n))), []);
    }
    assert.equal(database("select minutes from public.transit_time_cache where from_id=:'from' and to_id=:'to';",
      { from: fixture(8), to: fixture(1) }), '91');
    await denied(reference.from('user_locations').select('point'), '42501');
    await denied(reference.from('private_user_data').update({ status: 'ACTIVE' }).eq('user_id', fixture(1)), '42501');
    await denied(reference.from('meeting_checkins').select('checked_at'), '42501');
    await denied(reference.rpc('record_identity', { uid: fixture(1), provider: 'test', ref: 'no', birthday: '2000-01-01' }), '42501');
  });

  await t.test('그룹 조합의 이동 조건과 추천 순위 경계', () => {
    database(readFileSync(new URL('./discovery.sql', import.meta.url), 'utf8'));
  });

  await t.test('생활 패턴, 스토리, 위시리스트, 지인 차단과 초대 갱신', () => {
    database(readFileSync(new URL('./social-privacy.sql', import.meta.url), 'utf8'));
  });

  await t.test('활동 카탈로그, 동의어와 운영 권한', () => {
    database(readFileSync(new URL('./intent-catalog.sql', import.meta.url), 'utf8'));
  });

  await t.test('복수 만남 의사, 탐색과 그룹 수락 조건', () => {
    database(readFileSync(new URL('./meeting-intents.sql', import.meta.url), 'utf8'));
  });

  await t.test('상황 카드, 운영 권한과 계정별 활동 기록', () => {
    database(readFileSync(new URL('./situation-cards.sql', import.meta.url), 'utf8'));
  });

  await t.test('그룹 공개, 신청, 참여와 기존 기록 보호', () => {
    database(readFileSync(new URL('./group-recruitment.sql', import.meta.url), 'utf8'));
  });

  await t.test('통합 스토리의 동의, 지도, 상태 변경과 데이터 보존', () => {
    database(readFileSync(new URL('./story-lifecycle.sql', import.meta.url), 'utf8'));
  });

  await t.test('동시 승인·직접 초대의 정원 예약', () =>
    verifyRecruitmentReservations({ database, seed, fixture, data, rpc, command }));

  await t.test('지목 초대, 비공개 응답, 변경 후 재수락, 완료와 만료', async () => {
    const read = (actor, action, body) => data(rpc(actor, 'lightning_read', action, body));
    const write = (actor, action, body) => data(rpc(actor, 'lightning_write', action, body));
    const verified = '20000000-0000-4000-8000-000000000004';
    const unverified = await openGroup(reference, [b, c], '첫 만남 전 번개 초대 제한');
    for (const action of ['venues', 'groups', 'candidates']) {
      const { error } = await rpc(reference, 'lightning_read', action, { groupId: verified });
      assert.equal(error?.message, '번개약속 초대 대상 조회는 종료됐어요.');
    }
    const venueId = database("select id from app_private.lightning_venues where enabled order by name,id limit 1;");
    const body = { groupId: verified, recipients: [fixture(2)], venueId, requestId: randomUUID(),
      activity: 'coffee', preset: '30min', note: '공원 입구에서 만나요' };
    await denied(rpc(reference, 'lightning_write', 'create', { ...body, groupId: unverified }));
    await denied(rpc(reference, 'lightning_write', 'create', { ...body, recipients: [fixture(2), fixture(3)] }));
    // Creating and revising are retired; seed the pre-existing invitations
    // directly and keep exercising responses, completion and expiry.
    const seedLightning = (recipients) => {
      const id = randomUUID();
      database(`
        insert into app_private.lightning_meetings(id,group_id,host,request_id,activity,venue_id,venue,address,note,starts_at,respond_by,created_at)
        select :'id',:'group',:'host',gen_random_uuid(),'coffee',v.id,v.name,v.address,'공원 입구에서 만나요',
          app_private.clock()+interval '30 minutes',app_private.clock()+interval '25 minutes',app_private.clock()
        from app_private.lightning_venues v where v.id=:'venue';
        insert into app_private.lightning_invitations(meeting_id,recipient,updated_at)
        select :'id',recipient,app_private.clock() from unnest(string_to_array(:'recipients', ',')::uuid[]) recipient;
      `, { id, group: verified, host: fixture(1), venue: venueId, recipients: recipients.join(',') });
      return id;
    };
    try {
      const multi = { ...body, recipients: [fixture(2), fixture(4)] };
      const { error: createError } = await rpc(reference, 'lightning_write', 'create', multi);
      assert.equal(createError?.message,
        '새 번개약속은 만들거나 바꿀 수 없어요. 기존 약속 응답과 취소는 계속 할 수 있어요.');
      const made = await read(reference, 'detail', { id: seedLightning(multi.recipients) });
      assert.equal(made.status, 'PENDING');
      assert.equal((await read(reference, 'detail', { id: made.id })).id, made.id);
      assert.equal(await read(outsider, 'detail', { id: made.id }), null);
      const invited = await read(b, 'detail', { id: made.id });
      assert.deepEqual(invited.invitees, []);
      assert.deepEqual(invited.participants.map(({ role }) => role), ['HOST', 'CANDIDATE', 'CANDIDATE']);
      assert.ok(invited.participants.every((person) => Object.keys(person).sort().join(',') === 'id,nickname,photo,role'));
      await denied(rpc(c, 'lightning_write', 'accept', { id: made.id, version: 1 }));
      const accepted = await Promise.all([0, 1].map(() => write(b, 'accept', { id: made.id, version: 1 })));
      assert.ok(accepted.every(({ status }) => status === 'CONFIRMED'));
      assert.deepEqual((await read(extra, 'detail', { id: made.id })).participants.map(({ role }) => role),
        ['HOST', 'CONFIRMED', 'CANDIDATE']);
      await write(extra, 'accept', { id: made.id, version: 1 });
      assert.equal((await query(b, 'notifications')).filter(({ title, path }) =>
        title === '번개약속 · 새 참석자가 합류했어요' && path === '/lightning/' + made.id).length, 1);
      const { error: reviseError } = await rpc(reference, 'lightning_write', 'revise',
        { ...multi, id: made.id, version: 1, preset: 'hour' });
      assert.equal(reviseError?.message,
        '새 번개약속은 만들거나 바꿀 수 없어요. 기존 약속 응답과 취소는 계속 할 수 있어요.');
      database(`
        update app_private.lightning_meetings set starts_at=app_private.clock()+interval '1 hour',
          respond_by=app_private.clock()+interval '55 minutes',version=2,status='PENDING'
        where id=:'id';
        update app_private.lightning_invitations set status='INVITED',updated_at=app_private.clock()
        where meeting_id=:'id' and status in ('INVITED','ACCEPTED');
      `, { id: made.id });
      const revised = await read(reference, 'detail', { id: made.id });
      assert.equal(revised.status, 'PENDING');
      assert.equal(revised.version, 2);
      await denied(rpc(b, 'lightning_write', 'accept', { id: made.id, version: 1 }));
      assert.equal((await write(b, 'accept', { id: made.id, version: 2 })).status, 'CONFIRMED');
      await write(extra, 'accept', { id: made.id, version: 2 });
      await command(reference, 'clock', { minutes: 65 });
      await denied(rpc(reference, 'lightning_write', 'cancel', { id: made.id, version: 2 }));
      assert.equal((await write(reference, 'complete', { id: made.id, version: 2 })).status, 'CONFIRMED');
      assert.equal((await write(b, 'complete', { id: made.id, version: 2 })).status, 'COMPLETED');
      const third = await write(extra, 'complete', { id: made.id, version: 2 });
      assert.equal(third.status, 'COMPLETED');
      assert.equal(third.affirmed, true);
      const later = await read(reference, 'detail', { id: seedLightning(body.recipients) });
      await command(reference, 'clock', { minutes: 26 });
      assert.equal((await read(b, 'detail', { id: later.id })).status, 'EXPIRED');
      await denied(rpc(b, 'lightning_write', 'accept', { id: later.id, version: 1 }));
    } finally {
      await command(reference, 'clock', { reset: true });
    }
  });

  await t.test('새 계정에서 인증 및 프로필 등록', async () => {
    // Anonymous sign-ins are disabled (no anonymous product flow); a new
    // account is provisioned through the admin API and signed in by link,
    // mirroring seed() above.
    const adminClient = createClient(env.API_URL, env.SERVICE_ROLE_KEY, { auth });
    const email = 'newcomer-' + randomUUID() + '@example.invalid';
    const { user: created } = await data(adminClient.auth.admin.createUser({ email, email_confirm: true }));
    const { properties } = await data(adminClient.auth.admin.generateLink({ type: 'magiclink', email }));
    const { user } = await data(a.auth.verifyOtp({ token_hash: properties.hashed_token, type: 'magiclink' }));
    assert.equal(user.id, created.id);
    aId = user.id;
    assert.equal((await query(a, 'self')).active, false);
    assert.equal((await query(a, 'self')).acceptingInvites, false);
    await rejectCommand(a, 'invitation_consent', { acceptingInvites: true });
    await denied(rpc(a, 'app_query', 'profile', { id: fixture(2) }));
    await rejectCommand(a, 'mock_face', { photo: 'fixture:1' });
    await command(a, 'terms');
    await command(a, 'mock_identity');
    await rejectCommand(a, 'mock_face', { photo: 'unverified.jpg' });
    await command(a, 'mock_face', { photo: 'fixture:1' });
    await rejectCommand(a, 'set_location', { region: '서울 마포구 123번지', ...venue });
    // Manual region selection saves without location permission (no
    // coordinates); one-sided coordinates are still rejected.
    await rejectCommand(a, 'set_location', { region: '마포구', lat: venue.lat });
    await command(a, 'set_location', { region: '마포구' });
    await command(a, 'set_location', { region: '마포구', ...venue });
    await rejectCommand(a, 'save_profile', { nickname: '새 산책 친구', gender: '미공개', bio: '동네 카페를 좋아해요.', interests: ['coffee', 'walk'] });
    await command(a, 'save_profile', { nickname: '새 산책 친구', gender: '기타', bio: '동네 카페를 좋아해요.', interests: ['coffee', 'walk'] });
    assert.equal((await query(a, 'self')).active, true);
    assert.equal((await query(a, 'profile', { id: fixture(2) })).id, fixture(2));
  });

  try {
    await t.test('수신 동의와 철회, 추천·프로필 범위 및 기존 초대 응답', async () => {
      const preferences = (actor, body) => command(actor, 'invitation_consent', body);
      const id = await formingGroup(a, '초대 수신 검증 모임');
      const matches = async () => (await query(a, 'group_candidates', { id })).map(({ id }) => id);
      const rowsFor = (actor, id) => data(actor.from('profiles').select('user_id').eq('user_id', id));
      const originalGroups = await query(b, 'groups');
      const originalMeetings = await query(b, 'meetings');
      const originalDeposits = await query(b, 'deposits');
      assert.ok(originalGroups.length && originalMeetings.length && originalDeposits.length);
      try {
        await rejectCommand(admin, 'invite', { groupId: id, userId: fixture(4) });
        assert.ok((await matches()).includes(fixture(4)));
        await preferences(extra, { acceptingInvites: false });
        await rejectCommand(extra, 'invitation_consent', { acceptingInvites: 'yes' });
        assert.ok(!(await matches()).includes(fixture(4)));
        assert.equal(await query(a, 'profile', { id: fixture(4) }), null);
        assert.deepEqual(await rowsFor(a, fixture(4)), []);
        await rejectCommand(a, 'invite', { groupId: id, userId: fixture(4) });
        assert.equal((await query(extra, 'self')).acceptingInvites, false);
        assert.ok(!(await matches()).includes(fixture(4)));
        await preferences(extra, { acceptingInvites: true });
        await denied(reference.rpc('group_preflight', { body: { groupId: id, invitees: [fixture(4), fixture(4)] } }));

        assert.equal(await query(extra, 'profile', { id: aId }), null);
        await command(a, 'invite', { groupId: id, userId: fixture(2) });
        await command(a, 'invite', { groupId: id, userId: fixture(4) });
        await command(a, 'invite', { groupId: id, userId: fixture(4) });
        assert.equal((await group(a, id)).pendingCount, 2);
        const invite = (await query(extra, 'invites')).find((row) => row.id === id);
        assert.equal(invite.senderProfile.id, aId);
        assert.equal(invite.senderProfile.minutes > 0, true);
        assert.deepEqual(invite.members, []);
        assert.equal((await query(extra, 'profile', { id: aId })).id, aId);
        assert.deepEqual(await rowsFor(extra, aId), [{ user_id: aId }]);
        assert.equal(await group(extra, id), null);
        await denied(rpc(extra, 'app_query', 'group_candidates', { id }));

        await command(b, 'accept_invite', { groupId: id });
        assert.equal((await group(a, id)).memberCount, 2);
        await preferences(extra, { acceptingInvites: false });
        await command(extra, 'decline_invite', { groupId: id });
        assert.equal((await group(a, id)).declinedCount, 1);
        assert.equal(await query(extra, 'profile', { id: aId }), null);
        assert.deepEqual(await rowsFor(extra, aId), []);
        await rejectCommand(extra, 'accept_invite', { groupId: id });
        await rejectCommand(a, 'invite', { groupId: id, userId: fixture(4) });
        assert.ok((await query(a, 'group_candidates', { id })).some(({ id: candidate }) => candidate === fixture(3)));
        await command(a, 'invite', { groupId: id, userId: fixture(3) });
        await command(c, 'accept_invite', { groupId: id });
        assert.equal((await group(a, id)).canChat, true);
        assert.ok((await query(b, 'groups')).some((row) => row.id === id));
        for (const row of originalGroups) assert.ok((await group(b, row.id))?.id);
        assert.deepEqual((await query(b, 'meetings')).map((row) => row.id), originalMeetings.map((row) => row.id));
        assert.deepEqual(await query(b, 'deposits'), originalDeposits);
        assert.equal((await query(a, 'profile', { id: fixture(3) })).id, fixture(3));
      } finally {
        await preferences(b, { acceptingInvites: true });
        await preferences(extra, { acceptingInvites: true });
      }
    });

    await t.test('3명 승인 후 실시간 단체 채팅, 비회원 차단 및 1:1 금지', async () => {
      await rejectCommand(a, 'create_dm', { userId: fixture(2) });
      groupId = await formingGroup(a, '테스트 산책 모임', [fixture(2), fixture(3)]);
      assert.ok((await query(b, 'invites')).some(({ id }) => id === groupId));
      await command(b, 'accept_invite', { groupId });
      assert.equal((await group(a, groupId)).status, 'FORMING');
      await rejectCommand(a, 'send_message', { groupId, text: '아직 활성화 전' });
      await command(c, 'accept_invite', { groupId });
      assert.equal((await group(a, groupId)).status, 'ACTIVE');
      assert.equal((await group(a, groupId)).memberCount, 3);
      let deliver;
      let expectedMessageId;
      const event = new Promise((resolve) => { deliver = resolve; });
      const text = '첫 만남 전에 인사합니다! ' + randomUUID();
      const observed = [];
      let channel;
      let timeout;
      try {
        // Subscription can transiently fail (TIMED_OUT/CHANNEL_ERROR) before
        // anything is sent; retry only that phase with a fresh channel name.
        // Once subscribed, the INSERT delivery assertions below are unchanged.
        let subscribeError;
        for (let attempt = 0; attempt < 3 && !channel; attempt++) {
          const candidate = b.channel('test-chat:' + groupId + ':' + attempt);
          candidate.on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'messages', filter: 'group_id=eq.' + groupId }, (payload) => {
            observed.push(payload.new);
            if (payload.new.id === expectedMessageId) deliver(payload.new);
          });
          try {
            await new Promise((resolve, reject) => {
              timeout = setTimeout(() => reject(new Error('Realtime PostgreSQL subscribe timeout')), 12_000);
              candidate.on('system', {}, ({ extension, status, message }) => {
                if (extension !== 'postgres_changes') return;
                if (status === 'ok') resolve();
                if (status === 'error') reject(new Error(message));
              });
              candidate.subscribe((status) => {
                if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') reject(new Error(status));
              });
            });
            channel = candidate;
          } catch (error) {
            subscribeError = error;
            await b.removeChannel(candidate);
          } finally {
            clearTimeout(timeout);
          }
        }
        if (!channel) throw subscribeError;
        const { id } = await command(a, 'send_message', { groupId, text });
        expectedMessageId = id;
        const matchingEvent = observed.find((row) => row.id === id);
        const payload = matchingEvent ?? await Promise.race([event, new Promise((_, reject) => {
          timeout = setTimeout(() => reject(new Error('Realtime INSERT timeout; observed ' + JSON.stringify(observed))), 12_000);
        })]);
        assert.deepEqual(payload, { id, group_id: groupId });
        assert.deepEqual(await data(b.from('messages').select('id,group_id').eq('id', id).single()), payload);
        await denied(b.from('messages').select('body').eq('id', id), '42501');
        const visible = (await query(b, 'chat', { id: groupId })).find((message) => message.id === id);
        assert.equal(visible?.text, text);
        await command(b, 'send_message', { groupId, replyId: id, text: '반가워요!' });
        assert.deepEqual(await data(outsider.from('messages').select('id').eq('group_id', groupId)), []);
        await denied(rpc(outsider, 'app_query', 'chat', { id: groupId }));
        await rejectCommand(outsider, 'send_message', { groupId, text: '권한 없음' });
      } finally {
        clearTimeout(timeout);
        if (channel) await b.removeChannel(channel);
      }
    });

    await t.test('일정 투표, 중복 결제, GPS 경계, 세 명 체크인과 환불', async () => {
      meetingId = await propose(a, groupId, await future(a, 2));
      const { candidates: [{ id: candidateId }] } = await meeting(a, meetingId);
      await rejectCommand(a, 'select_candidate', { meetingId, candidateId });
      await Promise.all([a, b].map((actor) => command(actor, 'vote', { meetingId, candidateId })));
      assert.equal((await meeting(c, meetingId)).status, 'VOTING');
      await command(b, 'vote', { meetingId, candidateId, remove: true });
      assert.equal((await meeting(c, meetingId)).candidates[0].votes, 1);
      await Promise.all([b, c].map((actor) => command(actor, 'vote', { meetingId, candidateId })));
      const selected = await meeting(c, meetingId);
      assert.equal(selected.status, 'FUNDING');
      assert.equal(selected.selectedCandidateId, candidateId);
      assert.equal(selected.myDeposit, null);
      assert.equal(selected.heldCount, 0);
      assert.equal(await meeting(outsider, meetingId), null);
      const confirm = (actor, key = randomUUID(), fail = false) =>
        command(actor, 'consent_and_pay', { meetingId, version: selected.version, consent: true, key, fail });
      await rejectCommand(a, 'consent_and_pay', { meetingId, version: selected.version, key: randomUUID() });
      await rejectCommand(a, 'consent_and_pay', { meetingId, version: selected.version + 1, consent: true, key: randomUUID() });
      await rejectCommand(a, 'attend', { meetingId, version: selected.version });
      await rejectCommand(a, 'pay', { meetingId, version: selected.version, key: randomUUID() });
      assert.equal((await meeting(a, meetingId)).myDeposit, null);
      const failedKey = randomUUID();
      assert.equal((await confirm(a, failedKey, true)).status, 'FAILED');
      assert.equal((await confirm(a, failedKey)).status, 'FAILED');
      const successfulKey = randomUUID();
      const attempts = await Promise.all([confirm(a, successfulKey), confirm(a, successfulKey)]);
      assert.ok(attempts.every(({ status }) => status === 'HELD'));
      await confirm(b);
      assert.equal((await meeting(a, meetingId)).status, 'FUNDING');
      await command(a, 'clock', { minutes: 105 });
      assert.equal((await meeting(c, meetingId)).fundingOpen, true);
      await confirm(c);
      assert.equal((await meeting(a, meetingId)).status, 'CONFIRMED');
      await command(a, 'clock', { meetingId });
      const position = { lat: venue.lat, lon: venue.lon, accuracy: 8 };
      const checkin = (nonce, details = {}) => command(a, 'checkin',
        { meetingId, nonce, measuredAt: new Date().toISOString(), ...position, ...details });
      const issue = async () => (await command(a, 'checkin_challenge', { meetingId })).nonce;
      const firstNonce = await issue();
      assert.equal((await checkin(firstNonce, { lat: venue.lat + 0.01 })).status, 'RETRY');
      assert.equal((await checkin(firstNonce)).status, 'RETRY');
      assert.equal((await checkin(await issue(), { accuracy: 51 })).status, 'RETRY');
      assert.equal((await checkin(await issue(), { measuredAt: new Date(Date.now() - 180000).toISOString() })).status, 'RETRY');
      assert.equal((await checkin(await issue(), { lat: venue.lat + 0.0001 })).status, 'CHECKED_IN');
      await Promise.all([command(a, 'mock_checkin', { meetingId }), command(a, 'mock_checkin', { meetingId })]);
      await command(b, 'mock_checkin', { meetingId });
      assert.equal((await meeting(a, meetingId)).status, 'CONFIRMED');
      await command(c, 'mock_checkin', { meetingId });
      assert.equal((await group(a, groupId)).status, 'VERIFIED');
      assert.equal((await meeting(a, meetingId)).status, 'VERIFIED');
      assert.ok((await Promise.all(actors.map((actor) => meeting(actor, meetingId)))).every(({ myDeposit, amount }) => myDeposit === 'REFUNDED' && amount === 5000));
      assert.equal(database(`
        select count(*) filter (where kind='PAY' and p.status='SUCCEEDED') || ':' || count(*) filter (where kind='REFUND')
          from public.payment_transactions p join public.deposits d on p.deposit_id=d.id where d.meeting_id=:'m' and d.user_id=:'u';
        select count(*) from public.meeting_checkins where meeting_id=:'m';`, { m: meetingId, u: aId }), '1:1\n3');
    });

    await t.test('정상 취소 환불과 일정 변경 시 새 투표 및 재동의', async () => {
      const id = await propose(a, groupId, await future(a, 72));
      await fund(actors, id);
      await Promise.all(actors.map((actor) => pay(actor, id)));
      await command(b, 'cancel_attendance', { meetingId: id });
      assert.equal((await meeting(b, id)).myDeposit, 'REFUNDED');
      assert.equal((await meeting(b, id)).status, 'CANCELLED');
      const revise = await propose(a, groupId, await future(a, 72));
      await fund(actors, revise);
      await pay(a, revise);
      await command(a, 'revise_meeting', { meetingId: revise, title: '바뀐 일정', ...venue, candidates: [await future(a, 73)] });
      const next = await meeting(a, revise);
      await rejectCommand(a, 'pay', { meetingId: revise, version: 1, key: randomUUID() });
      await rejectCommand(a, 'pay', { meetingId: revise, version: next.version, key: randomUUID() });
      assert.equal(next.version, 2);
      await rejectCommand(a, 'consent_and_pay', { meetingId: revise, version: 1, consent: true, key: randomUUID() });
      assert.equal(next.myDeposit, null);
      assert.equal(next.candidates[0].votes, 0);
      await rejectCommand(a, 'attend', { meetingId: revise });
      assert.ok((await query(a, 'deposits')).some((item) => item.meetingId === revise && item.version === 1 && item.status === 'REFUNDED'));
    });

    await t.test('복수 후보와 네 명 그룹은 제안자가 일정을 결정', async () => {
      const startsAt = await future(a, 72);
      const { id } = await command(a, 'propose_meeting', { groupId, title: '복수 후보 테스트', ...venue,
        candidates: [startsAt, await future(a, 73)] });
      const { candidates: [{ id: candidateId }] } = await meeting(a, id);
      await Promise.all(actors.map((actor) => command(actor, 'vote', { meetingId: id, candidateId })));
      assert.equal((await meeting(a, id)).status, 'VOTING');
      await rejectCommand(b, 'select_candidate', { meetingId: id, candidateId });
      await command(a, 'select_candidate', { meetingId: id, candidateId });
      assert.equal((await meeting(a, id)).status, 'FUNDING');
      await command(a, 'cancel_meeting', { meetingId: id });

      const four = await openGroup(a, [b, c, extra], '네 명 투표 테스트');
      const single = await propose(a, four, startsAt);
      const selected = (await meeting(a, single)).candidates[0].id;
      await Promise.all(actors.map((actor) => command(actor, 'vote', { meetingId: single, candidateId: selected })));
      assert.equal((await meeting(extra, single)).activeMembers, 4);
      assert.equal((await meeting(extra, single)).status, 'VOTING');
      await command(a, 'select_candidate', { meetingId: single, candidateId: selected });
      assert.equal((await meeting(extra, single)).status, 'FUNDING');
    });

    await t.test('GPS 장애를 심사로 보내고 참석자 환불과 독립 처리', async () => {
      const id = await propose(a, groupId, await future(a, 2));
      await fund(actors, id);
      await Promise.all(actors.map((actor) => pay(actor, id)));
      await command(a, 'clock', { meetingId: id });
      await command(a, 'mock_checkin', { meetingId: id });
      await command(b, 'mock_checkin', { meetingId: id });
      await command(a, 'clock', { minutes: 61 });
      assert.equal((await meeting(a, id)).status, 'CLOSED');
      assert.equal((await meeting(a, id)).myDeposit, 'REFUNDED');
      assert.equal((await meeting(b, id)).myDeposit, 'REFUNDED');
      assert.equal((await meeting(c, id)).myDeposit, 'UNDER_REVIEW');
      await command(c, 'dispute', { meetingId: id, version: 1, reason: 'GPS 수신에 실패했어요.' });
      await denied(rpc(c, 'app_query', 'moderation'));
      const depositId = (await query(c, 'deposits')).find((row) => row.meetingId === id).id;
      const dispute = (await query(admin, 'moderation')).disputes.find(({ deposit_id }) => deposit_id === depositId);
      assert.ok(dispute);
      await command(admin, 'review_dispute', { id: dispute.id, decision: 'RESOLVED' });
      assert.equal((await meeting(c, id)).myDeposit, 'REFUNDED');
    });

    await t.test('14일 만료 후 읽기 전용 전환', async () => {
      const id = await openGroup(a, [b, c], '첫 만남 만료 테스트');
      const row = await group(a, id);
      assert.equal(Date.parse(row.deadline) - Date.parse(row.activatedAt), 14 * 24 * hour);
      const statuses = database(`
        begin;
        update app_private.runtime set test_now=(select deadline from public.groups where id=:'g')-interval '1 second';
        select app_private.maintenance();
        select status from public.groups where id=:'g';
        update app_private.runtime set test_now=(select deadline from public.groups where id=:'g');
        select app_private.maintenance();
        select status || ':' || app_private.open_group(id)::text from public.groups where id=:'g';
        rollback;`, { g: id });
      assert.deepEqual(statuses.split('\n').filter(Boolean), ['ACTIVE', 'EXPIRED:false']);
    });

    await t.test('다른 그룹의 채팅·투표·예치는 그룹 잠금 해제를 기다리지 않는다', async () => {
      const other = await openGroup(reference, [b, c], '그룹 간 독립 요청');
      const independentMeeting = await propose(b, other, await future(b, 5));
      const { candidates: [{ id: candidateId }] } = await meeting(b, independentMeeting);
      const { args, options } = databaseProcess({ group: groupId });
      const holder = spawn('psql', args, options);
      const closed = once(holder, 'close');
      const deadline = AbortSignal.timeout(4000);
      holder.stdin.write(`begin;
        select pg_advisory_xact_lock_shared(21437,1);
        select pg_advisory_xact_lock(hashtextextended(:'group',21437));
        select 'ready';\n`);
      try {
        let output = '';
        while (!output.includes('ready')) {
          const [chunk] = await once(holder.stdout, 'data', { signal: deadline });
          output += chunk;
        }
        const text = '독립 그룹 채팅 ' + randomUUID();
        const { id } = await Promise.race([
          (async () => {
            const [message] = await Promise.all([
              command(b, 'send_message', { groupId: other, text }),
              Promise.all([reference, b, c].map((actor) => command(actor, 'vote', { meetingId: independentMeeting, candidateId }))),
            ]);
            const { version } = await meeting(b, independentMeeting);
            const receipts = await Promise.all([reference, b, c].map((actor) => command(actor, 'consent_and_pay', {
              meetingId: independentMeeting, version, consent: true, key: randomUUID(),
            })));
            assert.ok(receipts.every(({ status }) => status === 'HELD'));
            assert.equal((await meeting(c, independentMeeting)).status, 'CONFIRMED');
            return message;
          })(),
          once(deadline, 'abort').then(() => { throw new Error('Unrelated group waited for the held lock'); }),
        ]);
        assert.equal((await query(c, 'chat', { id: other })).find((message) => message.id === id)?.text, text);
      } finally {
        holder.stdin.end('rollback;\n');
        await closed;
      }
    });

    await t.test('동시 수락과 추가 초대가 그룹 정원 6명을 넘기지 않는다', async () => {
      const [fifth, sixth] = await Promise.all([7, 15].map(seed));
      const id = await formingGroup(reference, '동시 가입 정원 테스트', [2, 3, 4, 7, 15].map(fixture));
      await Promise.all([
        ...[b, c, extra, fifth, sixth].map((actor) => command(actor, 'accept_invite', { groupId: id })),
        rejectCommand(reference, 'invite', { groupId: id, userId: fixture(16) }),
      ]);
      const opened = await group(reference, id);
      assert.equal(opened.status, 'ACTIVE');
      assert.equal(opened.memberCount, 6);
      assert.equal(opened.pendingCount, 0);
      assert.equal((await query(b, 'chat', { id })).filter(({ text }) => text.startsWith('모임이 시작됐어요.')).length, 1);
    });

    await t.test('차단과 초대, 수신 동의 변경과 그룹 생성의 동시 처리', async () => {
      const newInvitee = await seed(15);
      const existing = await openGroup(reference, [b, c], '초대와 차단 동시 요청');
      try {
        const [invite, block] = await Promise.allSettled([
          command(reference, 'invite', { groupId: existing, userId: fixture(15) }),
          command(newInvitee, 'block', { userId: fixture(1) }),
        ]);
        assert.equal(block.status, 'fulfilled');
        if (invite.status === 'rejected') assert.match(invite.reason.message, /^P0001 /);
        assert.ok(!(await query(newInvitee, 'invites')).some(({ id }) => id === existing));
        assert.equal((await group(reference, existing)).pendingCount, 0);
      } finally {
        await command(newInvitee, 'unblock', { userId: fixture(1) });
      }

    });

    await t.test('만료와 마지막 체크인이 제출되면 하나의 일관된 결과가 남는다', async () => {
      const id = await openGroup(a, [b, c], '만료 시각 동시 체크인');
      const beforeBoundary = (await query(a, 'self')).now;
      const startsAt = await future(a, 2);
      const mid = await propose(a, id, startsAt);
      await fund(actors, mid);
      await Promise.all(actors.map((actor) => pay(actor, mid)));
      database(`
        update public.groups set deadline=:'start'::timestamptz+interval '1 minute' where id=:'id';
        update app_private.runtime set test_now=:'start'::timestamptz+interval '59 seconds' where singleton;`, { start: startsAt, id });
      try {
        await Promise.all([a, b].map((actor) => command(actor, 'mock_checkin', { meetingId: mid })));
        const [last, expiry] = await Promise.allSettled([
          command(c, 'mock_checkin', { meetingId: mid }),
          command(a, 'clock', { minutes: 1 }),
        ]);
        assert.equal(expiry.status, 'fulfilled');
        const verified = last.status === 'fulfilled';
        const final = await meeting(c, mid);
        assert.equal((await group(c, id)).status, verified ? 'VERIFIED' : 'EXPIRED');
        assert.equal(final.status, verified ? 'VERIFIED' : 'CLOSED');
        assert.equal(final.myDeposit, verified ? 'REFUNDED' : 'UNDER_REVIEW');
        assert.equal((await meeting(a, mid)).myDeposit, 'REFUNDED');
      } finally {
        database("update app_private.runtime set test_now=:'restore' where singleton;", { restore: beforeBoundary });
      }
    });

    await t.test('차단 후 메시지, 인용, 최근 대화, 알림과 비공개 개정 신호', async () => {
      const text = '차단 확인용 메시지 ' + randomUUID();
      const { id: hidden } = await command(a, 'send_message', { groupId, text });
      const { id: reply } = await command(c, 'send_message', { groupId, replyId: hidden, text: '다른 구성원 답장' });
      const before = await group(b, groupId);
      assert.ok(before.unread > 0);
      try {
        await command(b, 'block', { userId: aId });
        assert.deepEqual(await data(b.from('messages').select('id').eq('id', hidden)), []);
        assert.equal((await query(b, 'chat', { id: groupId })).some((message) => message.id === hidden), false);
        const visibleReply = (await query(b, 'chat', { id: groupId })).find((message) => message.id === reply);
        assert.equal(visibleReply.replyId, null);
        assert.equal(visibleReply.replyText, null);
        assert.ok((await query(b, 'chat', { id: groupId })).some(({ kind }) => kind === 'SYSTEM'));
        await rejectCommand(b, 'send_message', { groupId, replyId: hidden, text: '차단된 메시지 인용' });
        const { id: later } = await command(a, 'send_message', { groupId, text: text + ' 이후' });
        assert.deepEqual(await data(b.from('messages').select('id').eq('id', later)), []);
        assert.equal((await group(b, groupId)).latestMessage, '다른 구성원 답장');
        assert.ok((await group(b, groupId)).unread < before.unread);
        assert.ok((await query(b, 'deposits')).some(({ meetingId: item }) => item === meetingId));
        const authorizedNotices = (await query(b, 'notifications')).filter((notice) => notice.path === '/group/' + groupId);
        assert.ok(authorizedNotices.some((notice) => notice.title === '새 그룹 메시지'));
        assert.equal(database(`select count(*) from public.notifications
          where user_id=:'viewer' and chat_author=:'sender' and path='/group/'||:'group' and
          app_private.can_read_notice(user_id,title,chat_author);`,
        { viewer: fixture(2), sender: aId, group: groupId }), '0');
        assert.ok((await data(b.from('chat_policy_revisions').select('revision'))).length === 1);
        assert.deepEqual(await data(outsider.from('chat_policy_revisions').select('revision').eq('viewer', fixture(2))), []);
      } finally {
        await command(b, 'unblock', { userId: aId });
      }
    });

    await t.test('위시리스트와 활동 추천의 공개 범위', async () => {
      const id = '40000000-0000-4000-8000-000000000010';
      const catalog = (actor, action, body) => data(rpc(actor, 'experience_catalog', action, body));
      const edit = (actor, action, body) => data(rpc(actor, 'experience_catalog_write', action, body));
      for (const section of ['event', 'recipe']) {
        const { error } = await rpc(reference, 'experience_catalog', 'feed', { section });
        assert.equal(error?.message, '놀거리 목록은 종료됐어요. 저장한 활동 상세는 계속 확인할 수 있어요.');
      }
      const referenceSaved = (await catalog(reference, 'detail', { id })).saved;
      await edit(extra, 'unsave', { id });
      try {
        await edit(extra, 'save', { id });
        assert.equal((await catalog(extra, 'detail', { id })).publicInterest, false);
        assert.equal((await catalog(reference, 'detail', { id })).saved, referenceSaved);
        assert.ok(!(await catalog(reference, 'candidates', { id })).some((item) => item.id === fixture(4)));
        await denied(rpc(reference, 'experience_catalog_write', 'interest', { id, enabled: true }));
        const before = await catalog(reference, 'candidates', { id });
        assert.ok(before.some((item) => item.id === fixture(2)));
        assert.ok(!('lat' in before[0]) && !('gender' in before[0]));
        await edit(b, 'interest', { id, enabled: false });
        assert.ok(!(await catalog(reference, 'candidates', { id })).some((item) => item.id === fixture(2)));
        await edit(b, 'interest', { id, enabled: true });
        await command(c, 'block', { userId: fixture(1) });
        assert.ok(!(await catalog(reference, 'candidates', { id })).some((item) => item.id === fixture(3)));
      } finally {
        await edit(b, 'interest', { id, enabled: true });
        await edit(extra, 'unsave', { id });
        await command(c, 'unblock', { userId: fixture(1) });
      }
    });

    await t.test('검증된 기록, 비공개 재만남 응답과 그룹 준비', async () => {
      const read = (actor, action, body) => data(rpc(actor, 'group_experience_read', action, body));
      const write = (actor, action, body) => data(rpc(actor, 'group_experience_write', action, body));
      await denied(rpc(outsider, 'group_experience_read', 'overview', { groupId }));
      await denied(rpc(outsider, 'group_experience_write', 'memory_save', { meetingId, note: '차단', revisit: false }));
      const snapshot = await read(a, 'overview', { groupId });
      assert.ok(snapshot.meetings >= 1);
      assert.equal(snapshot.milestones.filter((text) => text === '첫 번째 만남').length, 1);
      const row = snapshot.memoryMeetings.find((item) => item.id === meetingId);
      assert.equal(row.lat, null);
      assert.equal(row.lon, null);
      await write(a, 'memory_save', { meetingId, note: '로컬 기록', revisit: true });
      try {
        assert.equal((await read(b, 'overview', { groupId })).memoryMeetings.find((item) => item.id === meetingId).note, '로컬 기록');
        await denied(rpc(b, 'group_experience_write', 'memory_save', { meetingId, note: '덮어쓰기', revisit: true }));
        const before = await read(b, 'suggestion', { groupId });
        await write(a, 'followup', { meetingId, answer: 'again' });
        await write(a, 'followup', { meetingId, answer: 'later' });
        assert.deepEqual(await read(b, 'suggestion', { groupId }), before);
        assert.equal((await read(b, 'followup', { meetingId })).submitted, false);
        assert.equal(database("select answer from app_private.meeting_followups where meeting_id=:'m' and user_id=:'u';",
          { m: meetingId, u: aId }), 'again');
      } finally {
        await write(a, 'memory_delete', { meetingId });
      }
      const startsAt = await future(a, 2);
      const endsAt = await future(a, 4);
      const { error: availabilityError } = await rpc(a, 'group_experience_write', 'availability_set',
        { groupId, startsAt, endsAt });
      assert.equal(availabilityError?.message, '가능 시간 등록은 종료됐어요. 등록 해제는 계속 할 수 있어요.');
      try {
        // Registering availability is retired; seed the pre-existing windows.
        for (const [index, actor] of actors.entries()) {
          const { id: actorId } = await query(actor, 'self');
          database(`
            insert into app_private.availability_windows(user_id,scope,starts_at,ends_at,budget)
            values(:'uid',:'scope',:'starts',:'ends',:'budget')
            on conflict(user_id,scope) do update set starts_at=excluded.starts_at,
              ends_at=excluded.ends_at,budget=excluded.budget;
          `, { uid: actorId, scope: groupId, starts: startsAt, ends: endsAt,
            budget: String(20000 + index * 5000) });
          const { windows } = await read(a, 'planner', { groupId });
          if (index < 2) assert.deepEqual(windows, []);
          else {
            assert.equal(windows.length, 1);
            assert.equal(windows[0].budget, 20000);
            assert.deepEqual(Object.keys(windows[0]).sort(), ['budget', 'endsAt', 'startsAt']);
          }
        }
        assert.equal((await read(a, 'available_friends')).some((item) => item.id === fixture(2)), false);
        const [quest] = await read(a, 'quests', { groupId });
        const { error: questError } = await rpc(a, 'group_experience_write', 'quest_start',
          { groupId, quest: quest.id });
        assert.equal(questError?.message, '새 퀘스트는 시작할 수 없어요. 진행 중인 퀘스트는 완료할 수 있어요.');
        const { error: roleError } = await rpc(a, 'group_experience_write', 'role_claim',
          { groupId, activityId: randomUUID(), role: '준비' });
        assert.equal(roleError?.message, '새 역할 맡기는 종료됐어요. 역할 해제는 계속 할 수 있어요.');
        database(`
          insert into app_private.group_quests(group_id,quest,season,chosen_at)
          values(:'group',:'quest',
            date_trunc('month',app_private.clock() at time zone 'Asia/Seoul')::date,app_private.clock())
          on conflict do nothing;
        `, { group: groupId, quest: quest.id });
        await write(a, 'quest_complete', { groupId, quest: quest.id, confirmed: true });
        const done = (await read(a, 'quests', { groupId })).find((item) => item.id === quest.id).completedAt;
        await write(a, 'quest_complete', { groupId, quest: quest.id, confirmed: true });
        assert.ok(done);
        assert.equal((await read(a, 'quests', { groupId })).find((item) => item.id === quest.id).completedAt, done);
      } finally {
        await Promise.all(actors.map((actor) => write(actor, 'availability_clear', { groupId })));
      }
      const originalClock = (await query(a, 'self')).now;
      const second = await propose(a, groupId, await future(a, 2));
      await fund(actors, second);
      await Promise.all(actors.map((actor) => pay(actor, second)));
      try {
        await command(a, 'clock', { meetingId: second });
        await Promise.all(actors.map((actor) => command(actor, 'mock_checkin', {
          meetingId: second, lat: venue.lat, lon: venue.lon, accuracy: 8,
        })));
        const repeated = await read(b, 'overview', { groupId });
        assert.equal(repeated.meetings, snapshot.meetings + 1);
        assert.ok(repeated.milestones.includes('두 번째 만남'));
      } finally {
        database("update app_private.runtime set test_now=:'restore' where singleton;", { restore: originalClock });
      }
    });

    await t.test('그룹 기록과 늦게 합류한 구성원의 접근 범위', () => {
      database(readFileSync(new URL('./group-journey.sql', import.meta.url), 'utf8'));
    });

    await t.test('기존 추억 사진 관리, 신규 업로드 차단과 비회원·차단 접근', async () => {
      // Isolate from the per-user memory_photo bucket so back-to-back suite
      // runs inside one minute cannot exhaust it; its limit is not asserted here.
      database("delete from app_private.rate_limits where action='memory_photo';");
      const send = async (actor, search, bytes) => {
        const { session } = await data(actor.auth.getSession());
        // Edge cold boot / worker failures surface as 503 with a runtime
        // marker before (or instead of) the handler's own response; retry
        // only those with backoff, keeping every status assertion intact.
        // No assertion in this subtest expects 503, so a persistent failure
        // still fails the assertion after the retries are exhausted.
        const transient = /BOOT_ERROR|WORKER_ERROR|WORKER_LIMIT|WORKER_RESOURCE_LIMIT|EARLY_DROP|invalid response was received from the upstream/i;
        for (let attempt = 0; ; attempt++) {
          const response = await fetch(env.API_URL + '/functions/v1/memory-photos?' + new URLSearchParams(search), {
            method: 'POST', body: bytes,
            headers: { apikey: env.PUBLISHABLE_KEY, authorization: 'Bearer ' + session.access_token,
              ...(bytes ? { 'content-type': 'image/jpeg' } : {}) },
          });
          if (response.status !== 503 || attempt >= 5) return response;
          const body = await response.clone().text();
          if (!transient.test(body)) return response;
          await new Promise((resolve) => setTimeout(resolve, Math.min(1000 * 2 ** attempt, 4000)));
        }
      };
      const list = (actor) => send(actor, { action: 'list', meeting: meetingId });
      const read = (actor, id) => send(actor, { action: 'read', photo: id });
      const upload = (actor, bytes, consent = '1') => send(actor, { action: 'upload', meeting: meetingId, consent }, bytes);
      await memoryPhotosWarmup;
      assert.equal((await list(outsider)).status, 404);
      assert.equal((await list(a)).status, 200);
      await denied(a.rpc('manage_memory_photo', { actor: aId, mid: meetingId, photo: null, operation: 'list' }), '42501');
      const jpeg = await import('jpeg-js');
      const input = jpeg.encode({ width: 1, height: 1, data: Buffer.from([220, 40, 50, 255]) }, 95).data;
      // New regular group memory photos are retired: direct Edge uploads are
      // rejected server-side even for an attended member with consent.
      assert.equal((await upload(a, input, '0')).status, 403);
      assert.equal((await upload(a, input)).status, 403);
      // Seed a pre-existing photo directly; management of it stays available.
      const id = randomUUID();
      database("insert into app_private.memory_photos(id,meeting_id,owner_id,status,group_shared) values(:'id',:'meeting',:'owner','READY',true);",
        { id, meeting: meetingId, owner: aId });
      const service = createClient(env.API_URL, env.SERVICE_ROLE_KEY, { auth });
      await data(service.storage.from('group-memories').upload(id + '.jpg', input, { contentType: 'image/jpeg' }));
      const mine = await (await list(a)).json();
      assert.equal(mine.canUpload, false);
      assert.equal(mine.photos.length, 1);
      assert.equal(mine.photos[0].mine, true);
      assert.equal(mine.photos[0].id, id);
      try {
        assert.equal((await upload(b, input)).status, 403);
        const response = await read(b, id);
        assert.equal(response.status, 200);
        assert.match(response.headers.get('cache-control'), /no-store/);
        const result = Buffer.from(await response.arrayBuffer());
        const { data: [red, green, blue] } = jpeg.decode(result);
        assert.ok(red > green + 100 && red > blue + 100, 'the uploaded red pixel keeps its color');
        assert.equal((await read(outsider, id)).status, 404);
        assert.equal((await send(b, { action: 'delete', photo: id })).status, 404);
        assert.equal((await send(b, { action: 'withdraw', photo: id })).status, 404);
        assert.equal((await send(a, { action: 'withdraw', photo: id })).status, 200);
        assert.equal((await read(a, id)).status, 200);
        assert.equal((await read(b, id)).status, 404);
        assert.deepEqual((await (await list(b)).json()).photos, []);
        assert.equal((await (await list(a)).json()).photos[0].shared, false);
        assert.equal((await send(a, { action: 'restore', photo: id })).status, 200);
        assert.equal((await read(b, id)).status, 200);
        assert.equal((await send(b, { action: 'report', photo: id })).status, 200);
        await command(b, 'block', { userId: aId });
        assert.equal((await read(b, id)).status, 404);
        assert.deepEqual((await (await list(b)).json()).photos, []);
      } finally {
        await command(b, 'unblock', { userId: aId });
        assert.equal((await send(a, { action: 'delete', photo: id })).status, 200);
      }
      assert.equal((await read(b, id)).status, 404);
    });

    await t.test('콘텐츠 수집 재시도, 검토와 만료', async () => {
      const op = (actor, action, body) => data(rpc(actor, 'content_operation', action, body));
      const write = (actor, action, body) => data(rpc(actor, 'content_operation_write', action, body));
      assert.equal((await op(outsider, 'access')).allowed, false);
      await denied(rpc(outsider, 'content_operation', 'queue'));
      await denied(outsider.rpc('claim_content_jobs'), '42501');
      assert.equal((await op(admin, 'access')).allowed, true);
      const fixtureJob = (jobs) => jobs.find((job) => job.sourceId === 'local-fixture');
      const nextJob = () => fixtureJob(JSON.parse(database('select public.claim_content_jobs();')));
      database("delete from app_private.content_jobs where source_id='local-fixture';");
      const first = nextJob();
      assert.equal(first.attempt, 1);
      assert.equal(nextJob(), undefined);
      const finish = (job, candidates, failure = '') => database(
        "select public.finish_content_job(:'id', :'attempt', :'data', nullif(:'fail',''));",
        { id: job.id, attempt: job.attempt, data: JSON.stringify(candidates), fail: failure });
      assert.equal(finish(first, [], 'FETCH'), 'f');
      assert.equal(nextJob(), undefined);
      database("update app_private.content_jobs set ready_at=now() where id=:'id';", { id: first.id });
      const retry = nextJob();
      assert.equal(retry.attempt, 2);
      assert.equal(finish(first, []), 'f');
      const clock = Date.now();
      const row = { external_id: randomUUID(), title: '로컬 수집 행사', summary: '운영 테스트용 가상 행사입니다.',
        category: 'culture', region: '마포구', place: '테스트 장소', hours: '가상 운영 시간',
        starts_at: new Date(clock + hour).toISOString(), ends_at: new Date(clock + 96 * hour).toISOString(),
        source_url: 'https://example.invalid/test', cost_min: 0, cost_max: 0, duration_min: 60 };
      assert.equal(finish(retry, [row]), 't');
      const [item] = (await op(admin, 'queue', { status: 'INGESTED' })).filter((item) => item.title === row.title);
      assert.ok(item);
      const id = item.id;
      const cmd = { id, confirmed: true };
      const detail = () => data(reference.rpc('experience_catalog', { action: 'detail', body: { id } }));
      await denied(rpc(admin, 'content_operation_write', 'verify', cmd));
      assert.equal(await detail(), null);
      const { id: unsupported } = await write(admin, 'draft', {
        activity: { ...item, sourceId: 'editorial', lat: 37.555, lon: 126.922, address: '서울 마포구 가상 장소' },
      });
      await denied(rpc(admin, 'content_operation_write', 'verify', { id: unsupported, confirmed: true }));
      const { revision } = await data(admin.rpc('content_operation_item', { activity_id: id }));
      const activity = { ...item, address: '서울 마포구 가상 장소', lat: 37.555, lon: 126.922 };
      await write(admin, 'draft', { id, revision, activity });
      await denied(rpc(admin, 'content_operation_write', 'draft', { id, revision, activity }));
      await write(admin, 'verify', cmd);
      await write(admin, 'publish', cmd);
      assert.equal((await detail()).kind, 'EVENT');
      const saved = { id };
      await data(rpc(b, 'experience_catalog_write', 'save', saved));
      database(`insert into app_private.experience_preferences(user_id,saved_events) values(:'u',true)
          on conflict(user_id) do update set saved_events=true;
        update app_private.activities set starts_at=app_private.clock(),ends_at=app_private.clock()+interval '2 hours' where id=:'id';
        select app_private.experience_maintenance();
        select app_private.experience_maintenance();`, { id, u: fixture(2) });
      assert.equal((await query(b, 'notifications')).filter((notice) => notice.path === '/activity/' + id).length, 1);
      await data(rpc(b, 'experience_catalog_write', 'unsave', saved));
      database("update app_private.activities set starts_at=now()-interval '2 hours',ends_at=now()-interval '1 hour' where id=:'id'; select app_private.experience_maintenance();", { id });
      assert.equal(await detail(), null);
      assert.equal(database("select status from app_private.activities where id=:'id';", { id }), 'EXPIRED');
    });

    await t.test('운영 기본 Mock 격리와 비공개 함수 권한', () => {
      assert.equal(database(`
        begin;
        delete from app_private.local_fixture_authorization;
        update app_private.runtime set mock=true, test_now='2000-01-01';
        select app_private.mock() || ':' || (app_private.clock() > '2020-01-01')::text;
        select has_function_privilege('authenticated','app_private.checkin_request(uuid,text,jsonb)','execute') ||
          ':' || has_function_privilege('authenticated','public.claim_routes(uuid)','execute');
        rollback;`), 'false:true\nfalse:false');
    });

    await t.test('경로 작업과 월간 분석의 권한 및 소표본 비공개', () => {
      const output = database(`
        begin;
        select has_function_privilege('authenticated','public.kakao_route_current(uuid,uuid,uuid,uuid,uuid)','execute')
          or has_function_privilege('authenticated','public.v5_product_metrics(date)','execute');
        select public.v5_product_metrics((date_trunc('month',now())-interval '1 month')::date)='{}'::jsonb;
        delete from app_private.local_fixture_authorization;
        select app_private.v5_rate(19,70) is null and app_private.v5_rate(22,50)=45;
        select coalesce((public.v5_product_metrics((date_trunc('month',now())-interval '1 month')::date)
          ->'sameGenderGroupPct')='null'::jsonb,false);
        rollback;`);
      assert.equal(output, 'f\nt\nt\nt');
    });

    await t.test('그룹 초대 후보의 여러 페이지가 같은 요청 한도를 사용한다', () => {
      // Deterministic regardless of where the minute bucket boundary falls:
      // if the minute is nearly over, wait for the next one, then seed the
      // bucket one below the 45/minute limit. One page (offset 24) must
      // succeed and the next page (offset 48) must be denied, proving both
      // offsets share the same limit.
      assert.equal(database(`
        begin;
        do $wait$
        declare remaining double precision:=60-extract(second from clock_timestamp());
        begin
          if remaining<10 then perform pg_sleep(remaining+0.1); end if;
        end $wait$;
        insert into app_private.rate_limits(user_id,action,bucket,count)
          values(:'uid','group_candidates',date_trunc('minute',clock_timestamp()),44)
          on conflict(user_id,action) do update
            set bucket=excluded.bucket,count=excluded.count;
        select set_config('request.jwt.claim.sub', :'uid', true);
        set local role authenticated;
        select set_config('fixture.group', :'gid', true);
        do $body$
        declare group_id uuid:=current_setting('fixture.group')::uuid;
        begin
          perform public.app_query('group_candidates',jsonb_build_object('id',group_id,'offset',24));
          begin
            perform public.app_query('group_candidates',jsonb_build_object('id',group_id,'offset',48));
          exception when raise_exception then
            if sqlerrm not like '요청이 너무 많습니다.%' then raise; end if;
            return;
          end;
          raise exception 'offsets did not share a limit';
        end $body$;
        rollback;`, { uid: aId, gid: groupId }), `${aId}\n${groupId}`);
    });
  } finally {
    await command(reference, 'clock', { reset: true });
  }
});
