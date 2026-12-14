import { Buffer } from 'node:buffer';
import { execFileSync } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { lstatSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, writeFileSync, renameSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { createClient } from '@supabase/supabase-js';
import { projectRoot } from './local-db.mjs';
import { stackConnection } from './local-env.mjs';

const home = realpathSync(homedir());
const fingerprint = (version) => createHash('sha256').update(projectRoot + '\0' + version).digest('hex').slice(0, 12);
const previousDemo = fingerprint('socialing-v13.1');
const originalDemo = createHash('sha256').update(projectRoot).digest('hex').slice(0, 12);
const currentDemo = fingerprint('socialing-v13.2');
const backupBase = join(home, '.find-friend-legacy-backups');
const planSql = readFileSync(new URL('./legacy-fixture-plan.sql', import.meta.url), 'utf8');
const idPattern = /^[a-f\d]{64}$/;
const usage = 'npm run cleanup:legacy -- [--dry-run | --apply] [--previous-demo [fingerprint] | --test-stack directory] [--resume backup-directory | --restore backup-directory]';

function parse(args) {
  const options = { mode: 'dry-run', environment: 'development' };
  let hasMode = false;
  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (['--apply', '--dry-run'].includes(arg) && !hasMode) {
      options.mode = arg.slice(2);
      hasMode = true;
    } else if (arg === '--previous-demo' && options.environment === 'development') {
      options.environment = 'previous-demo';
      options.demo = args[i + 1] && !args[i + 1].startsWith('--') ? args[++i] : previousDemo;
    } else if (arg === '--test-stack' && options.environment === 'development' && args[i + 1] && !args[i + 1].startsWith('--')) {
      options.environment = 'test-stack';
      options.test = resolve(args[++i]);
    } else if (['--resume', '--restore'].includes(arg) && !options.backup && args[i + 1] && !args[i + 1].startsWith('--')) {
      options.backup = resolve(args[++i]);
      options.restore = arg === '--restore';
    } else throw new Error(usage);
  }
  if (options.backup && options.mode !== 'apply') throw new Error(usage);
  return options;
}

function ownedTarget(options) {
  delete process.env.SUPABASE_STACK;
  let stack;
  if (options.environment === 'development') {
    stack = stackConnection();
    if (![projectRoot, join(projectRoot, 'infrastructure')].includes(stack.identity.project_root)) {
      throw new Error('이 저장소의 개발 스택만 선택할 수 있습니다.');
    }
  } else {
    if (options.demo && (!/^[a-f\d]{12}$/.test(options.demo) || options.demo === currentDemo)) {
      throw new Error('현재 체험은 보호됩니다. 이전 체험 경로의 식별자를 확인해 주세요.');
    }
    const root = options.test ?? join(home, '.find-friend-demo-' + options.demo);
    const testRoot = /^(?:\.find-friend-test-|\.find-friend-legacy-test-)[a-z\d]{6}$/i.test(basename(root));
    if (options.test && (!testRoot || ![home, '/private/tmp', '/tmp'].includes(dirname(root)))) {
      throw new Error('이 저장소에서 만든 격리 테스트 스택 경로를 지정해 주세요.');
    }
    const owner = join(root, 'owner');
    const workdir = join(root, 'infrastructure');
    const config = join(workdir, 'supabase/config.toml');
    if (![root, workdir, owner, config].every((path) => lstatSync(path, { throwIfNoEntry: false }) && realpathSync(path) === path)
      || readFileSync(owner, 'utf8') !== projectRoot) {
      throw new Error('저장소 소유 표식이 있는 로컬 스택을 찾을 수 없습니다.');
    }
    const sections = Object.fromEntries(readFileSync(config, 'utf8').split(/^\[([\w.]+)\]\s*$/m)
      .slice(1).reduce((pairs, value, i, parts) => i % 2 === 0 ? [...pairs, [value, parts[i + 1]]] : pairs, []));
    if (options.demo && !readFileSync(config, 'utf8').startsWith('project_id = "dongne-friend-demo-' + options.demo + '"\n')) {
      throw new Error('이전 체험의 스택 설정이 일치하지 않습니다.');
    }
    const port = (section) => sections[section]?.match(/^port\s*=\s*(\d+)\s*$/m)?.[1];
    const apiPort = port('api');
    const dbPort = port('db');
    if (!apiPort || !dbPort || ['54321', '54322'].includes(apiPort) || ['54321', '54322'].includes(dbPort)) {
      throw new Error('격리 스택의 API 및 DB 포트를 확인해 주세요.');
    }
    stack = stackConnection({ workdir, apiPort, dbPort });
    if (stack.identity.project_root !== workdir) throw new Error('등록된 스택 경로가 일치하지 않습니다.');
  }
  const database = new URL(stack.env.DB_URL);
  if (stack.identity.name !== 'default' || !idPattern.test(stack.identity.id)
    || database.protocol !== 'postgresql:' || database.pathname !== '/postgres' || database.search || database.hash) {
    throw new Error('스택 ID 또는 로컬 PostgreSQL 주소가 일치하지 않습니다.');
  }
  const pgEnv = {
    PATH: process.env.PATH, PGHOST: database.hostname, PGPORT: database.port, PGDATABASE: 'postgres',
    PGUSER: decodeURIComponent(database.username), PGPASSWORD: decodeURIComponent(database.password),
    PGCONNECT_TIMEOUT: '10', PGOPTIONS: '-c lock_timeout=5000 -c statement_timeout=120000',
  };
  return { ...stack, id: stack.identity.id, pgEnv, address: database.hostname + ':' + database.port };
}

