// Disposable local Auth/PostgREST/Storage only; no printed credentials.
import {execFileSync} from 'node:child_process';
import {randomUUID as key} from 'node:crypto';
import assert from 'node:assert/strict';
import {fixturePNG,invalidPNGs,swiftPNG} from './png-fixture.mjs';
const cfg=JSON.parse(execFileSync('npm',['exec','--offline','--package=supabase@3.5.0','--','supabase','--workdir',process.cwd(),'status','-o','json'],{encoding:'utf8',stdio:['ignore','pipe','ignore']}));
const base='http://127.0.0.1:55321';
assert.equal(cfg.API_URL,base);
const anon=cfg.PUBLISHABLE_KEY??cfg.ANON_KEY,admin=cfg.SERVICE_ROLE_KEY;assert.ok(anon&&admin);
const req=(path,token,body,method='POST',type='application/json',apiKey=anon)=>fetch(base+path,{
 method,redirect:'error',headers:{apikey:apiKey,...(token?{authorization:'Bearer '+token}:{}),'content-type':type},
 ...(body===undefined?{}:{body:type==='application/json'?JSON.stringify(body):body})
});
const rpc=(name,t,body={})=>req('/rest/v1/rpc/'+name,t,body);
async function ok(r,label){assert.ok(r.ok,label+' HTTP '+r.status+' '+(r.ok?'':await r.text()));return (await r.json()).data;}
async function no(r,status,code){assert.equal(r.ok,false);if(status)assert.equal(r.status,status);if(code){const b=await r.json();assert.equal(b.message??b.error?.code,code);}}
async function account(){
 const credentials={email:'synthetic-'+key()+'@example.invalid',password:key()};
 assert.ok((await req('/auth/v1/admin/users',admin,{...credentials,email_confirm:true},'POST','application/json',admin)).ok);
 const r=await req('/auth/v1/token?grant_type=password',null,credentials);assert.ok(r.ok);
 const session=await r.json();const c=await ok(await rpc('identity_ensure_account',session.access_token),'ensure');
 return {token:session.access_token,id:c.accountId,refresh:session.refresh_token,credentials};
}
function sql(input){return execFileSync('psql',['-X','-h','127.0.0.1','-p','55322','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-qAt'],{
 env:{PATH:process.env.PATH,PGPASSWORD:'postgres',PGCONNECT_TIMEOUT:'5',PGSSLMODE:'disable'},input,encoding:'utf8'}).trim();}
