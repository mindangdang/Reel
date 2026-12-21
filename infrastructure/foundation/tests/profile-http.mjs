// Disposable local Auth/PostgREST/Storage only; no printed credentials.
import {execFileSync} from 'node:child_process';
import {randomUUID as key} from 'node:crypto';
import assert from 'node:assert/strict';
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
 return {token:session.access_token,id:c.accountId,refresh:session.refresh_token};
}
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
const sk=key(),patch={nickname:'테스트',intro:'주말마다 산책을 해요',region:'마포구',interestIds:['run','coffee','book'],optional:{height:170,mbti:'INTJ'}};
const results=await Promise.all(Array.from({length:4},async()=>ok(await save(t,patch,0,sk),'same save')));
assert.ok(results.every(r=>r.revision===1));
await no(await save(t,{nickname:'다른 이름'},0,sk),422,'IDEMPOTENCY_KEY_CONFLICT');
await no(await save(t,{nickname:'새 이름'},0),409,'VERSION_CONFLICT');
assert.equal((await ok(await resume(t),'resume')).profile.nickname,'테스트');
assert.equal((await ok(await resume(u),'other')).profile.nickname,null);
await no(await rpc('profile_get',t,{account_id:b.id}));
await no(await req('/rest/v1/profile?account_id=eq.'+b.id,t,undefined,'GET'));
const regkey=key(),registered=await Promise.all(Array.from({length:3},async()=>ok(await complete(t,regkey),'register')));
assert.ok(registered.every(c=>c.registrationComplete&&c.formationAllowed&&!c.matchingEligible&&c.passStatus==='not_started'&&c.faceStatus==='not_started'));
const reserve=async(t,id=key())=>(await ok(await rpc('profile_photo_reserve',t,{p_idempotency_key:id}),'reserve')).photoId;
const photo=(id,t,body)=>req('/functions/v1/profile-photo?photoId='+id,t,body,body?'POST':'GET','image/png');
const commit=(id,t,k=key())=>rpc('profile_photo_commit',t,{p_photo_id:id,p_idempotency_key:k});
const remove=(id,t,k=key())=>rpc('profile_photo_delete',t,{p_photo_id:id,p_idempotency_key:k});
const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j6loAAAAASUVORK5CYII=','base64');
const rk=key(),id=await reserve(t,rk);assert.equal(await reserve(t,rk),id);
await no(await commit(id,t),409,'INVALID_STATE');await no(await photo(id,u,png),404);
await no(await photo(id,t),404);await no(await photo(id,t,Buffer.from('not png')),422);
await ok(await photo(id,t,png),'upload');await ok(await photo(id,t,png),'retry upload');await no(await photo(id,t),404);
const different=Buffer.from(png);different[different.length-1]^=1;
await no(await photo(id,t,different),422,'IDEMPOTENCY_KEY_CONFLICT');
const pk=key();await ok(await commit(id,t,pk),'commit');await ok(await commit(id,t,pk),'commit retry');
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
const replacement=await reserve(t);await ok(await photo(replacement,t,png),'replacement upload');
assert.ok((await photo(id,t)).ok,'old remains readable until activation');
await ok(await commit(replacement,t),'replacement commit');await no(await photo(id,t),404);
await ok(await remove(replacement,t),'delete');await no(await photo(replacement,t),404);
const orphan=await reserve(t);await ok(await photo(orphan,t,png),'orphan upload');
await ok(await remove(orphan,t),'cancel');await no(await commit(orphan,t),404);await no(await photo(orphan,t),404);
const final=await reserve(t);await ok(await photo(final,t,png),'final upload');await ok(await commit(final,t),'final commit');
// Trusted fixture only: revoke after receipt creation.
execFileSync('psql',['-X','-h','127.0.0.1','-p','55322','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-q'],{
 env:{PATH:process.env.PATH,PGPASSWORD:'postgres',PGCONNECT_TIMEOUT:'5',PGSSLMODE:'disable'},
 input:"select reel_private.change_account_guard('"+a.id+"',true);",stdio:['pipe','ignore','ignore']
});
await no(await save(t,patch,0,sk),404);await no(await complete(t,regkey),404);await no(await photo(final,t),404);
// Same revision, different requests: exactly one commits.
const race=await Promise.all([save(u,patch,0),save(u,{...patch,nickname:'경합'},0)]);
assert.equal(race.filter(r=>r.ok).length,1);assert.equal(race.filter(r=>r.status===409).length,1);
await ok(await rpc('identity_end_session',u),'end session');await no(await resume(u),401);await no(await save(u,patch,0),401);
console.log('R1-B real JWT consent/profile/registration/private media/revoke PASS');
