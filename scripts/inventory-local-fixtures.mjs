import { execFileSync } from 'node:child_process';
import { stackConnection } from './local-env.mjs';

const { env, identity } = stackConnection();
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
  'taggedPrograms',(select count(*) from app_private.experience_programs where fixture),
  'taggedSuppliers',(select count(*) from app_private.v82_partners where fixture),
  'taggedBenefits',(select count(*) from app_private.socialing_benefits where fixture),
  'groupsWithUnverifiedMembers',(select coalesce(jsonb_agg(group_id order by group_id),'[]') from mixed_groups),
  'storageObjectCounts',(select coalesce(jsonb_object_agg(bucket_id,total),'{}')
    from (select bucket_id,count(*) total from storage.objects group by bucket_id) buckets)
);
rollback;
`,
});
console.log(JSON.stringify({ stackId: identity.id, ...JSON.parse(inventory) }, null, 2));