function sql(stack, input, vars = {}) {
  try {
    return execFileSync('psql', ['-X', '-qAt', '-v', 'ON_ERROR_STOP=1',
      ...Object.entries(vars).flatMap(([key, value]) => ['-v', key + '=' + value])], {
      input, env: stack.pgEnv, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'], maxBuffer: 16 * 1024 * 1024,
    }).trim();
  } catch (error) {
    // PostgreSQL DETAIL can include row contents, including rows excluded from the plan.
    const detail = error.stderr?.split('\n').find((line) => line.startsWith('ERROR:'));
    const reason = detail?.replace(/^ERROR:\s*/, '') ?? 'PostgreSQL execution failed';
    const safe = /^(?:Local fixture authorization is required|Interactive demo is protected|Current demo fixtures are protected|Fixture plan changed after backup|Fixture user survived cleanup|Dependent rows prevented cleanup \(constraint \w+\)|canceling statement due to lock timeout)$/.test(reason);
    throw new Error(safe ? reason : '정리 SQL 실행 실패. 로컬 PostgreSQL과 스키마 상태를 확인해 주세요.');
  }
}

function fixtureQuery(stack, options, operation, expected, recovery) {
  const read = "pg_temp.read_fixture_graph(:'target_env', :'demo_recipe', :'stack_id', :'apply'::boolean)";
  const apply = operation === 'delete';
  const query = operation ? `pg_temp.${operation}_fixture_graph(${read}, :'expected'::jsonb)` : read;
  return sql(stack, planSql + '\n' + (apply ? 'begin;' : 'begin isolation level repeatable read read only;')
    + '\nselect ' + query + ';\n' + (recovery ? recovery.trim().slice('begin;'.length, -'commit;'.length)
      + '\nset constraints all immediate;\n' : '')
    + (apply && !recovery ? '\ncommit;' : '\nrollback;'),
  { target_env: options.environment, demo_recipe: options.demo === previousDemo ? 'v13.1' : options.demo === originalDemo ? 'classic' : '', stack_id: stack.id,
    apply: String(apply), ...(operation ? { expected: JSON.stringify(expected) } : {}) });
}

function privateDirectory(path) {
  const info = lstatSync(path);
  if (!info.isDirectory() || realpathSync(path) !== path || (info.mode & 0o077) || info.uid !== process.getuid()) {
    throw new Error('백업 디렉터리 경로와 소유 권한을 확인해 주세요.');
  }
}

function saveManifest(path, manifest) {
  const staged = join(path, randomUUID() + '.next');
  writeFileSync(staged, JSON.stringify(manifest, null, 2) + '\n', { flag: 'wx', mode: 0o600, flush: true });
  renameSync(staged, join(path, 'manifest.json'));
}

async function backup(stack, storage, options, expected) {
  mkdirSync(backupBase, { mode: 0o700, recursive: true });
  privateDirectory(backupBase);
  const path = mkdtempSync(join(backupBase, stack.id.slice(0, 12) + '-'));
  console.log('복구 백업 경로 ' + path);
  const database = fixtureQuery(stack, options, 'backup', expected);
  if (!database.startsWith('begin;\n') || !database.endsWith('\ncommit;')) throw new Error('DB 복구 파일 검증에 실패했습니다.');
  writeFileSync(join(path, 'database-restore.sql'), database + '\n', { mode: 0o600, flag: 'wx', flush: true });
  const files = {};
  for (const object of expected.objects) {
    const { data, error } = await storage.from(object.bucket).download(object.name);
    if (error) throw new Error('스토리지 백업 실패. 삭제 전에 중단했습니다.');
    const body = Buffer.from(await data.arrayBuffer());
    writeFileSync(join(path, object.id), body, { mode: 0o600, flag: 'wx', flush: true });
    files[object.id] = { sha256: createHash('sha256').update(body).digest('hex'), contentType: data.type };
  }
  const manifest = { stackId: stack.id, environment: options.environment, address: stack.address, phase: 'prepared', plan: expected, files,
    databaseSha256: createHash('sha256').update(database + '\n').digest('hex') };
  saveManifest(path, manifest);
  return { path, manifest };
}

