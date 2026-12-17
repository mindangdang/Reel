import assert from 'node:assert/strict';
import { execFile, execFileSync } from 'node:child_process';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';

const { pgEnv: env } = verifiedTestStack();
const args = ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'];
const run = (input) => execFileSync('psql', args, { input, env, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'] }).trim();
const uid = (slot) => '10000000-0000-4000-8000-' + String(slot).padStart(12, '0');
const quote = (value) => "'" + String(value).replaceAll("'", "''") + "'";
const as = (slot, sql) => `begin; set local role authenticated; set local request.jwt.claim.sub=${quote(uid(slot))}; ${sql}; commit;`;
const call = (slot, action, body = {}) =>
  as(slot, `select public.v15_team_onboarding(${quote(action)},${quote(JSON.stringify(body))})`);
const rpc = (slot, action, body) => JSON.parse(run(call(slot, action, body)));
const denied = (input, message) => assert.throws(() => run(input), (error) => String(error.stderr).includes(message));
const preview = (token) => JSON.parse(run(`begin; set local role anon; select public.v15_team_invite_preview(${quote(token)}); commit;`));
const previewAs = (slot, token) => JSON.parse(run(as(slot, `select public.v15_team_invite_preview(${quote(token)})`)));
const concurrent = (input) => new Promise((resolve) => {
  const child = execFile('psql', args, { env }, (error, stdout) => resolve({ error, output: stdout.trim() }));
  child.stdin.end(input);
});

run("do $$begin assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization); end$$;");
assert.equal(rpc(2, 'status').enabled, false);
denied(call(2, 'invite'), '친구 연결을 사용할 수 없어요.');
run('update app_private.v15_matching_policy set enabled=true;');
assert.deepEqual(rpc(2, 'status'), { enabled: true, complete: false, setupFinished: false, invites: [], friends: [] });
assert.equal(run('select app_private.v15_team_eligible(gen_random_uuid())'), 'f');
denied(as(2, 'select * from app_private.v15_team_onboarding_links'), 'permission denied');
denied(as(2, "select public.socialing('solo','{}')"), '친구');
denied(call(99, 'invite'), '본인인증');

const declined = rpc(2, 'invite');
assert.match(declined.token, /^[a-f0-9]{64}$/);
assert.deepEqual(Object.keys(preview(declined.token)).sort(), ['expiresAt', 'state']);
assert.equal(preview(declined.token).state, 'valid');
assert.equal(previewAs(2, declined.token).state, 'self');
assert.equal(previewAs(3, declined.token).state, 'valid');
assert.deepEqual(preview('0'.repeat(64)), { state: 'unavailable' });
denied(call(2, 'accept', { token: declined.token }), '내가 수락할 수 없어요');
assert.equal(rpc(3, 'decline', { token: declined.token }).complete, false);
assert.equal(rpc(2, 'status').invites[0].state, 'DECLINED');
assert.deepEqual(preview(declined.token), { state: 'consumed' });
denied(call(4, 'accept', { token: declined.token }), '이미 응답이 끝난');

const expired = rpc(2, 'invite');
run(`update app_private.v15_team_onboarding_invites set expires_at=app_private.clock()-interval '1 minute'
  where id=${quote(expired.invites[0].id)};`);
assert.equal(rpc(2, 'status').invites[0].state, 'EXPIRED');
assert.deepEqual(preview(expired.token), { state: 'expired' });
denied(call(3, 'accept', { token: expired.token }), '응답 기한이 지난');

const cancelled = rpc(2, 'invite');
const outsider = rpc(4, 'cancel', { id: cancelled.invites[0].id });
assert.equal(outsider.invites.length, 0);
assert.equal(preview(cancelled.token).state, 'valid');
assert.equal(rpc(2, 'cancel', { id: cancelled.invites[0].id }).invites[0].state, 'CANCELLED');
assert.deepEqual(preview(cancelled.token), { state: 'cancelled' });
denied(call(3, 'accept', { token: cancelled.token }), '취소한 친구 초대장');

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
assert.equal(rpc(2, 'status').setupFinished, true);
assert.equal(rpc(winner, 'status').setupFinished, true);
assert.equal(rpc(loser, 'status').setupFinished, false);
denied(as(2, 'select * from app_private.v172_team_setup'), 'permission denied');
const eligible = () => run(`select app_private.v15_team_eligible(${quote(team)});`);
assert.equal(eligible(), 't');
assert.equal(rpc(loser, 'disconnect', { id: uid(2) }).complete, false);
assert.equal(eligible(), 't');
run(`insert into public.user_blocks(blocker,blocked) values(${quote(uid(2))},${quote(uid(winner))});`);
assert.equal(eligible(), 'f');
assert.equal(rpc(2, 'status').complete, false);
run(`delete from public.user_blocks where (blocker,blocked)=(${quote(uid(2))},${quote(uid(winner))});`);
const disconnected = rpc(2, 'disconnect', { id: uid(winner) });
assert.equal(disconnected.complete, false);
assert.equal(disconnected.setupFinished, true);
assert.equal(eligible(), 'f');
assert.equal(run(`select state from app_private.socialing_units where id=${quote(team)};`), 'ACCEPTED');
const retry = rpc(2, 'invite');
assert.equal(rpc(winner, 'accept', { token: retry.token }).complete, true);
assert.equal(eligible(), 't');
assert.equal(run("select count(*) from app_private.friend_points where reason='v15_welcome'"), '2');
// A blocked pair collapses into the generic unavailable state/message so the
// preview never reveals the safety relationship to the token holder.
run(`insert into public.user_blocks(blocker,blocked) values(${quote(uid(2))},${quote(uid(winner))});`);
const blockedInvite = rpc(2, 'invite');
assert.equal(preview(blockedInvite.token).state, 'valid');
assert.deepEqual(previewAs(winner, blockedInvite.token), { state: 'unavailable' });
denied(call(winner, 'accept', { token: blockedInvite.token }), '이 친구 초대장을 사용할 수 없어요.');
run(`delete from public.user_blocks where (blocker,blocked)=(${quote(uid(2))},${quote(uid(winner))});`);
console.log('PASS V15 verified friend gate, invitation lifecycle, concurrent acceptance, blocks, record preservation and one welcome credit per member');
