import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';

// Connect using standard PGHOST/PGPORT/PGDATABASE/PGUSER and a local .pgpass.
// This command only reads the migrated catalog. Names are intentionally joined
// across overloads, so an ambiguous reference favors retention.
const sql = `
select json_build_object(
 'functions', (select json_agg(json_build_object('oid',p.oid,'schema',n.nspname,'name',p.proname,
   'signature',pg_get_function_identity_arguments(p.oid),'body',pg_get_functiondef(p.oid),
   'anon',has_function_privilege('anon',p.oid,'execute'),
   'authenticated',has_function_privilege('authenticated',p.oid,'execute'),
   'service',has_function_privilege('service_role',p.oid,'execute')))
   from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   where n.nspname in ('public','app_private') and p.prokind='f'),
 'dependencies', (select json_agg(json_build_object('from',d.objid,'to',d.refobjid,'root',d.classid<>'pg_proc'::regclass))
   from pg_depend d join pg_proc p on p.oid=d.refobjid join pg_namespace n on n.oid=p.pronamespace
   where d.refclassid='pg_proc'::regclass and n.nspname in ('public','app_private')),
 'roots', (select json_agg(def) from (
   select pg_get_triggerdef(oid) as def from pg_trigger where not tgisinternal
   union all select coalesce(qual,'') || ' ' || coalesce(with_check,'') from pg_policies
   union all select definition from pg_views where schemaname in ('public','app_private')
   union all select pg_get_expr(adbin,adrelid) from pg_attrdef
   union all select pg_get_constraintdef(oid) from pg_constraint where contype='c'
   union all select command from cron.job) definitions),
 'objects', (select json_object_agg(kind,quantity) from (
   select n.nspname||':'||c.relkind::text as kind,count(*) as quantity from pg_class c join pg_namespace n on n.oid=c.relnamespace
   where n.nspname in ('app_private','public') group by 1
   union all select 'triggers', count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid
     join pg_namespace n on n.oid=c.relnamespace where not t.tgisinternal and n.nspname in ('public','app_private')
   union all select 'policies', count(*) from pg_policies where schemaname in ('public','app_private')
   union all select 'cron_jobs',count(*) from cron.job) counts)
);`;
const catalog = JSON.parse(execFileSync('psql', ['-XqAt', '-v', 'ON_ERROR_STOP=1', '-c', sql], { maxBuffer: 24 * 1024 * 1024 }));
const paths = execFileSync('git', ['ls-files', 'frontend/src', 'ios/Reel', 'infrastructure/supabase/functions', 'infrastructure/native-web', 'scripts'], { encoding: 'utf8' }).trim().split('\n');
const runtime = paths.filter((path) => /\.(?:tsx?|[cm]?js|swift|sql)$/.test(path)
  && !path.endsWith('database.types.ts') && !path.endsWith('audit-db-functions.mjs'))
  .map((path) => readFileSync(path, 'utf8')).join('\n');
const functions = Object.groupBy(catalog.functions, (entry) => `${entry.schema}.${entry.name}`);
const dependencies = Object.groupBy(catalog.dependencies ?? [], (edge) => edge.from);
const referenced = new Set();
const queue = [];
const visit = (entry) => { if (!referenced.has(entry.oid)) { referenced.add(entry.oid); queue.push(entry); } };
const references = (source) => {
  for (const name of source.matchAll(/\b(app_private|public)\.([a-z_][a-z_0-9]*)\s*\(/gi)) {
    for (const entry of functions[name[1] + '.' + name[2]] ?? []) visit(entry);
  }
};
const byOid = new Map(catalog.functions.map((entry) => [entry.oid, entry]));
for (const entry of catalog.functions) {
  if (entry.schema === 'public' || runtime.includes(`'${entry.name}'`) || runtime.includes(`"${entry.name}"`)) visit(entry);
}
for (const root of catalog.roots) references(root);
for (const edge of catalog.dependencies ?? []) if (edge.root) visit(byOid.get(edge.to));
while (queue.length) {
  const entry = queue.pop();
  references(entry.body);
  for (const edge of dependencies[entry.oid] ?? []) visit(byOid.get(edge.to));
}
const candidates = catalog.functions.filter((entry) => !referenced.has(entry.oid));
const publicFunctions = catalog.functions.filter((entry) => entry.schema === 'public');
const classifications = {
  story_jpeg: 'HISTORICAL_MANAGEMENT_REQUIRED',
  v12_friend_group_pilot: 'COMPATIBILITY_REQUIRED',
  v123_engagement_pilot: 'COMPATIBILITY_REQUIRED',
};
console.log(JSON.stringify({ objects: catalog.objects,
  publicFunctions: publicFunctions.length,
  rpcGrants: Object.fromEntries(['anon','authenticated','service'].map((role) =>
    [role,publicFunctions.filter((entry) => entry[role]).length])),
  privateFunctions: catalog.functions.filter((e) => e.schema === 'app_private').length,
  dynamicDefinitions: catalog.functions.filter((entry) => /\bexecute\s+(?!procedure|function)/i.test(entry.body)).length,
  candidates: candidates.map((entry) => ({ function: `${entry.schema}.${entry.name}(${entry.signature})`,
    classification: classifications[entry.name] ?? 'UNPROVEN' }))
    .sort((left, right) => left.function.localeCompare(right.function)) }, null, 2));
