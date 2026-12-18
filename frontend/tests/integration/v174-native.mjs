import assert from 'node:assert/strict';
import { verifyContract } from '../../../contracts/native/verify.mjs';
import { execFile, execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';

const { pgEnv } = verifiedTestStack();
const args = ['-XqAt', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose'];
const run = (input) => execFileSync('psql', args, { input, env: pgEnv, encoding: 'utf8', stdio: ['pipe','pipe','pipe'] }).trim();
const user = (n) => '10000000-0000-4000-8000-' + String(n).padStart(12,'0');
const quote = (value) => "'" + String(value).replaceAll("'", "''") + "'";
const sql = (actor, rpc, action, body = {}) => `set role authenticated;
  set request.jwt.claim.sub=${quote(user(actor))}; select public.${rpc}(${quote(action)},${quote(JSON.stringify(body))});`;
const call = (actor,rpc,action,body) => JSON.parse(run(sql(actor,rpc,action,body)));
const invite = (actor,action,body) => call(actor,'native_team_v1',action,body);
const onboarding = (actor,action,body) => call(actor,'native_onboarding_v1',action,body);
const token = () => randomBytes(32).toString('hex');
const rejects = (operation, pattern) => assert.throws(operation, (error) => pattern.test(error.stderr));
const parallel = (query) => new Promise((resolve) => {
  execFile('psql', args, { env: pgEnv }, (error, stdout) => resolve(error ?? JSON.parse(stdout.trim()))).stdin.end(query);
});
const catalog = JSON.parse(run('select public.interest_catalog_v1();'));
verifyContract('catalog',catalog);
const entries = catalog.categories.flatMap(({ items }) => items);
assert.equal(catalog.version, 1);
assert.equal(catalog.categories.length, 12);
assert.equal(new Set(entries).size, 178);
for (const legacy of ['coffee','walk','photo','book','run','show','food','movie','music','game']) assert.ok(entries.includes(legacy));

run(`insert into public.user_interests values('${user(1)}','homecafe'),('${user(30)}','coffee');`);
const popularity = JSON.parse(run(`set role authenticated; set request.jwt.claim.sub='${user(1)}'; select public.interest_popularity_v1();`));
verifyContract('popularity',popularity);
assert.deepEqual(popularity.items.find((item) => item.id==='homecafe'), { id: 'homecafe', count: null });
assert.equal(popularity.items.find((item) => item.id==='coffee').count, 5);
assert.equal(onboarding(1,'status').active, true);
const initialPoint = run(`select point::text from public.user_locations where user_id='${user(1)}';`);
assert.equal(onboarding(1,'region',{region:'종로구'}).hasCurrentLocation, true);
assert.equal(run(`select point::text from public.user_locations where user_id='${user(1)}';`), initialPoint);
rejects(() => onboarding(1,'region',{region:'종로구',lat:37,lon:127}), /22023/);
const profile = { nickname:'  사람   이름 ', gender:(onboarding(1,'status').profile.gender==='undisclosed' ? 'other' : onboarding(1,'status').profile.gender), bio:'  한글 Cafe\u0301 👩‍💻 산책 ', interests:['coffee','photo','homecafe','camping'] };
const stored = onboarding(1,'finish',profile);
verifyContract('onboarding',stored);
assert.equal(stored.profile.nickname,'사람 이름');
assert.equal(stored.profile.bio,'한글 Café 👩‍💻 산책');
assert.deepEqual(onboarding(1,'finish',profile), stored);
assert.equal(onboarding(1,'finish',{...profile,bio:'가'.repeat(100)}).profile.bio.length,100);
rejects(() => onboarding(1,'finish',{ ...profile,gender:profile.gender==='female' ? 'male' : 'female' }), /PT409.*Gender is fixed/);
const privateExtras = { height:170, mbti:'ENFP', traits:['curious'], job:'  연구   개발 ', pets:'often', texting:'sometimes', weekend:'none' };
const savedExtras = onboarding(1,'extras',privateExtras);
verifyContract('onboarding',savedExtras);
assert.deepEqual(savedExtras.extras,{...privateExtras,job:'연구 개발'});
rejects(() => onboarding(1,'extras',{pets:'invalid'}), /22023.*Invalid optional profile/);
assert.equal(onboarding(2,'status').extras,null);
rejects(() => onboarding(1,'extras',{instagram:'unapproved'}), /22023.*Invalid optional profile/);

for (const bio of ['\u200b'.repeat(5),'a'.repeat(101),'짧아요']) {
  rejects(() => onboarding(1,'finish',{...profile,bio}), /22023.*Invalid profile/);
}
for (const interests of [['photo','photo','coffee'],['photo','coffee','unregistered'],['photo']]) {
  rejects(() => onboarding(1,'finish',{...profile,interests}), /22023.*Invalid interests/);
}
call(1,'app_command','save_profile',{ nickname:'레거시', gender:({male:'남성',female:'여성',other:'기타'})[profile.gender], bio:'레거시 편집', interests:['coffee','photo'] });
assert.deepEqual(onboarding(1,'status').profile.interests, ['camping','coffee','homecafe','photo']);
run(`update public.private_user_data set face_at=null where user_id='${user(4)}';`);
rejects(() => onboarding(4,'finish',{...profile,faceVerified:true,phoneVerified:true}), /PT409.*Verification required/);

run('update app_private.v15_matching_policy set enabled=true;');
const first = token();
const second = token();
const old = token();
const issued = invite(1,'issue',{ token:first });
verifyContract('issued',issued);
assert.equal(invite(1,'issue',{ token:first }).issuedInviteId,issued.issuedInviteId);
const replace = invite(1,'issue',{ token:old });
invite(1,'reissue',{ id:replace.issuedInviteId, token:second });
assert.deepEqual(invite(1,'status').invites.map((entry) => entry.state).sort(),['CANCELLED','PENDING','PENDING']);
rejects(() => invite(2,'accept',{ token:old }), /PT410.*Invitation cancelled/);
rejects(() => invite(1,'accept',{ token:first }), /PT404.*Invitation unavailable/);
const cross = token();
invite(2,'issue',{ token:cross });
const results = await Promise.all([
  parallel(sql(2,'native_team_v1','accept',{token:first})),
  parallel(sql(3,'native_team_v1','accept',{token:second})),
]);
assert.equal(results.filter((r) => r instanceof Error).length,1);
const winner = results[0] instanceof Error ? 3 : 2;
const accepted = winner === 2 ? first : second;
const rejected = winner === 2 ? second : first;
const loser = winner === 2 ? 3 : 2;
const recovered = invite(winner,'accept',{token:accepted});
verifyContract('accepted',recovered);
assert.equal(recovered.duplicate,true);
assert.equal(invite(1,'status').team.partnerId,user(winner));
assert.equal(run('select count(*) from app_private.native_team_members;'),'2');
rejects(() => invite(1,'accept',{token:cross}), /PT410|PT409/);
assert.equal(run(`select count(*) from app_private.v15_team_onboarding_invites where onboarding_team and state='ACCEPTED';`),'1');
rejects(() => invite(loser,'accept',{token:rejected}), /PT410/);
rejects(() => invite(loser,'accept',{token:accepted}), /PT409.*Invitation consumed/);
const welcomeCount = () => run("select count(*) from app_private.friend_points where reason='v15_welcome';");
const credits = welcomeCount();
invite(winner,'accept',{token:accepted});
assert.equal(welcomeCount(),credits);
invite(winner,'withdraw');
assert.equal(run('select count(*) from app_private.native_team_members;'),'0');

const expired = token();
const expiring = invite(1,'issue',{token:expired});
run(`update app_private.v15_team_onboarding_invites set expires_at=app_private.clock()-interval '1 second' where id='${expiring.issuedInviteId}';`);
rejects(() => invite(loser,'accept',{token:expired}), /PT410.*Invitation expired/);
const blocked = token();
invite(1,'issue',{token:blocked});
run(`insert into public.user_blocks(blocker,blocked) values('${user(loser)}','${user(1)}');`);
rejects(() => invite(loser,'accept',{token:blocked}), /PT404.*Invitation unavailable/);
run(`delete from public.user_blocks where (blocker,blocked)=('${user(loser)}','${user(1)}');`);
const nativeLink = token();
invite(1,'issue',{token:nativeLink});
const legacy = call(1,'v15_team_onboarding','invite');
assert.ok(legacy.token && legacy.token!==nativeLink);
assert.equal(call(loser,'v15_team_onboarding','accept',{token:nativeLink}).complete,true);
assert.equal(invite(1,'status').team.partnerId,user(loser));
const ordinary = invite(30,'accept',{token:legacy.token});
assert.equal(ordinary.team,null);
assert.equal(invite(30,'accept',{token:legacy.token}).duplicate,true);
assert.equal(call(30,'v15_team_onboarding','status').complete,true);
assert.equal(run('select count(*) from app_private.native_team_members;'),'2');

call(loser,'app_command','delete_request',{});
assert.equal(invite(1,'status').team,null);
assert.equal(run('select count(*) from app_private.native_team_members;'),'0');
const cancelled = token();
const cancelledId = invite(1,'issue',{token:cancelled}).issuedInviteId;
invite(1,'cancel',{id:cancelledId});
rejects(() => invite(winner,'accept',{token:cancelled}), /PT410.*Invitation cancelled/);
const pending = token();
invite(winner,'issue',{token:pending});
for (const actor of [1,30]) call(actor,'app_command','set_location',{region:'마포구',lat:37.556,lon:126.912});
call(1,'socialing','start_team',{peer:user(30),activity:'boardgame',district:'마포구',purpose:'friend'});
rejects(() => invite(1,'accept',{token:pending}), /PT409.*A team already exists/);
assert.equal(run('select count(*) from app_private.native_team_members;'),'0');

console.log('PASS native catalog, popularity privacy, Unicode, progress, legacy save and first committed invitation');
