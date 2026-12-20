-- Map engine objects behind automatically managed definitions to their visible owners.
create temporary table graph_final as select * from graph_objects;
do $$
begin
  if to_regclass('cron.job') is not null then
    insert into graph_final select 'pg_class'::regclass,'cron.job'::regclass,0,
      'cron:' || jobname,'cron','cron',jobname,null,null,command,
      jsonb_build_object('schedule',schedule,'active',active,'database',database,'role',username,'command_hash',md5(command))
    from cron.job;
  end if;
  insert into graph_final select 'pg_class'::regclass,'storage.buckets'::regclass,0,
    'bucket:' || id,'bucket','storage',id,null,null,null,
    jsonb_build_object('public',public,'max_bytes',file_size_limit,'mime_types',allowed_mime_types)
  from storage.buckets;
end
$$;

create temporary table graph_address as
select class::oid, oid, sub, id from graph_final where kind not in ('grant','default_grant','cron','bucket')
union all select classid,objid,0,o.id from graph_members m join graph_final o
  on o.class='pg_extension'::regclass and o.oid=m.refobjid
union all select 'pg_type'::regclass,c.reltype,0,o.id from pg_class c join graph_final o
  on o.class='pg_class'::regclass and o.oid=c.oid and o.sub=0 and o.kind in ('table','view','materialized_view')
  where c.reltype<>0
union all select 'pg_type'::regclass,t.oid,0,o.id from pg_type t join graph_final o
  on o.class='pg_type'::regclass and o.oid=t.typelem and o.kind in ('type','enum')
  where t.typcategory='A';
create index on graph_address (class,oid,sub);

create temporary view graph_dependency_rows as
select src.id as source_id, dst.id as target_id,
  case src.kind when 'view' then 'view_reference' when 'materialized_view' then 'view_reference'
    when 'trigger' then case when dst.class='pg_proc'::regclass then 'trigger_function' else 'trigger_reference' end
    when 'rls_policy' then 'policy_reference' when 'storage_policy' then 'policy_reference'
    when 'constraint' then 'constraint_reference'
    when 'function' then 'routine_catalog' when 'rpc' then 'routine_catalog' when 'procedure' then 'routine_catalog'
    else 'catalog_dependency' end as dependency_type,
  'pg_depend (including rewrite and default expression owners)'::text as basis
from pg_depend d
left join pg_rewrite r on d.classid='pg_rewrite'::regclass and r.oid=d.objid
left join pg_attrdef ad on d.classid='pg_attrdef'::regclass and ad.oid=d.objid
join graph_final src on src.class=case when r.oid is not null or ad.oid is not null then 'pg_class'::regclass else d.classid end
  and src.oid=coalesce(r.ev_class,ad.adrelid,d.objid) and src.sub=coalesce(ad.adnum,d.objsubid)
  and src.kind not in ('grant','default_grant','bucket','cron')
join graph_address dst on dst.class=d.refclassid and dst.oid=d.refobjid
  and dst.sub=case when d.refclassid='pg_class'::regclass and d.refobjsubid<>0
    and exists (select from graph_address a where (a.class,a.oid,a.sub)=(d.refclassid,d.refobjid,d.refobjsubid))
    then d.refobjsubid else 0 end
where src.id<>dst.id
  -- Owner relationships use table -> member below. Keep independent expression references.
  and not (src.parent is not null and dst.id in ('table:' || src.schema || '.' || src.parent,
      'type:' || src.schema || '.' || src.parent, 'enum:' || src.schema || '.' || src.parent))
  and not (src.kind='index' and dst.class='pg_class'::regclass
    and dst.oid=(select indrelid from pg_index where indexrelid=src.oid) and dst.sub=0)
  and not (src.kind='sequence' and d.deptype in ('a','i') and dst.class='pg_class'::regclass)
  and not (src.kind in ('view','materialized_view') and dst.id like 'column:' || src.schema || '.' || src.name || '.%')
