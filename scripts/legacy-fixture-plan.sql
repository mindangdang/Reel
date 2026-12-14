-- Session-local planning tables. The inventory runs inside a read-only transaction.
create temp table fixture_roots(node text primary key, label text not null);
create temp table fixture_edges(parent text, child text, primary key(parent,child));
create temp table fixture_guards(node text, reason text, primary key(node,reason));
create temp table fixture_reach(root text, node text, primary key(root,node));
create temp table fixture_delete(node text primary key);
create temp table fixture_objects(id uuid primary key, bucket text, name text, version text, account uuid);

create function pg_temp.fixture_node(rel oid, row_id tid) returns text
language sql immutable as $$ select rel::text||':'||row_id::text $$;

create function pg_temp.guard_rows(relation text, predicate text, reason text) returns void
language plpgsql as $$
begin
  if to_regclass(relation) is not null then
    execute format('insert into fixture_guards select pg_temp.fixture_node(t.tableoid,t.ctid),$1 from %s t where %s on conflict do nothing',
      to_regclass(relation), predicate) using reason;
  end if;
end $$;

create function pg_temp.read_fixture_graph(env text, demo_recipe text, stack_id text, apply boolean) returns jsonb
language plpgsql as $$
declare
  fk record; relation record; edge record; marker text;
  edges text; safe_entities oid[]; protected jsonb; planned jsonb; objects jsonb;
