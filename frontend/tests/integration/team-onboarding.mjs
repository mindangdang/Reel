import assert from 'node:assert/strict';
import { execFile, execFileSync } from 'node:child_process';
import { realpathSync } from 'node:fs';
import { relative } from 'node:path';
import { projectRoot } from '../../../scripts/local-db.mjs';
import { stackEnvironment } from '../../../scripts/local-env.mjs';

const workdir = realpathSync(process.env.DONGNE_TEST_STACK_DIR);
const [apiPort, dbPort] = [process.env.DONGNE_TEST_API_PORT, process.env.DONGNE_TEST_DB_PORT];
assert.ok(relative(projectRoot, workdir).startsWith('..'));
assert.deepEqual([apiPort, dbPort], [process.env.DONGNE_TEST_API_PORT, process.env.DONGNE_TEST_DB_PORT]);
const url = new URL(stackEnvironment({ workdir, apiPort, dbPort }).DB_URL);
const env = { ...process.env, PGHOST: url.hostname, PGPORT: url.port, PGUSER: decodeURIComponent(url.username),
  PGPASSWORD: decodeURIComponent(url.password), PGDATABASE: url.pathname.slice(1) };
const args = ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'];
const run = (input) => execFileSync('psql', args, { input, env, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'] }).trim();
const uid = (slot) => '10000000-0000-4000-8000-' + String(slot).padStart(12, '0');
const quote = (value) => "'" + String(value).replaceAll("'", "''") + "'";
const as = (slot, sql) => `begin; set local role authenticated; set local request.jwt.claim.sub=${quote(uid(slot))}; ${sql}; commit;`;
const call = (slot, action, body = {}) =>
  as(slot, `select public.v15_team_onboarding(${quote(action)},${quote(JSON.stringify(body))})`);
const rpc = (slot, action, body) => JSON.parse(run(call(slot, action, body)));
const denied = (input, message) => assert.throws(() => run(input), (error) => String(error.stderr).includes(message));
const preview = (token) => run(`begin; set local role anon; select public.v15_team_invite_preview(${quote(token)}); commit;`);
const concurrent = (input) => new Promise((resolve) => {
  const child = execFile('psql', args, { env }, (error, stdout) => resolve({ error, output: stdout.trim() }));
  child.stdin.end(input);
});

run("do $$begin assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization); end$$;");
assert.equal(rpc(2, 'status').enabled, false);
denied(call(2, 'invite'), '친구 연결을 사용할 수 없어요.');
run('update app_private.v15_matching_policy set enabled=true;');
assert.deepEqual(rpc(2, 'status'), { enabled: true, complete: false, invites: [], friends: [] });
assert.equal(run('select app_private.v15_team_eligible(gen_random_uuid())'), 'f');
denied(as(2, 'select * from app_private.v15_team_onboarding_links'), 'permission denied');
denied(as(2, "select public.socialing('solo','{}')"), '친구');
denied(call(99, 'invite'), '본인인증');

const declined = rpc(2, 'invite');
assert.match(declined.token, /^[a-f0-9]{64}$/);
assert.deepEqual(Object.keys(JSON.parse(preview(declined.token))), ['expiresAt']);
denied(call(2, 'accept', { token: declined.token }), '초대장을 사용할 수 없어요.');
assert.equal(rpc(3, 'decline', { token: declined.token }).complete, false);
assert.equal(rpc(2, 'status').invites[0].state, 'DECLINED');
assert.equal(preview(declined.token), '');

const expired = rpc(2, 'invite');
run(`update app_private.v15_team_onboarding_invites set expires_at=app_private.clock()-interval '1 minute'
  where id=${quote(expired.invites[0].id)};`);
assert.equal(rpc(2, 'status').invites[0].state, 'EXPIRED');
assert.equal(preview(expired.token), '');
denied(call(3, 'accept', { token: expired.token }), '초대장을 사용할 수 없어요.');

const cancelled = rpc(2, 'invite');
const outsider = rpc(4, 'cancel', { id: cancelled.invites[0].id });
assert.equal(outsider.invites.length, 0);
assert.notEqual(preview(cancelled.token), '');
assert.equal(rpc(2, 'cancel', { id: cancelled.invites[0].id }).invites[0].state, 'CANCELLED');
assert.equal(preview(cancelled.token), '');

const current = rpc(2, 'invite');
const attempts = await Promise.all([3, 4].map((slot) => concurrent(call(slot, 'accept', { token: current.token }))));
assert.equal(attempts.filter(({ error }) => !error).length, 1);
const winner = attempts[0].error ? 4 : 3;
const loser = winner === 3 ? 4 : 3;
assert.equal(rpc(2, 'status').friends[0].id, uid(winner));
assert.equal(rpc(winner, 'accept', { token: current.token }).friends[0].id, uid(2));
assert.equal(rpc(loser, 'status').complete, false);
assert.equal(run("select count(*) from app_private.friend_points where reason='v15_welcome' and delta=100 and synthetic"), '2');

const team = run(`insert into app_private.socialing_units(owner,partner,paired,activity,district,purpose,state,expires_at)
  values(${quote(uid(2))},${quote(uid(winner))},true,'cafe','마포구','friend','ACCEPTED',app_private.clock()+interval '7 days')
  returning id;`);
const eligible = () => run(`select app_private.v15_team_eligible(${quote(team)});`);
assert.equal(eligible(), 't');
assert.equal(rpc(loser, 'disconnect', { id: uid(2) }).complete, false);
assert.equal(eligible(), 't');
run(`insert into public.user_blocks(blocker,blocked) values(${quote(uid(2))},${quote(uid(winner))});`);
assert.equal(eligible(), 'f');
assert.equal(rpc(2, 'status').complete, false);
run(`delete from public.user_blocks where (blocker,blocked)=(${quote(uid(2))},${quote(uid(winner))});`);
assert.equal(rpc(2, 'disconnect', { id: uid(winner) }).complete, false);
assert.equal(eligible(), 'f');
assert.equal(run(`select state from app_private.socialing_units where id=${quote(team)};`), 'ACCEPTED');
const retry = rpc(2, 'invite');
assert.equal(rpc(winner, 'accept', { token: retry.token }).complete, true);
assert.equal(eligible(), 't');
assert.equal(run("select count(*) from app_private.friend_points where reason='v15_welcome'"), '2');
console.log('PASS V15 verified friend gate, invitation lifecycle, concurrent acceptance, blocks, record preservation and one welcome credit per member');