function readBackup(stack, options) {
  privateDirectory(backupBase);
  const path = options.backup;
  if (dirname(path) !== backupBase || !basename(path).startsWith(stack.id.slice(0, 12) + '-')) {
    throw new Error('이 스택의 백업 디렉터리를 지정해 주세요.');
  }
  privateDirectory(path);
  const file = join(path, 'manifest.json');
  if (!lstatSync(file).isFile() || realpathSync(file) !== file) throw new Error('백업 목록 파일 경로가 일치하지 않습니다.');
  const manifest = JSON.parse(readFileSync(file, 'utf8'));
  if (manifest.stackId !== stack.id || manifest.environment !== options.environment || manifest.address !== stack.address
    || !['prepared', 'committed', 'complete', 'restoring', 'restored'].includes(manifest.phase)) throw new Error('백업의 대상 스택이 다릅니다.');
  return { path, manifest };
}

function checkedFile(path, file, sha256) {
  const source = join(path, file);
  if (!lstatSync(source).isFile() || realpathSync(source) !== source) throw new Error('복구 파일 경로를 확인해 주세요.');
  const data = readFileSync(source);
  if (createHash('sha256').update(data).digest('hex') !== sha256) throw new Error('복구 파일의 체크섬이 일치하지 않습니다.');
  return data;
}

async function restore(stack, storage, { path, manifest }) {
  if (manifest.phase === 'restored') return console.log('이 백업을 이미 복구했습니다.');
  if (!['committed', 'complete', 'restoring'].includes(manifest.phase)) throw new Error('삭제가 커밋된 백업을 선택해 주세요.');
  const database = checkedFile(path, 'database-restore.sql', manifest.databaseSha256);
  for (const object of manifest.plan.objects) checkedFile(path, object.id, manifest.files[object.id]?.sha256);
  if (manifest.phase !== 'restoring') {
    sql(stack, database);
    manifest.phase = 'restoring';
    saveManifest(path, manifest);
  }
  for (const object of manifest.plan.objects) {
    const file = manifest.files[object.id];
    const data = checkedFile(path, object.id, file.sha256);
    const existing = databaseState(stack, manifest).objects.find((entry) => entry.bucket === object.bucket && entry.name === object.name);
    if (existing) {
      const { data: current, error } = await storage.from(object.bucket).download(object.name);
      if (![object.account, null].includes(existing.owner) || error
        || createHash('sha256').update(Buffer.from(await current.arrayBuffer())).digest('hex') !== file.sha256) {
        throw new Error('복구할 스토리지 경로에 다른 객체가 있습니다.');
      }
    } else {
      const { error } = await storage.from(object.bucket).upload(object.name, data, { contentType: file.contentType, upsert: false });
      if (error) throw new Error('스토리지 복구 실패. 같은 백업으로 --restore를 다시 실행해 주세요.');
    }
    sql(stack, `update storage.objects set owner_id=:'owner' where bucket_id=:'bucket' and name=:'name' and owner_id is null;`,
      { owner: object.account, bucket: object.bucket, name: object.name });
  }
  manifest.phase = 'restored';
  saveManifest(path, manifest);
  console.log('DB와 스토리지 백업 복구를 완료했습니다.');
}

function databaseState(stack, manifest) {
  return JSON.parse(sql(stack, `
begin read only;
select jsonb_build_object(
  'accounts',(select count(*) from auth.users u where u.id::text in (select jsonb_array_elements_text(:'accounts'::jsonb))),
  'objects',(select coalesce(jsonb_agg(jsonb_build_object('id',o.id,'bucket',o.bucket_id,'name',o.name,'version',o.version,
    'owner',coalesce(o.owner_id,o.owner::text),'referenced',o.bucket_id='profile-photos' and (
      exists(select 1 from public.profiles p where p.photo_path=o.name)
      or exists(select 1 from public.face_verifications v where v.photo_path=o.name)))),'[]')
    from storage.objects o, jsonb_to_recordset(:'objects'::jsonb) f(id uuid,bucket text,name text)
    where o.id=f.id or (o.bucket_id,o.name)=(f.bucket,f.name)));
rollback;
`, { accounts: JSON.stringify(manifest.plan.accounts), objects: JSON.stringify(manifest.plan.objects) }));
}

