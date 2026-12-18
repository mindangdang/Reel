import assert from 'node:assert/strict';
import { Buffer } from 'node:buffer';
import { execFileSync } from 'node:child_process';
import { createClient } from '@supabase/supabase-js';
import { verifiedTestStack } from '../../../scripts/test-stack.mjs';

const { env, pgEnv } = verifiedTestStack();
const auth = { persistSession:false, autoRefreshToken:false, detectSessionInUrl:false };
const service = createClient(env.API_URL,env.SERVICE_ROLE_KEY,{auth});
const member = createClient(env.API_URL,env.PUBLISHABLE_KEY,{auth});
const room = '20000000-0000-4000-8000-000000000004';
const options = { input: '', env: pgEnv, encoding:'utf8', stdio:['pipe','pipe','pipe'] };
const sql = (input) => execFileSync('psql',['-XqAt','-v','ON_ERROR_STOP=1'],{ ...options,input }).trim();

const pg = sql('show server_version;');
sql(`insert into public.messages(group_id,kind,body,created_at)
  select '${room}','SYSTEM','Synthetic benchmark '||n,app_private.clock()-n*interval '1 second'
  from generate_series(1,1200) n;
  analyze public.messages;`);
const { data: link, error } = await service.auth.admin.generateLink({type:'magiclink',email:'neighbor01@example.invalid'});
assert.equal(error,null,error?.message);
const { error: authError } = await member.auth.verifyOtp({type:'magiclink',token_hash:link.properties.hashed_token});
assert.equal(authError,null,authError?.message);

const rpc = (action, body) => ['app_query',{action,body}];
const cases = [['self',...rpc('self',{})],['chat',...rpc('chat',{id:room})],
  ['chat_history',...rpc('chat',{id:room,beforeAt:'2030-01-01T00:00:00Z',beforeId:'10000000-0000-4000-8000-000000000001'})]];
if (sql("select to_regprocedure('public.native_onboarding_v1(text,jsonb)') is not null")==='t') {
  cases.push(['onboarding','native_onboarding_v1',{action:'status',body:{}}],
    ['catalog','interest_catalog_v1',{}],['popularity','interest_popularity_v1',{}],
    ['native_chat','group_messages_page',{body:{id:room}}]);
}
for (const [name, functionName, params] of cases) {
  const samples = [];
  let result;
  for (let index=0;index<35;index+=1) {
    const started = performance.now();
    const response = await member.rpc(functionName,params);
    assert.equal(response.error,null,response.error?.message);
    if (index>=5) samples.push(performance.now()-started);
    result = response.data;
  }
  samples.sort((a,b)=>a-b);
  console.log(JSON.stringify({ name, pg, samples:samples.length, fixtureMessages:1200, errors:0,
    bytes:Buffer.byteLength(JSON.stringify(result)), p50:Math.round(samples[15]*100)/100,
    p95:Math.round(samples[28]*100)/100 }));
}
const plan = JSON.parse(sql(`explain (analyze,buffers,format json)
  select id,created_at from public.messages where group_id='${room}' order by created_at desc,id desc limit 60;`))[0];
const shape = (node) => ({ type:node['Node Type'], index:node['Index Name'], rows:node['Actual Rows'],
  hits:node['Shared Hit Blocks'], children:node.Plans?.map(shape) });
console.log(JSON.stringify({ query:'group cursor',plan:shape(plan.Plan),executionMs:plan['Execution Time'] }));
