import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { realpathSync } from 'node:fs';
import { relative } from 'node:path';
import { projectRoot } from '../../../scripts/local-db.mjs';
import { stackEnvironment } from '../../../scripts/local-env.mjs';

const workdir = realpathSync(process.env.DONGNE_TEST_STACK_DIR);
const [apiPort, dbPort] = [process.env.DONGNE_TEST_API_PORT, process.env.DONGNE_TEST_DB_PORT];
assert.ok(relative(projectRoot, workdir).startsWith('..'));
assert.deepEqual([apiPort, dbPort], [process.env.DONGNE_TEST_API_PORT, process.env.DONGNE_TEST_DB_PORT]);
const db = new URL(stackEnvironment({ workdir, apiPort, dbPort }).DB_URL);
assert.ok(['localhost', '127.0.0.1', '[::1]'].includes(db.hostname));
assert.equal(db.port, dbPort);
const pg = { ...process.env, PGHOST: db.hostname, PGPORT: db.port,
  PGUSER: decodeURIComponent(db.username), PGPASSWORD: decodeURIComponent(db.password), PGDATABASE: db.pathname.slice(1) };
const uid = (n) => '10000000-0000-4000-8000-' + String(n).padStart(12, '0');
const room = '20000000-0000-4000-8000-000000000004';
const required = 'f1600016-0000-4000-8000-000000000009';
const token = 'ExponentPushToken[synthetic-only]';
const quote = (value) => "'" + String(value).replaceAll("'", "''") + "'";
function sql(input) {
  try {
    return execFileSync('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'], {
      input, env: pg, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'],
    }).trim();
  } catch (error) {
    throw new Error(error.stderr?.trim() || error.message);
  }
}

const asUser = (person, statement) => sql(
  "set request.jwt.claim.sub=" + quote(uid(person)) + '; set role authenticated; ' + statement,
);
const worker = (statement) => sql('set role service_role; ' + statement);
const prefs = (person, action, body = {}) => JSON.parse(asUser(person,
  'select public.group_notification_preferences(' + quote(action) + ',' + quote(JSON.stringify({ room, ...body })) + ');'));
const send = (text) => JSON.parse(asUser(1, "select public.app_command('send_message'," + quote(JSON.stringify({ groupId: room, text })) + ');'));
const advance = (delta) => sql('update app_private.runtime set test_now=test_now+' + quote(delta) + '::interval;');
const claim = () => JSON.parse(worker('select public.claim_push();'));
const guard = ({ id, attempt }) => JSON.parse(worker(
  'select public.guard_v16_group_push(' + quote(JSON.stringify([{ id, attempt }])) + ');'));
const finish = ({ id, attempt }) => worker(
  'select public.finish_push(' + quote(JSON.stringify([{ id, attempt }])) + ');');

sql(`
do $$begin assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization); end$$;
update app_private.runtime set test_now=date_trunc('minute',statement_timestamp())+interval '3 minutes';
insert into public.device_tokens(token,user_id,created_at) values('${token}','${uid(2)}',app_private.clock());
update public.private_user_data set notifications_enabled=true where user_id='${uid(2)}';
`);

assert.equal(sql("select has_function_privilege('authenticated','public.guard_v16_group_push(jsonb)','EXECUTE')"), 'f');
assert.equal(sql("select has_function_privilege('anon','public.group_notification_preferences(text,jsonb)','EXECUTE')"), 'f');
assert.throws(() => prefs(30, 'get'), /현재 그룹의 알림 설정을 열 수 없어요/);
assert.throws(() => prefs(2, 'set', { mode: 'digest', timezone: 'Nonexistent/Timezone' }), /시간대/);
assert.deepEqual(prefs(2, 'get'), { mode: 'realtime', timezone: 'Asia/Seoul', digestHour: 19 });
prefs(3, 'set', { mode: 'off' });
prefs(4, 'set', { mode: 'off' });
send('채팅 소식 하나');
send('채팅 소식 둘');
assert.equal(claim().some((job) => job.optional), false, 'debounced window is not immediately due');
assert.equal(sql('select count(*) from app_private.v16_group_push_jobs'), '1', 'only one realtime job is queued');
assert.equal(sql('select count(*) from app_private.v16_group_push_events'), '2', 'both stable event identities are retained');
assert.equal(sql("select count(*) from public.notifications where title='새 그룹 메시지' and read_at is null and push_processed_at is not null"), '6', 'existing in-app notices remain unread');
advance('1 minute');
const first = claim().find((job) => job.optional);
assert.ok(first);
assert.equal(first.attempt, 1);
assert.deepEqual(first.messages.map(({ to, data }) => [to, data.path]), [[token, '/group/' + room]]);
assert.equal(claim().some((job) => job.optional), false, 'leased row cannot be claimed a second time');
assert.deepEqual(guard(first), [first]);
advance('2 minutes');
const second = claim().find((job) => job.optional);
assert.equal(second.id, first.id, 'expired lease is recovered with the same stable id');
assert.equal(second.attempt, 2);
assert.deepEqual(guard(first), []);
finish(first);
assert.deepEqual(guard(second), [second], 'stale completion cannot release the newer lease');
sql(`update public.private_user_data set notifications_enabled=false where user_id='${uid(2)}';`);
assert.deepEqual(guard(second), [{ ...second, messages: [] }], 'global permission is checked after claim');
finish(second);
assert.deepEqual(guard(second), []);