async function removeStorage(stack, storage, backupInfo) {
  const { path, manifest } = backupInfo;
  const state = databaseState(stack, manifest);
  if (state.accounts) throw new Error('정리 계정이 남아 있어 스토리지를 삭제할 수 없습니다.');
  for (const current of state.objects) {
    const object = manifest.plan.objects.find((item) => item.id === current.id);
    if (!object || current.referenced || ![object.account, null].includes(current.owner)
      || ['bucket', 'name', 'version'].some((key) => object[key] !== current[key])
      || !lstatSync(join(path, current.id), { throwIfNoEntry: false })?.isFile()) {
      throw new Error('스토리지 객체 또는 백업이 변경되어 중단했습니다.');
    }
    checkedFile(path, object.id, manifest.files[object.id]?.sha256);
    const { error } = await storage.from(object.bucket).remove([object.name]);
    if (error) throw new Error('스토리지 삭제 실패. 같은 대상과 백업 경로로 --resume을 실행해 주세요.');
  }
  if (databaseState(stack, manifest).objects.length) throw new Error('스토리지 객체가 남았습니다. --resume을 실행해 주세요.');
  manifest.phase = 'complete';
  saveManifest(path, manifest);
  return state.objects.length;
}

export async function runCleanup(args) {
  const options = parse(args);
  const stack = ownedTarget(options);
  const context = { environment: options.environment, address: stack.address, stackId: stack.id };
  const expected = JSON.parse(fixtureQuery(stack, options));
  const { objects, ...inventory } = expected;
  console.log(JSON.stringify({ ...context, ...inventory,
    storage: objects.map(({ id, bucket }) => ({ id, bucket })) }, null, 2));
  if (options.mode === 'dry-run') return;
  if (!options.backup && Object.keys(expected.tables).length === 0) {
    console.log('삭제 대상 없음. 이전 실행의 스토리지 정리가 중단되었다면 백업 경로로 --resume을 실행하세요.');
    return;
  }
  if (!stack.env.SERVICE_ROLE_KEY) throw new Error('로컬 Storage 연결에 필요한 서비스 권한을 찾을 수 없습니다.');
  const { storage } = createClient(stack.env.API_URL, stack.env.SERVICE_ROLE_KEY, { auth: {
    persistSession: false, autoRefreshToken: false, detectSessionInUrl: false,
  }, global: { fetch: (url, init) => fetch(url, { ...init, redirect: 'error', signal: AbortSignal.timeout(15000) }) } });
  const saved = options.backup ? readBackup(stack, options) : await backup(stack, storage, options, expected);
  if (options.restore) return restore(stack, storage, saved);
  if (['restoring', 'restored'].includes(saved.manifest.phase)) throw new Error('복구 중인 백업입니다. --restore를 사용해 주세요.');
  if (saved.manifest.phase === 'complete') {
    if (databaseState(stack, saved.manifest).objects.length) throw new Error('완료한 백업 경로에 새 스토리지 객체가 있습니다.');
    console.log('이 백업의 정리가 이미 완료되었습니다.');
    return;
  }
  if (saved.manifest.phase === 'prepared') {
    const stillPlanned = saved.manifest.plan.digest === expected.digest;
    const pendingAccounts = databaseState(stack, saved.manifest).accounts;
    if (stillPlanned) {
      const recovery = checkedFile(saved.path, 'database-restore.sql', saved.manifest.databaseSha256).toString('utf8');
      for (const object of saved.manifest.plan.objects) checkedFile(saved.path, object.id, saved.manifest.files[object.id]?.sha256);
      fixtureQuery(stack, options, 'delete', saved.manifest.plan, recovery);
      console.log(fixtureQuery(stack, options, 'delete', saved.manifest.plan));
    }
    else if (pendingAccounts || Object.keys(expected.tables).length || !saved.manifest.plan.accounts.length) {
      throw new Error('백업 시점과 DB를 비교해 복구 상태를 확인해 주세요.');
    }
    saved.manifest.phase = 'committed';
    saveManifest(saved.path, saved.manifest);
  }
  try {
    const count = await removeStorage(stack, storage, saved);
    console.log('스토리지 삭제 ' + count + '건. DB 및 스토리지 정리를 확인했습니다.');
  } catch (error) {
    throw new Error(error.message + ' 백업 경로 ' + saved.path);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  runCleanup(process.argv.slice(2)).catch((error) => {
    console.error(error.message);
    process.exitCode = 1;
  });
}
