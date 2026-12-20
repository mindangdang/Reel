-- The launcher only runs this on its disposable Supabase stack.
set search_path = public, extensions;
create temporary view graph_namespaces as
select oid, nspname, nspacl, nspowner
from pg_namespace
where nspname !~ '^pg_' and nspname not in ('information_schema', 'supabase_migrations');

create temporary view graph_members as
select classid, objid, refobjid from pg_depend
where refclassid = 'pg_extension'::regclass and deptype = 'e';

create temporary view graph_relations as
select c.*, n.nspname as schema
from pg_class c join graph_namespaces n on n.oid = c.relnamespace
where c.relkind in ('r','p','f','v','m','i','I','S')
and not exists (select from graph_members m where m.classid = 'pg_class'::regclass and m.objid = c.oid);

create temporary view graph_types as
select t.*, n.nspname as schema
from pg_type t join graph_namespaces n on n.oid = t.typnamespace
where (t.typrelid = 0 or exists (select from pg_class c where c.oid=t.typrelid and c.relkind='c'))
and not (t.typelem <> 0 and t.typcategory = 'A')
and not exists (select from graph_members m where m.classid = 'pg_type'::regclass and m.objid = t.oid);

create temporary view graph_routines as
select p.*, n.nspname as schema
from pg_proc p join graph_namespaces n on n.oid = p.pronamespace
where not exists (select from graph_members m where m.classid = 'pg_proc'::regclass and m.objid = p.oid);

create function pg_temp.graph_role(oid) returns text language sql stable as $$
  select case when $1 = 0 then 'PUBLIC' else pg_get_userbyid($1) end;
$$;

create temporary view graph_acl as
select 'pg_namespace'::regclass as class, oid, 0 as sub, nspacl as acl, nspname as schema, nspname as name, '' as args from graph_namespaces
union all select 'pg_class'::regclass, oid, 0, relacl, schema, relname, '' from graph_relations
union all select 'pg_class'::regclass, c.oid, a.attnum, a.attacl, c.schema, c.relname || '.' || a.attname, ''
  from graph_relations c join pg_attribute a on a.attrelid=c.oid and a.attnum>0 and not a.attisdropped
union all select 'pg_proc'::regclass, oid, 0, proacl, schema, proname,
  array_to_string(array(select format_type(unnest(proargtypes), null)), ', ') from graph_routines
union all select 'pg_type'::regclass, oid, 0, typacl, schema, typname, '' from graph_types;

create temporary view graph_raw as
select 'pg_namespace'::regclass as class, oid, 0 as sub, 'schema' as kind, null::text as schema,
  nspname::text as name, null::text as signature, null::text as parent, null::text as body,
  jsonb_build_object('owner', pg_get_userbyid(nspowner)) as details
from graph_namespaces
union all
select 'pg_extension'::regclass, e.oid, 0, 'extension', n.nspname, e.extname, null, null, null,
  jsonb_build_object('version', extversion)
from pg_extension e join pg_namespace n on n.oid=e.extnamespace
union all
select 'pg_class'::regclass, oid, 0,
  case relkind when 'v' then 'view' when 'm' then 'materialized_view' when 'S' then 'sequence'
    when 'i' then 'index' when 'I' then 'index' else 'table' end,
  schema, relname, null, null, null,
  jsonb_strip_nulls(jsonb_build_object('owner', pg_get_userbyid(relowner), 'relkind', relkind,
    'constraint_backing', case when relkind in ('i','I') then exists
      (select from pg_constraint k where k.conindid=graph_relations.oid and k.contype in ('p','u','x')) end,
    'rls', relrowsecurity, 'force_rls', relforcerowsecurity, 'options', reloptions,
    'definition', case when relkind in ('i','I') then pg_get_indexdef(oid)
      when relkind in ('v','m') then pg_get_viewdef(oid) end,
    'sequence', (select to_jsonb(s)-'seqrelid' from pg_sequence s where s.seqrelid=oid)))
from graph_relations
union all
select 'pg_class'::regclass, c.oid, a.attnum, 'column', c.schema, c.relname || '.' || a.attname, null,
  c.relname, null,
  jsonb_build_object('type',format_type(a.atttypid,a.atttypmod),'nullable',not a.attnotnull,
    'position',a.attnum,'identity',a.attidentity,'generated',a.attgenerated,
    'default',pg_get_expr(d.adbin,d.adrelid))
