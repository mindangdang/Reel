import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { createClient } from '@supabase/supabase-js';
import { verifiedTestStack } from '../../scripts/test-stack.mjs';

assert.equal(process.platform,'darwin','The native acceptance suite requires a macOS simulator');
const { env } = verifiedTestStack();
const sim = process.env.SIMULATOR;
const derived = process.env.DERIVED;
const result = process.env.REEL_NATIVE_RESULT;
assert.match(sim ?? '',/^[0-9A-Fa-f-]{36}$/);
assert.ok(derived && result);
const service = createClient(env.API_URL,env.SERVICE_ROLE_KEY,{auth:{persistSession:false}});
const room='20000000-0000-4000-8000-000000000004';
const users = [];
for (const number of [1,2,30]) {
  const id='10000000-0000-4000-8000-'+String(number).padStart(12,'0');
  const password=randomBytes(24).toString('base64url');
  const { data,error }=await service.auth.admin.updateUserById(id,{password});
  assert.equal(error,null,'Could not initialize isolated Auth fixture');
  users.push({id,email:data.user.email,password});
}
const configuration={url:env.API_URL,key:env.PUBLISHABLE_KEY,room,users};
const args=['test','-project','Reel.xcodeproj','-scheme','Reel','-destination','platform=iOS Simulator,id='+sim,
  '-derivedDataPath',derived+'/debug','-only-testing:ReelUITests/NativeBackendUITests',
  '-resultBundlePath',result,'CODE_SIGNING_ALLOWED=NO'];
execFileSync('xcodebuild',args,{cwd:new URL('..',import.meta.url),
  env:{...process.env,TEST_RUNNER_REEL_TEST_CONFIGURATION:JSON.stringify(configuration)},stdio:'inherit',timeout:25*60_000});
