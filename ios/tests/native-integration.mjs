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
for (const number of [1,2,3,4,30]) {
  const id='10000000-0000-4000-8000-'+String(number).padStart(12,'0');
  const password=randomBytes(24).toString('base64url');
  const { data,error }=await service.auth.admin.updateUserById(id,{password});
  assert.equal(error,null,'Could not initialize isolated Auth fixture');
  users.push({id,email:data.user.email,password});
}
const configuration={url:env.API_URL,key:env.PUBLISHABLE_KEY,room,users};
// Fail at the backend boundary if the synthetic account cannot actually enter
// the app, rather than waiting for an unrelated UI element to time out.
assert.ok(env.PUBLISHABLE_KEY.startsWith('sb_publishable_'), 'Fixture requires a publishable key');
const client = createClient(env.API_URL,env.PUBLISHABLE_KEY,{auth:{persistSession:false}});
const { data: signedIn, error: signInError } = await client.auth.signInWithPassword({
  email: users[0].email, password: users[0].password,
});
assert.ok(!signInError, 'Isolated fixture password sign-in failed');
assert.equal(signedIn.user?.id, users[0].id, 'Fixture signed in as the wrong user');
const { data: onboarding, error: onboardingError } = await client.rpc('native_onboarding_v1', {
  action: 'status', body: {},
});
assert.ok(!onboardingError, 'Native onboarding status failed');
assert.equal(onboarding?.active, true, 'Fixture account must be active');
assert.equal(onboarding?.consented, true, 'Fixture account must have accepted the current policy');
for (const user of users.slice(1)) {
  const peer = createClient(env.API_URL,env.PUBLISHABLE_KEY,{auth:{persistSession:false}});
  const { data, error } = await peer.auth.signInWithPassword({ email:user.email, password:user.password });
  assert.ok(!error, 'Fixture peer password sign-in failed');
  assert.equal(data.user?.id, user.id, 'Fixture peer signed in as the wrong user');
}
const args=['test','-project','Reel.xcodeproj','-scheme','Reel','-destination','platform=iOS Simulator,id='+sim,
  '-derivedDataPath',derived+'/debug','-only-testing:ReelUITests/NativeBackendUITests',
  '-resultBundlePath',result,'CODE_SIGNING_ALLOWED=YES','CODE_SIGN_IDENTITY=-'];
execFileSync('xcodebuild',args,{cwd:new URL('..',import.meta.url),
  env:{...process.env,TEST_RUNNER_REEL_TEST_CONFIGURATION:JSON.stringify(configuration)},stdio:'inherit',timeout:25*60_000});