from graph_relations c join pg_attribute a on a.attrelid=c.oid
left join pg_attrdef d on d.adrelid=c.oid and d.adnum=a.attnum
where c.relkind not in ('i','I','S') and a.attnum>0 and not a.attisdropped
union all
select 'pg_type'::regclass, t.oid, 0, case when typtype='e' then 'enum' else 'type' end,
  schema, typname, null, null, null,
  jsonb_build_object('type_kind',typtype,'base_type',format_type(nullif(typbasetype,0),typtypmod),
    'attributes', (select jsonb_agg(jsonb_build_object('name', a.attname, 'type', format_type(a.atttypid,a.atttypmod))
      order by a.attnum) from pg_attribute a where a.attrelid=t.typrelid and a.attnum>0 and not a.attisdropped),
    'labels',(select jsonb_agg(enumlabel order by enumsortorder) from pg_enum where enumtypid=t.oid))
from graph_types t
union all
select 'pg_proc'::regclass, p.oid, 0,
  case when prokind='p' then 'procedure' when prokind='a' then 'aggregate'
    when schema='public' and prorettype <> 'trigger'::regtype and prokind='f' then 'rpc' else 'function' end,
  schema, proname, array_to_string(array(select format_type(unnest(proargtypes),null)), ', '), null,
  case when prokind <> 'a' and l.lanname in ('sql','plpgsql') then prosrc end,
  jsonb_build_object('language',l.lanname,'args',pg_get_function_arguments(p.oid),'returns',pg_get_function_result(p.oid),
    'names',proargnames,'min_args',pronargs-pronargdefaults,'max_args',pronargs,
    'variadic',provariadic<>0,'security_definer',prosecdef,'volatility',provolatile,
    'search_path',(select split_part(value,'=',2) from unnest(proconfig) value where value like 'search_path=%'),
    'execute_roles',(select jsonb_agg(rolname order by rolname) from pg_roles
      where rolname in ('anon','authenticated','service_role') and has_function_privilege(rolname,p.oid,'EXECUTE')),
    'definition_hash',case when prokind <> 'a' then md5(pg_get_functiondef(p.oid)) else md5(prosrc) end)
from graph_routines p join pg_language l on l.oid=p.prolang
union all
select 'pg_constraint'::regclass, k.oid, 0, 'constraint', coalesce(c.schema,t.schema),
  coalesce(c.relname,t.typname) || '.' || conname, null, coalesce(c.relname,t.typname), null,
  jsonb_build_object('constraint_type',contype,'definition',pg_get_constraintdef(k.oid),'validated',convalidated)
from pg_constraint k left join graph_relations c on k.conrelid=c.oid
left join graph_types t on k.contypid=t.oid
where c.oid is not null or t.oid is not null
union all
select 'pg_trigger'::regclass, t.oid, 0, 'trigger', c.schema, c.relname || '.' || tgname, null, c.relname, null,
  jsonb_build_object('enabled',tgenabled,'definition',pg_get_triggerdef(t.oid))
from pg_trigger t join graph_relations c on c.oid=t.tgrelid where not t.tgisinternal
union all
select 'pg_policy'::regclass, p.oid, 0, case when c.schema='storage' then 'storage_policy' else 'rls_policy' end,
  c.schema, c.relname || '.' || polname, null, c.relname, null,
  jsonb_build_object('command',polcmd,'permissive',polpermissive,'using',pg_get_expr(polqual,polrelid),
    'with_check',pg_get_expr(polwithcheck,polrelid),
    'roles',array(select pg_temp.graph_role(unnest(polroles))))
from pg_policy p join graph_relations c on c.oid=p.polrelid
union all
select a.class, a.oid, a.sub, 'grant', a.schema, a.name, null, a.name, null,
  jsonb_build_object('grantee',pg_temp.graph_role(g.grantee),'grantor',pg_temp.graph_role(g.grantor),
    'privilege',g.privilege_type,'grantable',g.is_grantable,'arguments',a.args)
