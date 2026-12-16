import assert from 'node:assert/strict';
import { Buffer } from 'node:buffer';
import { execFileSync, spawnSync } from 'node:child_process';
import { readFileSync, rmSync } from 'node:fs';
import { dirname } from 'node:path';
import { createClient } from '@supabase/supabase-js';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';

const { env, pgEnv, target: { workdir } } = verifiedTestStack();
const auth = { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false };
const admin = createClient(env.API_URL, env.SERVICE_ROLE_KEY, { auth });
const { storage } = admin;
const cleanupArgs = (flags) => ['scripts/cleanup-legacy.mjs', '--test-stack', dirname(workdir), ...flags];
const clean = (flags) => execFileSync(process.execPath, cleanupArgs(flags),
  { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
const psql = (input) => execFileSync('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'], { input, env: pgEnv, encoding: 'utf8' }).trim();
const fixture = (slot) => '10000000-0000-4000-8000-' + String(slot).padStart(12, '0');
const mixed = '38800000-0000-4000-8000-000000000001';
const photo = fixture(2) + '/legacy-fixture.jpg';

const actor = createClient(env.API_URL, env.PUBLISHABLE_KEY, { auth });
const link = await admin.auth.admin.generateLink({ type: 'magiclink', email: 'neighbor01@example.invalid' });
assert.ifError(link.error);
const login = await actor.auth.verifyOtp({ token_hash: link.data.properties.hashed_token, type: 'magiclink' });
assert.ifError(login.error);
assert.equal(login.data.user.id, fixture(1));
const ownProfile = await actor.rpc('app_query', { action: 'self' });
assert.ifError(ownProfile.error);
assert.equal(ownProfile.data.active, true);
for (const [rpc, action, message, body] of [
  ['app_query', 'recommendations', '지원하지 않는 조회입니다.'],
  ['app_query', 'discovery_map', '지원하지 않는 조회입니다.'],
  ['app_command', 'create_group', '지원하지 않는 요청입니다.'],
  ['experience_catalog_write', 'create_group', '놀거리 요청을 확인해 주세요.'],
  ['v82_people', 'search', '전체 탐색과 저장 목록 검색은 종료됐어요.', {}],
  ['universal_intent', 'save', '새 만남 의사는 등록할 수 없어요. 기존 의사는 일시중지하거나 삭제할 수 있어요.', { input: {} }],
  ['v7_discovery', 'search', '새 친구 탐색은 종료됐어요.', {}],
  ['group_recruitment', 'list', '공개 모집 목록은 종료됐어요.', {}],
  ['lightning_write', 'create', '새 번개약속은 만들거나 바꿀 수 없어요. 기존 약속 응답과 취소는 계속 할 수 있어요.', {}],
  ['lightning_read', 'venues', '번개약속 초대 대상 조회는 종료됐어요.', {}],
  ['social_story', 'set', '새 스토리는 올릴 수 없어요. 기존 스토리는 삭제할 수 있어요.', { text: '검증', scope: 'new' }],
  ['group_experience_write', 'availability_set', '가능 시간 등록은 종료됐어요. 등록 해제는 계속 할 수 있어요.', {}],
  ['v7_market', 'wait', '대기 등록은 종료됐어요. 기존 대기는 철회할 수 있어요.',
    { region: 'seoul-northwest', activity: 'coffee', slot: 'weekend' }],
  ['experience_catalog', 'feed', '놀거리 목록은 종료됐어요. 저장한 활동 상세는 계속 확인할 수 있어요.',
    { section: 'event' }],
]) {
  const { error } = await actor.rpc(rpc, { action, body: body ?? { id: '40000000-0000-4000-8000-000000000010' } });
  assert.equal(error?.code, 'P0001');
  assert.equal(error?.message, message);
}
console.log('PASS retired actions rejected through authenticated PostgREST');

psql(`
  -- A real-looking address with the word "test" must not count as provenance.
  insert into auth.users(id,email,aud,role) values ('${mixed}','human-test@example.com','authenticated','authenticated');
  insert into public.private_user_data(user_id,status) values ('${mixed}','ACTIVE');
  insert into public.profiles(user_id,nickname,gender,region,photo_path,bio)
    values ('${mixed}','보존 검증','미공개','마포구','fixture:protected','');
  insert into public.groups(id,creator,name,description) values ('42800000-0000-4000-8000-000000000001','${fixture(30)}','실제 사용자와 혼합','보존할 혼합 그룹');
  insert into public.group_members(group_id,user_id,joined_at) values
    ('42800000-0000-4000-8000-000000000001','${mixed}',now());
  update public.profiles set photo_path='${photo}' where user_id='${fixture(2)}';
`);
const uploaded = await storage.from('profile-photos').upload(photo, Buffer.from([255, 216, 255, 217]), { contentType: 'image/jpeg' });
assert.ifError(uploaded.error);
psql(`update storage.objects set owner_id='${fixture(2)}' where name='${photo}';`);

const dry = JSON.parse(clean([]));
assert.deepEqual(dry.accounts, [1, 2, 3, 4].map(fixture));
assert.deepEqual(dry.protected, [{ id: fixture(30), reasons: ['unverified account', 'unverified private profile', 'unverified profile'] }]);
assert.equal(dry.storage.length, 1);
assert.equal(psql('select count(*) from auth.users'), '6');
assert.equal(psql('select count(*) from storage.objects'), '1');

const liveReceipt = psql(`update public.payment_transactions set provider='portone_v2'
  where id=(select id from public.payment_transactions order by id limit 1) returning id;`);
try {
  const guarded = JSON.parse(clean(['--apply']).split('\n삭제 대상 없음')[0]);
  assert.deepEqual(guarded.accounts, []);
  assert.ok(guarded.protected.some(({ reasons }) => reasons.includes('non-mock payment')));
  assert.equal(psql(`select count(*) from public.payment_transactions where provider='portone_v2'`), '1');
} finally {
  psql(`update public.payment_transactions set provider='mock' where id='${liveReceipt}';`);
}

const result = clean(['--apply']);
const backup = result.match(/^복구 백업 경로 (.+)$/m)?.[1];
assert.ok(backup);
try {
  assert.match(result, /스토리지 삭제 1건/);
  const deleted = JSON.parse(result.match(/^\{"deleted".*\}$/m)[0]).deleted;
  const manifest = JSON.parse(readFileSync(backup + '/manifest.json', 'utf8'));
  assert.equal(manifest.phase, 'complete');
  assert.equal(manifest.plan.tables['auth.users'], 4);
  assert.deepEqual(deleted, manifest.plan.tables);
  assert.equal(psql('select count(*) from auth.users'), '2');
  assert.equal(psql('select count(*) from public.payment_transactions'), '0');
  assert.equal(psql("select count(*) from public.groups where id='42800000-0000-4000-8000-000000000001'"), '1');
  assert.equal(psql('select count(*) from storage.objects'), '0');
  assert.match(clean(['--apply']), /삭제 대상 없음/);
  assert.match(clean(['--apply', '--resume', backup]), /이미 완료/);

  const replacement = await storage.from('profile-photos').upload(photo, Buffer.from([1, 2, 3]), { contentType: 'image/jpeg' });
  assert.ifError(replacement.error);
  const interrupted = spawnSync(process.execPath, cleanupArgs(['--apply', '--restore', backup]), { encoding: 'utf8' });
  assert.equal(interrupted.status, 1);
  assert.match(interrupted.stderr, /복구할 스토리지 경로에 다른 객체가 있습니다/);
  assert.equal(JSON.parse(readFileSync(backup + '/manifest.json', 'utf8')).phase, 'restoring');
  const retained = await storage.from('profile-photos').download(photo);
  assert.ifError(retained.error);
  assert.deepEqual(Buffer.from(await retained.data.arrayBuffer()), Buffer.from([1, 2, 3]));
  const cleared = await storage.from('profile-photos').remove([photo]);
  assert.ifError(cleared.error);

  assert.match(clean(['--apply', '--restore', backup]), /백업 복구를 완료/);
  assert.match(clean(['--apply', '--restore', backup]), /이미 복구/);
  assert.equal(psql('select count(*) from auth.users'), '6');
  assert.equal(psql('select count(*) from public.payment_transactions'), '7');
  const recovered = await storage.from('profile-photos').download(photo);
  assert.ifError(recovered.error);
  assert.deepEqual(Buffer.from(await recovered.data.arrayBuffer()), Buffer.from([255, 216, 255, 217]));
  const total = Object.values(deleted).reduce((sum, count) => sum + count, 0);
  console.log(`PASS cleanup default read-only, 4 fixtures and ${total} DB rows, 1 object; mixed group and live receipt retained; DB and interrupted Storage restore, apply and resume idempotence`);
} finally {
  rmSync(backup, { recursive: true, force: true });
}
