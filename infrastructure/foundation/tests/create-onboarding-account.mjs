// Run only from infrastructure/foundation after local.sh start/reset.
// Prints synthetic credentials and public key for a local Debug simulator.
import {execFileSync} from 'node:child_process';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';
import {existsSync} from 'node:fs';

const mode = process.argv[2];
assert.ok(process.argv.length <= 3 && [undefined, 'partial-consent', 'underage'].includes(mode));
assert.ok(existsSync('supabase/migrations/202612210004_owner_onboarding_decisions.sql'));
assert.ok(!existsSync('supabase/.temp/project-ref'));
assert.ok(!process.env.SUPABASE_WORKDIR && !process.env.DOCKER_HOST && !process.env.DOCKER_CONTEXT);
assert.ok(execFileSync('docker',['context','inspect','--format','{{.Endpoints.docker.Host}}'],{encoding:'utf8'}).trim().startsWith('unix:///'));
const sql = args => execFileSync('psql', ['-X','-h','127.0.0.1','-p','55322','-U','postgres','-d','postgres','-qAt','-v','ON_ERROR_STOP=1',...args], {
  encoding:'utf8', env:{PATH:process.env.PATH,PGPASSWORD:'postgres',PGCONNECT_TIMEOUT:'5',PGSSLMODE:'disable'}
}).trim();
const marker = sql(['-c', "select to_regclass('reel_private.deletion_request') is not null"]);
assert.equal(marker,'t','Foundation R1-B marker missing');
const cfg=JSON.parse(execFileSync('npm',['exec','--offline','--package=supabase@3.5.0','--','supabase','--workdir',process.cwd(),'status','-o','json'],{encoding:'utf8',stdio:['ignore','pipe','ignore']}));
const base='http://127.0.0.1:55321';
assert.equal(cfg.API_URL,base);
const publicKey=cfg.PUBLISHABLE_KEY??cfg.ANON_KEY;
assert.ok(publicKey&&cfg.SERVICE_ROLE_KEY);
const email='synthetic-'+randomUUID()+'@example.invalid',password=randomUUID();
const response=await fetch(base+'/auth/v1/admin/users',{method:'POST',redirect:'error',
 headers:{apikey:cfg.SERVICE_ROLE_KEY,authorization:'Bearer '+cfg.SERVICE_ROLE_KEY,'content-type':'application/json'},
 body:JSON.stringify({email,password,email_confirm:true})});
assert.ok(response.ok,'local synthetic account creation failed');
if (mode) {
  async function post(path, body, token) {
    const res = await fetch(base + path, {
      method:'POST', redirect:'error', headers:{apikey:publicKey, ...(token ? {authorization:'Bearer '+token} : {}), 'content-type':'application/json'},
      body:JSON.stringify(body)
    });
    assert.ok(res.ok, path.split('?')[0] + ' HTTP ' + res.status);
    return res.json();
  }
  const {access_token:token} = await post('/auth/v1/token?grant_type=password', {email,password});
  const {data:account} = await post('/rest/v1/rpc/identity_ensure_account', {}, token);
  if (mode === 'partial-consent') {
    const {data:policies} = await post('/rest/v1/rpc/policy_consent_get', {}, token);
    const terms = policies.find(policy => policy.policyId === 'terms' && policy.required);
    assert.ok(terms);
    await post('/rest/v1/rpc/policy_consent_record', {
      p_policy_id:terms.policyId, p_version:terms.version, p_granted:true, p_idempotency_key:randomUUID()
    }, token);
  }
  await post('/rest/v1/rpc/identity_end_session', {}, token);
  if (mode === 'underage') {
    assert.match(account.accountId, /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/);
    // Same isolated account-state fixture used in profile-http.mjs.
    sql(['-c', `begin; select reel_private.change_account_guard('${account.accountId}',false); update reel_private.user_account set account_state='underage' where id='${account.accountId}'; commit;`]);
  }
}
console.log(JSON.stringify({email,password,publicKey}));