from graph_acl a cross join lateral aclexplode(a.acl) g
union all
select 'pg_default_acl'::regclass, d.oid, 0, 'default_grant', n.nspname,
  pg_get_userbyid(d.defaclrole) || '.' || d.defaclobjtype::text, null, null, null,
  jsonb_build_object('grantee',pg_temp.graph_role(g.grantee),'grantor',pg_temp.graph_role(g.grantor),
    'privilege',g.privilege_type,'grantable',g.is_grantable)
from pg_default_acl d left join graph_namespaces n on d.defaclnamespace=n.oid
cross join lateral aclexplode(d.defaclacl) g
where d.defaclnamespace=0 or n.oid is not null
union all
select 'pg_publication'::regclass, p.oid, 0, 'publication', null, pubname, null, null, null,
  to_jsonb(p)-'oid'-'pubowner'
from pg_publication p
union all
select 'pg_publication_rel'::regclass, r.oid, 0, 'publication_member', c.schema,
  p.pubname || '.' || c.relname, null, c.relname, null,
  jsonb_build_object('filter',pg_get_expr(r.prqual,r.prrelid),
    'columns',array(select attname from pg_attribute where attrelid=c.oid and attnum=any(r.prattrs) order by attnum))
from pg_publication_rel r join graph_relations c on c.oid=r.prrelid join pg_publication p on p.oid=r.prpubid;

create temporary view graph_objects as
select class, oid, sub,
  kind || ':' || coalesce(schema || '.', '') || name
  || case when signature is not null then '(' || signature || ')' else '' end
  || case when kind in ('grant','default_grant') then
     '(' || concat_ws(',', details->>'arguments', class::text, details->>'grantee', details->>'grantor', details->>'privilege') || ')'
     else '' end as id,
  kind, schema, name, signature, parent, body, details
from graph_raw;

create temporary table graph_previous (id text primary key, hash text, address text, details jsonb);
-- Chronological snapshots are diffed by semantic ID. Address changes reveal a recreation
-- even when PostgreSQL assigns a structurally identical definition.
create function pg_temp.graph_snapshot(source text) returns jsonb language plpgsql as $$
declare result jsonb;
begin
  create temporary table current_objects on commit drop as select * from graph_objects;
  if to_regclass('cron.job') is not null then
    insert into current_objects
    select 'pg_class'::regclass, 'cron.job'::regclass, 0, 'cron:' || jobname, 'cron', 'cron', jobname, null, null,
      command, jsonb_build_object('schedule',schedule,'active',active,'database',database,'role',username,'command_hash',md5(command))
    from cron.job;
  end if;
  if to_regclass('storage.buckets') is not null then
    insert into current_objects
    select 'pg_class'::regclass, 'storage.buckets'::regclass, 0, 'bucket:' || id, 'bucket', 'storage', id, null, null,
      null, jsonb_build_object('public',public,'max_bytes',file_size_limit,'mime_types',allowed_mime_types)
    from storage.buckets;
  end if;
  create temporary table current_hashes on commit drop as
    select id, md5(details::text), class::oid || ':' || oid || ':' || sub as address, details from current_objects;
  select jsonb_build_object('source',source,'changes',coalesce(jsonb_agg(
    jsonb_strip_nulls(jsonb_build_object('id',coalesce(c.id,p.id),'address',coalesce(c.address,p.address),
    'op',case when c.id is null then 'drop' when p.id is null then 'create'
      when c.address<>p.address then 'recreate' else 'change' end,
    'before_hash',p.md5,'after_hash',c.md5,
    'changed_fields',case when c.md5<>p.md5 then
      (select jsonb_agg(key order by key) from jsonb_object_keys(c.details || p.details) key
        where c.details->key is distinct from p.details->key) end))
      order by coalesce(c.id,p.id)), '[]'::jsonb)) into result
  from current_hashes c full join (select id, hash as md5, address, details from graph_previous) p using (id)
  where (c.md5,c.address) is distinct from (p.md5,p.address);
  truncate graph_previous;
  insert into graph_previous select * from current_hashes;
  if source = 'platform' then
    result := result || jsonb_build_object('server_version', current_setting('server_version_num'));
  end if;
  return result;
end
$$;
