import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync, realpathSync } from 'node:fs';
import { relative } from 'node:path';
import { projectRoot } from '../../../scripts/local-db.mjs';
import { stackEnvironment } from '../../../scripts/local-env.mjs';

const mode = process.argv[2];
const prefix = 'DONGNE_E2E';
const setting = (key) => process.env[prefix + '_' + key];
const workdir = realpathSync(setting('STACK_DIR'));
const apiPort = setting('API_PORT');
const dbPort = setting('DB_PORT');
assert.ok(relative(projectRoot, workdir).startsWith('..'));
assert.deepEqual([apiPort, dbPort], ['61641', '61642']);
const url = new URL(stackEnvironment({ workdir, apiPort, dbPort }).DB_URL);
const env = { ...process.env, PGHOST: url.hostname, PGPORT: url.port, PGUSER: decodeURIComponent(url.username),
  PGPASSWORD: decodeURIComponent(url.password), PGDATABASE: url.pathname.slice(1) };
const args = ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'];
const run = (input, quiet = false) => execFileSync('psql', args, {
  input, env, encoding: 'utf8', stdio: ['pipe', 'pipe', quiet ? 'pipe' : 'inherit'],
}).trim();
const quote = (value) => "'" + String(value).replaceAll("'", "''") + "'";
const guard = "do $$begin assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization), 'Disposable fixtures required'; end$$;";
run(guard);
if (mode === 'browser-first-followup') {
  const activity = run(`select established_activity from app_private.friend_group_engagement
    where established_activity is not null order by established_at desc limit 1;`);
  assert.match(activity, /^[a-f\d-]{36}$/);
  run(`update app_private.runtime set test_now=(select ends_at+interval '1 second'
    from app_private.v7_proposals where id=${quote(activity)});`);
} else if (mode === 'browser-checkin-clock') {
  const detail = run(`select jsonb_build_object('latitude',extensions.st_y(v.point::extensions.geometry),
    'longitude',extensions.st_x(v.point::extensions.geometry),'starts',p.starts_at)
    from app_private.v7_proposals p join app_private.v7_venues v on p.venue=v.id
    where p.friend_activity is not null and p.status='CONFIRMED' order by p.created_at desc limit 1;`);
  const coordinates = JSON.parse(detail);
  run(`update app_private.runtime set test_now=${quote(coordinates.starts)}::timestamptz;`);
  console.log(JSON.stringify({ latitude: coordinates.latitude, longitude: coordinates.longitude }));
} else if (mode === 'browser-socialing-program') {
  const fixture = readFileSync(new URL('../../../infrastructure/supabase/fixtures/demo/socialing.sql', import.meta.url), 'utf8');
  run(`begin; set local dongne.demo_stack_id='${'0'.repeat(64)}'; ${fixture} commit;`);
  const cohort = '62000000-0000-4000-8000-000000000001';
  const viewer = run(`select user_id from public.profiles where nickname=${quote(process.argv[3])};`);
  assert.match(viewer, /^[a-f0-9-]{36}$/);
  const board = JSON.parse(run(`begin; set local role authenticated; set local request.jwt.claim.sub=${quote(viewer)};
    select public.activity_connections('board', jsonb_build_object('scope','program','context',${quote(cohort)})); commit;`));
  assert.equal(board.open, true);
  assert.equal(board.recommended.length, 4);
  assert.equal(new Set(board.recommended.map((person) => person.id)).size, 4);
  assert.ok(board.recommended.every((person) => person.id !== viewer && person.reason));
  for (const buckets of Object.values(board.demoComposition)) {
    assert.equal(buckets.reduce((sum, item) => sum + item.count, 0), 100);
    assert.ok(buckets.some((item) => item.label === '미공개'));
  }
  console.log(cohort);
} else if (mode === 'browser-socialing-report') {
  const [reporter, target] = process.argv.slice(3);
  assert.equal(run(`select count(*) from public.reports r
    join public.profiles sender on sender.user_id=r.reporter
    join public.profiles recipient on recipient.user_id=r.target_user
    where sender.nickname=${quote(reporter)} and recipient.nickname=${quote(target)} and r.status='OPEN'
      and r.reason='[불쾌한 언행] 격리 체험에서 확인한 신고입니다.';`), '1');
} else if (mode === 'browser-socialing-match') {
  console.log(run(`${guard} select app_private.socialing_match_batch();`));
} else if (mode === 'browser-socialing-room') {
  console.log(run(`${guard} select m.room from app_private.friend_group_matches m
    join app_private.socialing_matches s on s.match=m.id and s.refined
    where m.state='ACTIVE' order by m.expires_at desc limit 1;`));
} else {
  throw new Error('Unknown socialing browser step');
}