assert.deepEqual(prefs(2, 'set', { mode: 'digest', timezone: 'America/Los_Angeles', digestHour: 17 }),
  { mode: 'digest', timezone: 'America/Los_Angeles', digestHour: 17 });
sql(`update public.private_user_data set notifications_enabled=true where user_id='${uid(2)}';`);
send('요약에 담을 소식 하나');
send('요약에 담을 소식 둘');
assert.equal(claim().some((job) => job.optional), false, 'digest stays queued until local hour');
assert.equal(sql(`select count(*) from app_private.v16_group_push_jobs where mode='digest'
  and extract(hour from due_at at time zone 'America/Los_Angeles')=17 and due_at>app_private.clock();`), '1');
sql("update app_private.runtime set test_now=(select due_at from app_private.v16_group_push_jobs where mode='digest');");
const digest = claim().find((job) => job.optional);
assert.equal(digest.messages[0].title, '그룹 소셜 알림 요약');
prefs(2, 'set', { mode: 'off' });
assert.deepEqual(guard(digest), [], 'switching off invalidates already claimed jobs');
send('푸시를 끈 뒤 도착한 소식');
assert.equal(sql(`select count(*) from app_private.v16_group_push_jobs where finished_at is null;`), '0');
sql(`insert into public.notifications(id,user_id,title,body,path,created_at)
  values('${required}','${uid(2)}','보증금 반환','합성 필수 안내','/deposit/example',app_private.clock());`);
const mandatory = claim().find((job) => job.id === required);
assert.equal(mandatory.messages[0].to, token, 'group preference cannot suppress the required notice');
finish(mandatory);

prefs(2, 'set', { mode: 'realtime' });
send('조용한 시간 이후 확인할 소식');
advance('1 minute');
sql(`insert into app_private.experience_preferences(user_id,quiet_from,quiet_until)
  select '${uid(2)}',h,mod(h+1,24) from (
    select extract(hour from app_private.clock() at time zone 'Asia/Seoul')::int h
  ) local;`);
assert.equal(claim().some((job) => job.optional), false, 'quiet hours defer the due job');
sql(`delete from app_private.experience_preferences where user_id='${uid(2)}';`);
const blocked = claim().find((job) => job.optional);
assert.ok(blocked.messages.length);
sql(`insert into public.user_blocks(blocker,blocked,created_at)
  values('${uid(2)}','${uid(1)}',app_private.clock());`);
assert.deepEqual(guard(blocked), [{ ...blocked, messages: [] }], 'blocking the author revokes delivery after claim');
finish(blocked);
sql(`delete from public.user_blocks where (blocker,blocked)=('${uid(2)}','${uid(1)}');`);

send('그룹 상태를 다시 확인해야 하는 소식');
advance('1 minute');
const pending = claim().find((job) => job.optional);
assert.ok(pending.messages.length);
sql(`update public.group_members set left_at=app_private.clock() where (group_id,user_id)=('${room}','${uid(2)}');`);
assert.deepEqual(guard(pending), [{ ...pending, messages: [] }], 'leaving the group revokes delivery after claim');
assert.throws(() => prefs(2, 'get'), /현재 그룹의 알림 설정을 열 수 없어요/);
finish(pending);
sql('update app_private.runtime set test_now=null;');
console.log('V16 group social push verifies local digest, debounce, off, quiet hours, lease recovery, permissions, safety, and required inbox delivery.');
