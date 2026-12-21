// Run only from infrastructure/foundation after local.sh start/reset.
// Prints synthetic credentials and public key for a local Debug simulator.
import {execFileSync} from 'node:child_process';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';
import {existsSync} from 'node:fs';

assert.ok(existsSync('supabase/migrations/202612210004_owner_onboarding_decisions.sql'));
assert.ok(!existsSync('supabase/.temp/project-ref'));
assert.ok(!process.env.SUPABASE_WORKDIR && !process.env.DOCKER_HOST && !process.env.DOCKER_CONTEXT);
assert.ok(execFileSync('docker',['context','inspect','--format','{{.Endpoints.docker.Host}}'],{encoding:'utf8'}).trim().startsWith('unix:///'));
const marker=execFileSync('psql',['-X','-h','127.0.0.1','-p','55322','-U','postgres','-d','postgres','-qAt','-c',"select to_regclass('reel_private.deletion_request') is not null"],{encoding:'utf8',env:{PATH:process.env.PATH,PGPASSWORD:'postgres',PGCONNECT_TIMEOUT:'5',PGSSLMODE:'disable'}}).trim();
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
console.log(JSON.stringify({email,password,publicKey}));