begin
  if exists(select 1 from pg_attribute where attrelid='app_private.runtime'::regclass and attname='environment' and not attisdropped) then
    execute 'select environment from app_private.runtime where singleton' into marker;
    if marker is distinct from 'local' then raise exception 'Local fixture authorization is required'; end if;
    marker:=null;
  elsif not app_private.mock() then
    raise exception 'Local fixture authorization is required';
  end if;
  if apply then
    perform pg_advisory_xact_lock(21437,1);
    -- Keep the printed plan stable through execution and exclude concurrent application writes.
    for relation in
      select c.oid::regclass as name from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname in ('auth','public','app_private','storage') and c.relkind='r'
        and has_table_privilege(c.oid,'DELETE')
      order by c.oid
    loop
      execute format('lock table %s in share row exclusive mode',relation.name);
    end loop;
  end if;
  if to_regclass('app_private.interactive_demo') is not null then
    execute 'select stack_id from app_private.interactive_demo where singleton' into marker;
    if env <> 'previous-demo' or marker is distinct from stack_id or demo_recipe not in ('classic','v13.1') then
      raise exception 'Interactive demo is protected';
    end if;
  end if;
  if exists(select 1 from public.identity_verifications
      where user_id='10000000-0000-4000-8000-000000000200' and provider='mock' and reference='demo-identity-200') then
    raise exception 'Current demo fixtures are protected';
  end if;

  insert into fixture_roots
  select pg_temp.fixture_node(u.tableoid,u.ctid),u.id::text
  from auth.users u
  join public.identity_verifications v on v.user_id=u.id and v.provider='mock'
  join public.face_verifications f on f.user_id=u.id and f.provider='mock'
  cross join lateral (select case
    when demo_recipe='classic' and marker=stack_id and v.reference='demo-density-identity-v91' then 126
    when demo_recipe='classic' and marker=stack_id then coalesce(
      substring(v.reference from '^demo-density-identity-([1-9][0-9]?)$')::int+100,
      substring(v.reference from '^(?:seed|demo)-identity-([1-9][0-9]{0,2})$')::int)
    else substring(v.reference from '^(?:seed|demo)-identity-([1-9][0-9]{0,2})$')::int end as slot) n
  where (n.slot between 1 and 84 or marker=stack_id and (
    demo_recipe='v13.1' and n.slot between 101 and 199 or demo_recipe='classic' and n.slot between 101 and 126))
    and u.id::text='10000000-0000-4000-8000-'||lpad(n.slot::text,12,'0')
    and (u.email='neighbor'||lpad(n.slot::text,2,'0')||'@example.invalid' and n.slot<=30
      or (u.email is null and v.reference='demo-identity-'||n.slot and (n.slot>20 or demo_recipe='v13.1'))
      or (u.email is null and demo_recipe='classic' and marker=stack_id and
        (n.slot between 101 and 125 and v.reference='demo-density-identity-'||(n.slot-100)
         or n.slot=126 and v.reference='demo-density-identity-v91')))
    and u.phone is null
    and f.reference=replace(v.reference,'-identity-','-face-')
    and not exists(select 1 from public.identity_verifications other where other.user_id=u.id and other.provider<>'mock')
    and not exists(select 1 from public.face_verifications other where other.user_id=u.id and other.provider<>'mock')
    and not exists(select 1 from auth.identities i where i.user_id=u.id and
      (i.provider <> 'email' or i.identity_data->>'email' is distinct from u.email))
  on conflict do nothing;

  -- An unowned legacy catalog sample is identified by all three seed identifiers.
  if to_regclass('app_private.activities') is not null then
    execute $sample$
      insert into fixture_roots
      select pg_temp.fixture_node(a.tableoid,a.ctid),a.id::text
      from app_private.activities a where (a.id,a.source_id,a.external_id)=
        ('40000000-0000-4000-8000-000000000010','local-fixture','winter-local-event')
    $sample$;
  end if;

  for edge in select * from (values
      ('app_private.v82_partners','^60000000-0000-4000-8000-0000000000(0[1-9]|1[0-3])$'),
      ('app_private.experience_programs','^61000000-0000-4000-8000-0000000000(0[1-9]|1[0-9]|2[0-7])$')
    ) catalog(relation,pattern) loop
    if to_regclass(edge.relation) is not null then
      execute format('insert into fixture_roots select pg_temp.fixture_node(tableoid,ctid),id::text
        from %s where fixture and id::text ~ $1',to_regclass(edge.relation)) using edge.pattern;
    end if;
  end loop;

  -- Adjacent users, shared groups and agreements must be examined as a unit.
  -- Global lookup rows such as interests, venues and policy versions stay outside the graph.
  select array_agg(to_regclass(name)::oid) into safe_entities from unnest(array[
    'auth.users','public.profiles','public.private_user_data','public.groups','public.meetings','public.messages',
    'public.deposits','public.reports','app_private.friends','app_private.friend_group_matches',
    'app_private.friend_group_holds','app_private.friend_group_activities','app_private.friend_points',
    'app_private.socialing_units','app_private.socialing_matches','app_private.socialing_partner_invites',
    'app_private.v7_proposals','app_private.v7_relationships','app_private.lightning_meetings',
    'app_private.v82_partners','app_private.experience_programs','app_private.experience_cohorts',
    'app_private.experience_sessions','app_private.experience_members','app_private.joint_experience_requests',
    'app_private.activity_introductions','app_private.socialing_benefits','app_private.memory_photos'
  ]) as named(name) where to_regclass(name) is not null;

  for fk in
    select c.conrelid, c.confrelid, child.relkind, cn.nspname as schema_name,
      string_agg(format('ch.%I=p.%I', ca.attname,pa.attname),' and ' order by k.ord) as condition
    from pg_constraint c
    join pg_class child on child.oid=c.conrelid join pg_namespace cn on cn.oid=child.relnamespace
    cross join lateral unnest(c.conkey,c.confkey) with ordinality k(child_key,parent_key,ord)
    join pg_attribute ca on ca.attrelid=c.conrelid and ca.attnum=k.child_key
    join pg_attribute pa on pa.attrelid=c.confrelid and pa.attnum=k.parent_key
    where c.contype='f'
      and (cn.nspname in ('auth','public','app_private') or c.confrelid=any(safe_entities))
    group by c.oid,child.relkind,cn.nspname
  loop
    edges := format('select pg_temp.fixture_node(p.tableoid,p.ctid) a,pg_temp.fixture_node(ch.tableoid,ch.ctid) b from %s p join %s ch on %s',
      fk.confrelid::regclass,fk.conrelid::regclass,fk.condition);
    execute 'insert into fixture_edges '||edges||' on conflict do nothing';
    if fk.confrelid=any(safe_entities) then
      execute 'insert into fixture_edges select b,a from ('||edges||') paired on conflict do nothing';
    end if;
    if fk.schema_name not in ('auth','public','app_private') or fk.relkind<>'r' then
      execute 'insert into fixture_guards select b,''external reference'' from ('||edges||') paired on conflict do nothing';
    end if;
  end loop;

  -- Some deployed ledgers and activity references predate foreign keys.
  for edge in select * from (values
      ('app_private.friend_points','peer','public.profiles','user_id'),
      ('app_private.friend_points','room','public.groups','id'),
      ('app_private.v12_payments','proposal','app_private.v7_proposals','id'),
      ('app_private.v12_payments','person','public.profiles','user_id'),
      ('app_private.experience_finance','uid','public.profiles','user_id'),
      ('app_private.experience_finance','cohort','app_private.experience_cohorts','id'),
      ('app_private.discovery_preview_consent','context_id','app_private.experience_cohorts','id'),
      ('app_private.discovery_preview_consent','context_id','public.groups','id'),
      ('app_private.activity_conversation_posts','context_id','app_private.experience_cohorts','id'),
      ('app_private.activity_conversation_posts','context_id','public.groups','id'),
      ('app_private.activity_introductions','context_id','app_private.experience_cohorts','id'),
      ('app_private.activity_introductions','context_id','public.groups','id'),
      ('public.audit_logs','entity','public.groups','id'),
      ('public.audit_logs','entity','public.meetings','id'),
      ('public.audit_logs','entity','app_private.v7_proposals','id')
    ) refs(child,col,parent,key) loop
    if exists(select 1 from pg_attribute where attrelid=to_regclass(edge.child) and attname=edge.col and not attisdropped)
      and to_regclass(edge.parent) is not null then
      edges := format('select pg_temp.fixture_node(p.tableoid,p.ctid) a,pg_temp.fixture_node(ch.tableoid,ch.ctid) b from %s p join %s ch on ch.%I=p.%I',
        to_regclass(edge.parent),to_regclass(edge.child),edge.col,edge.key);
      execute 'insert into fixture_edges '||edges||' union select b,a from ('||edges||') paired on conflict do nothing';
    end if;
  end loop;
  if exists(select 1 from pg_attribute where attrelid=to_regclass('auth.refresh_tokens') and attname='user_id' and not attisdropped) then
    insert into fixture_edges
    select pg_temp.fixture_node(u.tableoid,u.ctid),pg_temp.fixture_node(t.tableoid,t.ctid)
    from auth.users u join auth.refresh_tokens t on t.user_id::text=u.id::text on conflict do nothing;
  end if;
  for edge in select * from (values ('public.groups','/group/'),('public.meetings','/meeting/')) paths(parent,prefix) loop
    edges:=format('select pg_temp.fixture_node(p.tableoid,p.ctid) a,pg_temp.fixture_node(ch.tableoid,ch.ctid) b
      from %s p join public.notifications ch on ch.path=%L||p.id::text',
      to_regclass(edge.parent),edge.prefix);
    execute 'insert into fixture_edges '||edges||' union select b,a from ('||edges||') paired on conflict do nothing';
  end loop;

  perform pg_temp.guard_rows('auth.users','not exists(select 1 from fixture_roots r where r.label=t.id::text)','unverified account');
  perform pg_temp.guard_rows('public.profiles','not exists(select 1 from fixture_roots r where r.label=t.user_id::text)','unverified profile');
  perform pg_temp.guard_rows('public.private_user_data','not exists(select 1 from fixture_roots r where r.label=t.user_id::text)','unverified private profile');
  perform pg_temp.guard_rows('public.payment_transactions','provider is distinct from ''mock''','non-mock payment');
  perform pg_temp.guard_rows('public.deposits','not exists(select 1 from public.payment_transactions p where p.deposit_id=t.id and p.provider=''mock'')','deposit without mock receipt');
  perform pg_temp.guard_rows('app_private.v12_payments','channel_mode is distinct from ''TEST''','live payment ledger');
  perform pg_temp.guard_rows('app_private.experience_finance','paid_via is distinct from ''MOCK''','manual or live program payment');
  perform pg_temp.guard_rows('public.reports','reporter is null or (target_user is null and target_group is null and target_message is null)','unattributed report');
  perform pg_temp.guard_rows('app_private.friend_points','peer is not null and not exists(select 1 from fixture_roots r where r.label=t.peer::text)','ledger with unverified participant');
  perform pg_temp.guard_rows('app_private.v82_partners',$condition$not fixture or id::text !~ '^60000000-0000-4000-8000-0000000000(0[1-9]|1[0-3])$'$condition$,'unverified supplier');
  perform pg_temp.guard_rows('app_private.experience_programs',
    'not exists(select 1 from fixture_roots where label=t.id::text)','unverified program');
  perform pg_temp.guard_rows('app_private.socialing_benefits','not fixture or partner is null','unverified benefit');

  with recursive found(root,node) as (
    select node,node from fixture_roots
    union
    select f.root,e.child from found f join fixture_edges e on e.parent=f.node
  )
  insert into fixture_reach select * from found;

  -- Shared rows with any protected fixture component must stay with that component.
  with recursive blocked(node) as (
    select node from fixture_guards
    union
    select e.parent from blocked b join fixture_edges e on e.child=b.node
  )
  insert into fixture_delete
  select distinct r.node from fixture_reach r
  where not exists(select 1 from blocked b where b.node=r.root)
    and not exists(select 1 from blocked b where b.node=r.node);

  insert into fixture_objects
  select o.id,o.bucket_id,o.name,o.version,u.id
  from storage.objects o
  join auth.users u on coalesce(o.owner_id,o.owner::text)=u.id::text
  join fixture_delete d on d.node=pg_temp.fixture_node(u.tableoid,u.ctid)
  where o.bucket_id='profile-photos' and split_part(o.name,'/',1)=u.id::text
    and o.name ~ '^[0-9a-f-]{36}/[^/]+$'
    and not exists(select 1 from public.profiles p where p.photo_path=o.name and p.user_id<>u.id)
    and not exists(select 1 from public.face_verifications v where v.photo_path=o.name and v.user_id<>u.id);

  if to_regclass('app_private.memory_photos') is not null then
    execute $memory$
      insert into fixture_objects select o.id,o.bucket_id,o.name,o.version,m.owner_id
      from storage.objects o join app_private.memory_photos m on o.name=m.id::text||'.jpg'
      join fixture_delete d on d.node=pg_temp.fixture_node(m.tableoid,m.ctid)
      join auth.users u on u.id=m.owner_id
      join fixture_delete person on person.node=pg_temp.fixture_node(u.tableoid,u.ctid)
      where o.bucket_id='group-memories' and coalesce(o.owner_id,o.owner::text,m.owner_id::text)=m.owner_id::text
      on conflict do nothing
    $memory$;
  end if;

  select coalesce(jsonb_object_agg(name,n),'{}') into planned from (
    select split_part(node,':',1)::oid::regclass::text as name,count(*) n from fixture_delete group by 1
  ) counts;
  select coalesce(jsonb_agg(item order by item.id),'[]') into objects from fixture_objects item;
  select coalesce(jsonb_agg(report order by report.id),'[]') into protected from (
    select r.label as id,array_agg(distinct g.reason order by g.reason) reasons
    from fixture_roots r join fixture_reach f on f.root=r.node join fixture_guards g on g.node=f.node
    group by r.label
  ) report;
  return jsonb_build_object(
    'accounts',(select coalesce(jsonb_agg(r.label order by r.label),'[]') from fixture_roots r
      join fixture_delete d using(node) where split_part(r.node,':',1)::oid='auth.users'::regclass),
    'protected',protected,'tables',planned,'objects',objects,
    'storageForReview',(select count(*) from storage.objects o join fixture_roots r on coalesce(o.owner_id,o.owner::text)=r.label
      where not exists(select 1 from fixture_objects f where f.id=o.id)),
    'digest',(select md5(coalesce(string_agg(node,',' order by node),'')) from fixture_delete)
  );
end $$;

-- Export only affected rows. Authentication sessions, verifiers and transient credentials
-- can be recreated locally and are deliberately omitted.
create function pg_temp.backup_fixture_graph(plan jsonb, expected jsonb) returns setof text
language plpgsql as $$
declare target record; columns text;
begin
  if plan is distinct from expected then raise exception 'Fixture plan changed after backup'; end if;
  return next 'begin;';
  return next 'set constraints all deferred;';
  return next 'create temp table fixture_restore_pending(id bigint generated always as identity, statement text) on commit drop;';
  for target in
    select distinct c.oid,c.relname,n.nspname,format('%I.%I',n.nspname,c.relname) as name
    from fixture_delete d join pg_class c on c.oid=split_part(d.node,':',1)::oid
    join pg_namespace n on n.oid=c.relnamespace
    where (n.nspname<>'auth' or c.relname in ('users','identities'))
      and c.oid not in (select oid from pg_class where oid in (
        to_regclass('public.device_tokens'),to_regclass('app_private.route_leases'),
        to_regclass('app_private.friend_conversation_sends'),to_regclass('app_private.contact_secret'),
        to_regclass('public.meeting_revisions'),to_regclass('public.chat_policy_revisions'),
        to_regclass('public.discovery_revisions')))
  loop
    select string_agg(format('%I',a.attname),',' order by a.attnum) into columns
    from pg_attribute a where a.attrelid=target.oid and a.attnum>0 and not a.attisdropped and a.attgenerated=''
      and (target.name<>'auth.users' or a.attname in (
        'id','instance_id','aud','role','email','email_confirmed_at','phone_confirmed_at','created_at','updated_at','is_anonymous'))
      and (target.name<>'auth.identities' or a.attname<>'identity_data')
      and a.attname !~ '(token|secret|password|credential|hash|channel_key|^lease$)';
    if target.name='auth.identities' then
      -- Only email identities can be planned. Recreate minimal claims from the verified account.
      return query execute format($backup$
        select format('insert into fixture_restore_pending(statement) values (%%L);',
          format('insert into %1$s (%2$s,identity_data) overriding system value
            select %2$s,jsonb_build_object(''email'',(select email from auth.users where id=r.user_id),''sub'',r.user_id::text)
            from jsonb_populate_record(null::%1$s,%%L::jsonb) r;',row_to_json(s)))
        from (select %2$s from %1$s t where exists(select 1 from fixture_delete d
          where d.node=pg_temp.fixture_node(t.tableoid,t.ctid))) s
      $backup$,target.name,columns);
    else
      return query execute format($backup$
        select format('insert into fixture_restore_pending(statement) values (%%L);',
          format('insert into %1$s (%2$s) overriding system value
            select %2$s from jsonb_populate_record(null::%1$s,%%L::jsonb);',row_to_json(s)))
        from (select %2$s from %1$s t where exists(select 1 from fixture_delete d
          where d.node=pg_temp.fixture_node(t.tableoid,t.ctid))) s
      $backup$,target.name,columns);
    end if;
  end loop;
  return next $restore$
do $replay$
declare item record; progress int;
begin
  loop
    progress:=0;
    for item in select * from fixture_restore_pending order by id loop
      begin
        execute item.statement;
        delete from fixture_restore_pending where id=item.id;
        progress:=progress+1;
      exception when foreign_key_violation then null;
      end;
    end loop;
    exit when not exists(select 1 from fixture_restore_pending);
    if progress=0 then raise exception 'Fixture backup has unresolved references'; end if;
  end loop;
end $replay$;
  $restore$;
  return next 'commit;';
end $$;

create function pg_temp.delete_fixture_graph(plan jsonb, expected jsonb) returns jsonb
language plpgsql as $$
declare target record; progress int; counts jsonb:='{}'; violation text;
begin
  if plan is distinct from expected then raise exception 'Fixture plan changed after backup'; end if;
  -- Delete dependents first, including non-cascading references. Some historical rows
  -- reference each other, so let the original FK constraints decide when a table is ready.
  for target in
    select d.rel, string_agg(format('t.%I=p.%I',a.attname,a.attname),' and ' order by a.attnum) as condition,
      string_agg(format('t.%I',a.attname),',' order by a.attnum) as columns
    from (select distinct split_part(node,':',1)::oid rel from fixture_delete) d
    join pg_index i on i.indrelid=d.rel and i.indisprimary
    join pg_attribute a on a.attrelid=d.rel and a.attnum=any(i.indkey)
    group by d.rel
  loop
    execute format('create temp table %I as select %s from %s t join fixture_delete d on d.node=pg_temp.fixture_node(t.tableoid,t.ctid)',
      'fixture_'||target.rel,target.columns,target.rel::regclass);
    execute format('create temp view %I as select 1 from %s t join %I p on %s',
      'fixture_remaining_'||target.rel,target.rel::regclass,'fixture_'||target.rel,target.condition);
  end loop;
  loop
    progress:=0;
    for target in
      select d.rel, string_agg(format('t.%I=p.%I',a.attname,a.attname),' and ' order by a.attnum) as condition
      from (select distinct split_part(node,':',1)::oid rel from fixture_delete) d
      left join pg_index i on i.indrelid=d.rel and i.indisprimary
      left join pg_attribute a on a.attrelid=d.rel and a.attnum=any(i.indkey)
      group by d.rel
      order by (d.rel='auth.users'::regclass), d.rel desc
    loop
      if target.condition is null then raise exception 'Fixture table has no primary key: %', target.rel::regclass; end if;
      begin
        execute format('delete from %s t using %I p where %s',
          target.rel::regclass,'fixture_'||target.rel,target.condition);
        -- A foreign-key cascade may already have removed some of the planned keys.
        counts:=counts||jsonb_build_object(target.rel::regclass::text,(expected->'tables'->>target.rel::regclass::text)::int);
        delete from fixture_delete where split_part(node,':',1)=target.rel::text;
        progress:=progress+1;
      exception when foreign_key_violation or check_violation then
        get stacked diagnostics violation=constraint_name;
      end;
    end loop;
    exit when not exists(select 1 from fixture_delete);
    if progress=0 then raise exception 'Dependent rows prevented cleanup (constraint %)',violation; end if;
  end loop;
  for target in select object.key::regclass::oid rel from jsonb_each(counts) object loop
    execute format('select count(*) from %I','fixture_remaining_'||target.rel) into progress;
    if progress<>0 then raise exception 'Fixture rows survived cleanup: %',target.rel::regclass; end if;
  end loop;
  set constraints all immediate;
  if exists(select 1 from auth.users u join jsonb_array_elements_text(expected->'accounts') a(id) on u.id=a.id::uuid) then
    raise exception 'Fixture user survived cleanup';
  end if;
  return jsonb_build_object('deleted',counts);
end $$;