union all
select source.id, member.id, 'relation_member', 'pg_class / owning catalog'
from graph_final member
join graph_final source on source.schema=member.schema and source.name=member.parent
where source.kind in ('table','view','materialized_view','type','enum')
and member.kind in ('column','constraint','trigger','rls_policy','storage_policy')
union all
select r.source_id, t.id, 'view_relation', 'pg_rewrite / referenced column owner'
from (
  select v.id as source_id,d.refobjid
  from pg_depend d join pg_rewrite w on d.classid='pg_rewrite'::regclass and w.oid=d.objid
  join graph_final v on v.oid=w.ev_class and v.kind in ('view','materialized_view')
  where d.refclassid='pg_class'::regclass and d.refobjid<>w.ev_class
) r join graph_address t on t.class='pg_class'::regclass and t.oid=r.refobjid and t.sub=0
union all
select t.id, i.id, 'relation_index', 'pg_index.indrelid'
from pg_index x join graph_final t on x.indrelid=t.oid and t.kind in ('table','materialized_view')
join graph_final i on x.indexrelid=i.oid and i.kind='index'
union all
select t.id, s.id, 'column_sequence', 'pg_depend owned sequence'
from pg_depend d join graph_final s on d.objid=s.oid and d.classid=s.class and s.kind='sequence'
join graph_final t on d.refobjid=t.oid and d.refclassid=t.class and d.refobjsubid=t.sub and t.kind='column'
where d.deptype in ('a','i')
union all
select src.id, dst.id, 'foreign_key', 'pg_constraint.confrelid'
from pg_constraint c join graph_final src on src.oid=c.oid and src.kind='constraint'
join graph_address dst on dst.class='pg_class'::regclass and dst.oid=c.confrelid and dst.sub=0
where c.contype='f'
union all
select a.id, g.id, 'object_grant', 'stored ACL / aclexplode'
from graph_final g join graph_final a using (class,oid,sub)
where g.kind='grant' and a.kind not in ('grant','default_grant','cron','bucket')
union all
select a.id, g.id, 'schema_default_grant', 'pg_default_acl'
from graph_final g join graph_final a on a.kind='schema' and a.name=g.schema
where g.kind='default_grant'
union all
select p.id, m.id, 'publication_member', 'pg_publication_rel'
from pg_publication_rel r join graph_final p on p.oid=r.prpubid and p.kind='publication'
join graph_final m on r.oid=m.oid and m.kind='publication_member'
union all
select m.id, t.id, 'publication_relation', 'pg_publication_rel'
from pg_publication_rel r join graph_final m on r.oid=m.oid and m.kind='publication_member'
join graph_address t on t.class='pg_class'::regclass and t.oid=r.prrelid and t.sub=0
union all
select b.id, t.id, 'bucket_storage_objects', 'storage.objects bucket contract'
from graph_final b cross join graph_final t where b.kind='bucket' and t.id='table:storage.objects';

select jsonb_build_object('object', to_jsonb(o)-'class'-'oid'-'sub') from graph_final o order by id;
select jsonb_build_object('dependency',to_jsonb(d))
from (select distinct * from graph_dependency_rows) d order by source_id,target_id,dependency_type;
-- Symbol lookup for body analysis, including external extension members and built-ins.
select jsonb_build_object('symbol',jsonb_build_array(n.nspname,p.proname,p.pronargs-p.pronargdefaults,
  p.pronargs,p.provariadic<>0,array_to_string(array(select format_type(unnest(p.proargtypes),null)), ', '),a.id,p.proargnames))
from pg_proc p join pg_namespace n on p.pronamespace=n.oid
left join graph_address a on a.class='pg_proc'::regclass and a.oid=p.oid and a.sub=0
where a.id is not null or n.nspname='pg_catalog';
select jsonb_build_object('relation',jsonb_build_array(n.nspname,c.relname,a.id))
from pg_class c join pg_namespace n on n.oid=c.relnamespace
left join graph_address a on a.class='pg_class'::regclass and a.oid=c.oid and a.sub=0
where c.relkind in ('r','p','v','m','S','f') and (a.id is not null or n.nspname in ('pg_catalog','information_schema'));
select jsonb_build_object('type_symbol',jsonb_build_array(n.nspname,t.typname,a.id))
from pg_type t join pg_namespace n on n.oid=t.typnamespace
join graph_address a on a.class='pg_type'::regclass and a.oid=t.oid and a.sub=0;