// R1-C client order: status before account creation, then independent
// partial saves and process-relaunch style Auth refresh, without demo flags.
async function verticalSlice(){
 const credentials={email:'synthetic-'+key()+'@example.invalid',password:key()};
 assert.ok((await req('/auth/v1/admin/users',admin,{...credentials,email_confirm:true},'POST','application/json',admin)).ok);
 let session=await (await req('/auth/v1/token?grant_type=password',null,credentials)).json();
 let t=session.access_token;
 await no(await rpc('account_status_get',t),404,'RESOURCE_NOT_FOUND');
 const c=await ok(await rpc('identity_ensure_account',t),'vertical ensure');
 assert.equal(c.registrationComplete,false);
 assert.equal((await ok(await rpc('account_status_get',t),'vertical status')).accountState,'normal');
 const policies=await ok(await rpc('policy_consent_get',t),'vertical policy list');
 for(const policy of policies.filter(p=>p.required)){
  await ok(await rpc('policy_consent_record',t,{p_policy_id:policy.policyId,p_version:policy.version,p_granted:true,p_idempotency_key:key()}),'vertical consent');
 }
 let draft=await ok(await rpc('registration_intent_get',t),'vertical consent checkpoint');
 assert.ok(!draft.missingItems.includes('CONSENT_REQUIRED'));
 for(const patch of [{region:'마포구'},{nickname:'합성계정'},{intro:'합성 테스트 프로필입니다'},{interestIds:['coffee','run','book']}]){
  await ok(await rpc('profile_save',t,{p_patch:patch,p_revision:draft.profile.revision,p_idempotency_key:key()}),'vertical partial save');
  draft=await ok(await rpc('registration_intent_get',t),'vertical checkpoint');
 }
 const res=await req('/auth/v1/token?grant_type=refresh_token',null,{refresh_token:session.refresh_token});assert.ok(res.ok);
 session=await res.json();t=session.access_token;
 draft=await ok(await rpc('registration_intent_get',t),'vertical relaunch');
 assert.equal(draft.profile.nickname,'합성계정');
 assert.deepEqual(draft.missingItems,['PHOTO_REQUIRED']);
 const {photoId}=await ok(await rpc('profile_photo_reserve',t,{p_idempotency_key:key()}),'vertical reserve');
 const path='/functions/v1/profile-photo?photoId='+photoId,png=swiftPNG();
 assert.ok((await req(path,t,png,'POST','image/png')).ok);
 assert.equal((await ok(await rpc('profile_get',t),'vertical pending')).pendingPhotoId,photoId);
 await ok(await rpc('profile_photo_commit',t,{p_photo_id:photoId,p_idempotency_key:key()}),'vertical commit');
 const completed=await ok(await rpc('registration_complete',t,{p_idempotency_key:key()}),'vertical complete');
 assert.equal(completed.registrationComplete,true);assert.equal(completed.matchingEligible,false);
 assert.equal(completed.passStatus,'not_started');assert.equal(completed.faceStatus,'not_started');
 const after=await ok(await rpc('registration_intent_get',t),'vertical completed resume');
 assert.equal(after.capability.registrationComplete,true);assert.deepEqual(after.missingItems,[]);
 assert.deepEqual(Buffer.from(await (await req(path,t,undefined,'GET','image/png')).arrayBuffer()),png);
 console.log('R1-C real-JWT vertical checkpoints passed');
}
await verticalSlice();
const a=await account(),b=await account(),t=a.token,u=b.token;
const resume=t=>rpc('registration_intent_get',t);
const save=(t,patch,revision,id=key())=>rpc('profile_save',t,{p_patch:patch,p_revision:revision,p_idempotency_key:id});
const consent=(t,policy,grant=true,id=key(),version='local-v1')=>rpc('policy_consent_record',t,{p_policy_id:policy,p_version:version,p_granted:grant,p_idempotency_key:id});
const complete=(t,id=key())=>rpc('registration_complete',t,{p_idempotency_key:id});
await no(await resume(null));await no(await resume(admin));
const initial=await ok(await resume(t),'initial');assert.equal(initial.capability.registrationComplete,false);assert.ok(initial.missingItems.includes('CONSENT_REQUIRED'));
await no(await complete(t),403,'REGISTRATION_INCOMPLETE');
await no(await consent(t,'terms',true,key(),'stale'),409,'CONSENT_VERSION_STALE');
const ck=key();await Promise.all(Array.from({length:4},async()=>ok(await consent(t,'terms',true,ck),'duplicate consent')));
await no(await consent(t,'marketing',true,ck),422,'IDEMPOTENCY_KEY_CONFLICT');
await ok(await consent(t,'privacy'),'privacy');await ok(await consent(t,'location'),'location');
await no(await complete(t),403,'REGISTRATION_INCOMPLETE');
await ok(await consent(t,'marketing',true),'optional opt-in');await ok(await consent(t,'marketing',false),'optional opt-out');
await no(await save(t,{latitude:37.5,longitude:127},0),422,'VALIDATION_FAILED');
await no(await save(t,{registrationComplete:true},0),422,'VALIDATION_FAILED');
await no(await save(t,{region:'서울특별시'},0),422,'VALIDATION_FAILED');
await no(await save(t,{interestIds:['run','run','coffee']},0),422,'VALIDATION_FAILED');
const sk=key(),patch={nickname:'테스트',intro:'주말마다 산책을 해요',region:'마포구',interestIds:['run','coffee','book'],age:25,gender:'male'};
const results=await Promise.all(Array.from({length:4},async()=>ok(await save(t,patch,0,sk),'same save')));
assert.ok(results.every(r=>r.revision===1));
await no(await save(t,{nickname:'다른 이름'},0,sk),422,'IDEMPOTENCY_KEY_CONFLICT');
await no(await save(t,{nickname:'새 이름'},0),409,'VERSION_CONFLICT');
assert.equal((await ok(await resume(t),'resume')).profile.nickname,'테스트');
assert.equal((await ok(await resume(u),'other')).profile.nickname,null);
await no(await rpc('profile_get',t,{account_id:b.id}));
await no(await req('/rest/v1/profile?account_id=eq.'+b.id,t,undefined,'GET'));
await no(await complete(t),403,'REGISTRATION_INCOMPLETE');
const regkey=key();
assert.equal((await ok(await resume(t),'default disclosure')).profile.candidatePhotoDisclosure,true);
assert.ok((await ok(await resume(t),'missing photo')).missingItems.includes('PHOTO_REQUIRED'));
assert.equal((await ok(await resume(t),'demographics')).profile.age,25);
assert.equal((await ok(await resume(t),'verified age')).profile.verifiedAge,null);
await no(await save(t,{verifiedAge:25,verifiedGender:'male'},1),422,'VALIDATION_FAILED');
await no(await save(t,{optional:{height:170,mbti:'INTJ'}},1),422,'VALIDATION_FAILED');
await no(await save(t,{age:-1},1),422,'VALIDATION_FAILED');
await no(await save(t,{gender:'verified'},1),422,'VALIDATION_FAILED');
await no(await save(t,{interestIds:['run','book','unknown']},1),422,'VALIDATION_FAILED');
await no(await save(t,{interestIds:['run','book']},1),422,'VALIDATION_FAILED');
await no(await save(t,{nickname:'가'.repeat(25)},1),422,'VALIDATION_FAILED');
await no(await save(t,{intro:'가'.repeat(4)},1),422,'VALIDATION_FAILED');
await no(await save(t,{intro:'가'.repeat(101)},1),422,'VALIDATION_FAILED');
await no(await consent(t,'disclosure',true,key(),'stale'),409,'CONSENT_VERSION_STALE');
assert.equal((await ok(await rpc('interest_catalog',t),'catalog')).length,178);
const reserve=async(t,id=key())=>(await ok(await rpc('profile_photo_reserve',t,{p_idempotency_key:id}),'reserve')).photoId;
const photo=(id,t,body)=>req('/functions/v1/profile-photo?photoId='+id,t,body,body?'POST':'GET','image/png');
const commit=(id,t,k=key())=>rpc('profile_photo_commit',t,{p_photo_id:id,p_idempotency_key:k});
const remove=(id,t,k=key())=>rpc('profile_photo_delete',t,{p_photo_id:id,p_idempotency_key:k});
const png=swiftPNG();
const rk=key(),id=await reserve(t,rk);assert.equal(await reserve(t,rk),id);
await no(await commit(id,t),409,'INVALID_STATE');await no(await photo(id,u,png),404);
await no(await photo(id,t),404);await no(await photo(id,t,Buffer.from('not png')),422);
for(const [name,bytes] of Object.entries(invalidPNGs())){
 const response=await photo(id,t,bytes);
 assert.equal(response.status,422,name);
 await no(response,422,'VALIDATION_FAILED');
}
await no(await commit(id,t),409,'INVALID_STATE');
// All other registration prerequisites satisfied: invalid bytes and even a
// trusted direct Storage write must not create a valid photo attestation.
const c=await account();
for(const policy of ['terms','privacy','location','disclosure'])await ok(await consent(c.token,policy),'photo gate consent');
await ok(await save(c.token,patch,0),'photo gate profile');
const badId=await reserve(c.token),badPNG=invalidPNGs()['indexed without PLTE'];
await no(await photo(badId,c.token,badPNG),422,'VALIDATION_FAILED');
await no(await req('/storage/v1/object/authenticated/reel-profile-photos/'+c.id+'/'+badId+'.png',admin,undefined,'GET','image/png',admin));
assert.ok((await ok(await resume(c.token),'missing verified photo')).missingItems.includes('PHOTO_REQUIRED'));
await no(await commit(badId,c.token),409,'INVALID_STATE');
await no(await complete(c.token),403,'REGISTRATION_INCOMPLETE');
assert.ok((await req('/storage/v1/object/reel-profile-photos/'+c.id+'/'+badId+'.png',admin,badPNG,'POST','image/png',admin)).ok);
await no(await commit(badId,c.token),409,'INVALID_STATE');
await no(await complete(c.token),403,'REGISTRATION_INCOMPLETE');
assert.equal((await ok(await resume(c.token),'unverified photo cannot register')).capability.registrationComplete,false);
// Metadata/bytes uploaded directly by trusted fixture is NOT an attestation.
const untrustedName=a.id+'/'+id+'.png';
assert.ok((await req('/storage/v1/object/reel-profile-photos/'+untrustedName,admin,png,'POST','image/png',admin)).ok);
await no(await commit(id,t),409,'INVALID_STATE');
await ok(await photo(id,t,png),'upload');await ok(await photo(id,t,png),'retry upload');await no(await photo(id,t),404);
const malformed=Buffer.from(png);malformed[malformed.length-1]^=1;
await no(await photo(id,t,malformed),422,'VALIDATION_FAILED');
const different=fixturePNG(255);
await no(await photo(id,t,different),422,'IDEMPOTENCY_KEY_CONFLICT');
await no(await rpc('profile_photo_attest',t,{p_photo_id:id,p_object_name:a.id+'/'+id+'.png',p_size:png.length}));
const pk=key();await ok(await commit(id,t,pk),'commit');await ok(await commit(id,t,pk),'commit retry');
await no(await complete(t),403,'REGISTRATION_INCOMPLETE'); // independent disclosure missing
await ok(await consent(t,'disclosure'),'disclosure consent');
// Transaction-owner fixture removes one prerequisite at a time. Each real
// authenticated registration attempt must fail, then restore unchanged data.
for(const [column,value,missing] of [['nickname','테스트','NICKNAME_REQUIRED'],['intro','주말마다 산책을 해요','INTRO_REQUIRED'],['region','마포구','REGION_REQUIRED']]){
 sql("update reel_private.profile set "+column+"=null where account_id='"+a.id+"'");
 assert.ok((await ok(await resume(t),'missing '+column)).missingItems.includes(missing));
 await no(await complete(t),403,'REGISTRATION_INCOMPLETE');
 sql("update reel_private.profile set "+column+"='"+value+"' where account_id='"+a.id+"'");
}
sql("delete from reel_private.user_interest where account_id='"+a.id+"' and interest_id='book'");
assert.ok((await ok(await resume(t),'missing interest')).missingItems.includes('INTERESTS_REQUIRED'));
await no(await complete(t),403,'REGISTRATION_INCOMPLETE');
sql("insert into reel_private.user_interest values('"+a.id+"','book')");
const registered=await Promise.all(Array.from({length:3},async()=>ok(await complete(t,regkey),'register')));
assert.ok(registered.every(c=>c.registrationComplete&&c.formationAllowed&&!c.matchingEligible&&c.passStatus==='not_started'&&c.faceStatus==='not_started'));
const read=await photo(id,t);assert.ok(read.ok);assert.deepEqual(Buffer.from(await read.arrayBuffer()),png);
await no(await photo(id,u),404);await no(await commit(id,u),404);await no(await remove(id,u),404);
const object=a.id+'/'+id+'.png';
await no(await req('/storage/v1/object/authenticated/reel-profile-photos/'+object,t,undefined,'GET'));
await no(await req('/storage/v1/object/sign/reel-profile-photos/'+object,t,{expiresIn:3600}));
await no(await req('/storage/v1/object/reel-profile-photos/'+a.id+'/'+key()+'.png',t,png,'POST','image/png'));
await no(await req('/storage/v1/object/public/reel-profile-photos/'+object,null,undefined,'GET'));
assert.ok((await req('/storage/v1/object/reel-verification-originals/'+object,admin,png,'POST','image/png',admin)).ok,'trusted original fixture');
await no(await req('/storage/v1/object/reel-verification-originals/'+object,t,png,'POST','image/png'));
await no(await req('/storage/v1/object/authenticated/reel-verification-originals/'+object,t,undefined,'GET'));
const replacement=await reserve(t),replacementPNG=swiftPNG(false);await ok(await photo(replacement,t,replacementPNG),'replacement upload');
assert.ok((await photo(id,t)).ok,'old remains readable until activation');
await ok(await commit(replacement,t),'replacement commit');await no(await photo(id,t),404);
const replaced=await photo(replacement,t);assert.ok(replaced.ok);assert.deepEqual(Buffer.from(await replaced.arrayBuffer()),replacementPNG);
await ok(await remove(replacement,t),'delete');await no(await photo(replacement,t),404);
const orphan=await reserve(t);await ok(await photo(orphan,t,png),'orphan upload');
await ok(await remove(orphan,t),'cancel');await no(await commit(orphan,t),404);await no(await photo(orphan,t),404);
const final=await reserve(t);await ok(await photo(final,t,png),'final upload');await ok(await commit(final,t),'final commit');
sql("begin; select reel_private.change_account_guard('"+a.id+"',false); update reel_private.user_account set pass_status='verified',face_status='verified',verified_age=26,verified_gender='male' where id='"+a.id+"'; commit;");
assert.equal((await ok(await rpc('identity_context',t),'eligible')).matchingEligible,true);
const toggle=enabled=>rpc('candidate_photo_disclosure_set',t,{p_enabled:enabled,p_idempotency_key:key()});
assert.equal((await ok(await toggle(false),'disable')).matchingEligible,false);
const disabled=await ok(await rpc('identity_context',t),'disabled capability');
assert.ok(disabled.missingItems.includes('CANDIDATE_PHOTO_DISCLOSURE_REQUIRED'));
assert.equal((await ok(await toggle(true),'enable')).matchingEligible,true);
await no(await photo(final,u),404);
const verified=(await ok(await resume(t),'verified projection')).profile;
assert.equal(verified.age,25);assert.equal(verified.verifiedAge,26);
await no(await save(t,{gender:'female'},verified.revision),409,'DEMOGRAPHICS_CHANGE_PENDING');
// Trusted fixture only: revoke after receipt creation.
execFileSync('psql',['-X','-h','127.0.0.1','-p','55322','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-q'],{
 env:{PATH:process.env.PATH,PGPASSWORD:'postgres',PGCONNECT_TIMEOUT:'5',PGSSLMODE:'disable'},
 input:"select reel_private.change_account_guard('"+a.id+"',true);",stdio:['pipe','ignore','ignore']
});
await no(await save(t,patch,0,sk),404);await no(await complete(t,regkey),404);await no(await photo(final,t),404);
// Same revision, different requests: exactly one commits.
const race=await Promise.all([save(u,patch,0),save(u,{...patch,nickname:'경합'},0)]);
assert.equal(race.filter(r=>r.ok).length,1);assert.equal(race.filter(r=>r.status===409).length,1);
// Unicode grapheme limits and duplicate nickname allowed for another account.
let rev=(await ok(await resume(u),'race winner')).profile.revision;
const family='👨‍👩‍👧‍👦';
rev=(await ok(await save(u,{nickname:family.repeat(24),intro:family.repeat(100)},rev),'grapheme maxima')).revision;
await no(await save(u,{nickname:family.repeat(25)},rev),422,'VALIDATION_FAILED');
await no(await save(u,{intro:family.repeat(101)},rev),422,'VALIDATION_FAILED');
rev=(await ok(await save(u,{nickname:'가',intro:'가나다라마'},rev),'minima')).revision;
await no(await save(u,{nickname:' '},rev),422,'VALIDATION_FAILED');
await ok(await save(u,{nickname:'테스트'},rev),'duplicate nickname allowed');
await ok(await rpc('identity_end_session',u),'end session');await no(await resume(u),401);await no(await save(u,patch,0),401);
// Restricted/underage ownership + fresh login challenge; no physical deletion.
async function signIn(c){const r=await req('/auth/v1/token?grant_type=password',null,c.credentials);assert.ok(r.ok);return (await r.json()).access_token;}
for(const state of ['restricted','underage']){
 const d=await account();sql("begin; select reel_private.change_account_guard('"+d.id+"',false); update reel_private.user_account set account_state='"+state+"' where id='"+d.id+"'; commit;");
 assert.equal((await ok(await rpc('account_status_get',d.token),'minimal state')).accountState,state);
 await no(await resume(d.token),403,'ACCOUNT_RESTRICTED');
 await no(await save(d.token,patch,0),403,'ACCOUNT_RESTRICTED');
 const challenge=await ok(await rpc('account_deletion_prepare',d.token),'prepare withdrawal');
 const requestKey=key(),body={p_challenge_id:challenge.challengeId,p_idempotency_key:requestKey};
 await no(await rpc('account_deletion_request',d.token,body),403,'REAUTHENTICATION_REQUIRED');
 const other=await account();await no(await rpc('account_deletion_request',other.token,body),403,'REAUTHENTICATION_REQUIRED');
 const fresh=await signIn(d);
 const attempts=await Promise.all([rpc('account_deletion_request',fresh,body),rpc('account_deletion_request',fresh,body)]);
 assert.ok(attempts.some(r=>r.ok));assert.ok(attempts.every(r=>r.ok||r.status===401));
 const receipt=await ok(attempts.find(r=>r.ok),'withdrawal receipt');assert.equal(receipt.accountState,'deletion_pending');
 assert.equal(sql("select count(*) from reel_private.deletion_request where account_id='"+d.id+"'"),'1');
 await no(await resume(fresh),401);await no(await rpc('account_status_get',d.token),401);
 const after=await signIn(d);
 const status=await ok(await rpc('account_status_get',after),'pending minimal status');assert.equal(status.accountState,'deletion_pending');assert.equal(status.deletionRequestId,receipt.deletionRequestId);
 assert.equal((await ok(await rpc('account_deletion_request',after,body),'fresh replay')).deletionRequestId,receipt.deletionRequestId);
 await no(await resume(after),404);
}

console.log('R1-B real JWT consent/profile/registration/private media/revoke PASS');
