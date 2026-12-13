import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, readFileSync, realpathSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { projectRoot } from './local-db.mjs';
import { stackConnection } from './local-env.mjs';

const [selection, ...extra] = process.argv.slice(2);
if (extra.length || (selection !== undefined && selection !== '--previous-demo')) {
  throw new Error('Usage: node scripts/inventory-local-fixtures.mjs [--previous-demo]');
}

function previousDemoConnection() {
  const fingerprint = createHash('sha256').update(projectRoot + '\0socialing-v13.1').digest('hex').slice(0, 12);
  const root = join(realpathSync(homedir()), '.find-friend-demo-' + fingerprint);
  const owner = join(root, 'owner');
  const workdir = join(root, 'infrastructure');
  if (!existsSync(owner) || !existsSync(workdir)) throw new Error('이 저장소의 이전 체험 스택을 찾지 못했습니다.');
  if (realpathSync(owner) !== owner || readFileSync(owner, 'utf8') !== projectRoot || realpathSync(workdir) !== workdir) {
    throw new Error('이전 체험 스택의 저장소 소유 표식이 일치하지 않습니다.');
  }
  const stack = stackConnection({ workdir, apiPort: '61851', dbPort: '61852' });
  if (stack.identity.project_root !== workdir || stack.identity.name !== 'default') {
    throw new Error('이전 체험 스택의 식별자가 일치하지 않습니다.');
  }
  return stack;
}

const { env, identity } = selection === '--previous-demo' ? previousDemoConnection() : stackConnection();
const url = new URL(env.DB_URL);
const inventory = execFileSync('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1'], {
  encoding: 'utf8', stdio: ['pipe', 'pipe', 'inherit'],
  env: { ...process.env, PGHOST: url.hostname, PGPORT: url.port, PGDATABASE: url.pathname.slice(1),
    PGUSER: decodeURIComponent(url.username), PGPASSWORD: decodeURIComponent(url.password) },
  input: `
begin read only;
with seeded as (
  select u.id
  from auth.users u join public.identity_verifications v on v.user_id=u.id and v.provider='mock'
  join public.face_verifications f on f.user_id=u.id and f.provider='mock'
  cross join lateral (select substring(v.reference from '^(?:seed|demo)-identity-([0-9]{1,3})$') as slot) n
  where n.slot is not null
    and u.id::text='10000000-0000-4000-8000-'||lpad(n.slot,12,'0')
    and (u.email='neighbor'||lpad(n.slot,2,'0')||'@example.invalid'
      or (u.email is null and v.reference='demo-identity-'||n.slot))
    and f.reference=replace(v.reference,'-identity-','-face-')
), mixed_groups as (
  select distinct m.group_id from public.group_members m join seeded s on s.id=m.user_id
  where exists(select 1 from public.group_members other where other.group_id=m.group_id
    and not exists(select 1 from seeded candidate where candidate.id=other.user_id))
)
select jsonb_build_object(
  'confirmedAccountIds',(select coalesce(jsonb_agg(id order by id),'[]') from seeded),
  'historicalSeedGroup',(select count(*) from public.groups g join seeded s on s.id=g.creator
    where g.id='20000000-0000-4000-8000-000000000004'),
  'historicalSeedMeeting',(select count(*) from public.meetings m join seeded s on s.id=m.proposer
    where m.id='30000000-0000-4000-8000-000000000004'),
  'historicalSeedActivity',(select count(*) from app_private.activities
    where (id,source_id,external_id)=('40000000-0000-4000-8000-000000000010','local-fixture','winter-local-event')),
  'seededMockTransactions',(select count(*) from public.payment_transactions t
    join public.deposits d on d.id=t.deposit_id join seeded s on s.id=d.user_id where t.provider='mock'),
  'paymentLedgerRowsRequiringReview',(select count(*) from app_private.v12_payments p
    join seeded s on s.id=p.person where p.channel_mode='LIVE'),
  'taggedPrograms',(select count(*) from app_private.experience_programs where fixture),
  'taggedProgramsWithUnverifiedMembers',(select count(distinct p.id) from app_private.experience_programs p
    join app_private.experience_cohorts c on c.program=p.id join app_private.experience_members m on m.cohort=c.id
    where p.fixture and not exists(select 1 from seeded s where s.id=m.uid)),
  'intentFixtures',(select count(*) from app_private.user_intents i join seeded s on s.id=i.user_id
    where i.id between '62000000-0000-4000-8000-000000000001' and '62000000-0000-4000-8000-000000000005'),
  'taggedSuppliers',(select count(*) from app_private.v82_partners where fixture),
  'taggedBenefits',(select count(*) from app_private.socialing_benefits where fixture),
  'groupsWithUnverifiedMembers',(select coalesce(jsonb_agg(group_id order by group_id),'[]') from mixed_groups),
  'storageObjectCounts',(select coalesce(jsonb_object_agg(bucket_id,total),'{}')
    from (select bucket_id,count(*) total from storage.objects group by bucket_id) buckets)
);
rollback;
`,
});
console.log(JSON.stringify({ environment: selection ? 'previous-demo' : 'development', stackId: identity.id,
  ...JSON.parse(inventory) }, null, 2));
