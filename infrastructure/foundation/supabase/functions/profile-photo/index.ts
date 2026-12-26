// Gate 2a only. Every byte request uses the caller JWT at PostgREST;
// service credentials are confined to immutable Storage I/O after authorization.
import {maxBytes,valid} from "./png.ts";
const err=(status:number,code:string)=>Response.json({error:{code,message:code}},
 {status,headers:{"cache-control":"no-store"}});
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
async function bounded(req:Request):Promise<Uint8Array|null>{
 const reader=req.body?.getReader();if(!reader)return null;
 const parts:Uint8Array[]=[];let size=0;
 while(true){const {done,value}=await reader.read();if(done)break;size+=value.length;
  if(size>maxBytes){await reader.cancel();return null;}parts.push(value);}
 const bytes=new Uint8Array(size);let off=0;
 for(const p of parts){bytes.set(p,off);off+=p.length;}return bytes;
}
Deno.serve(async(req)=>{
 try{
  const params=new URL(req.url).searchParams;
  const id=params.get("photoId")??"";
  // Discovery issue (PP-C-04): both Plan ids present selects the
  // discovery relation; exactly one is a malformed request. An
  // applicationId selects the Application relation (Decision 9
  // clarified: profile-photo disclosure to meeting opponents).
  // The two relations never combine, and upload remains own-photo
  // only and never takes either path.
  const basisPlanId=params.get("basisPlanId"),opponentPlanId=params.get("opponentPlanId");
  const applicationId=params.get("applicationId");
  const discovery=basisPlanId!==null||opponentPlanId!==null;
  const application=applicationId!==null;
  const action=req.method==="POST"?"upload":req.method==="GET"?"read":null;
  if(!action||!uuid.test(id))return err(422,"VALIDATION_FAILED");
  if(discovery&&application)return err(422,"VALIDATION_FAILED");
  if(discovery&&(action!=="read"||!basisPlanId||!opponentPlanId
   ||!uuid.test(basisPlanId)||!uuid.test(opponentPlanId)))
   return err(422,"VALIDATION_FAILED");
  if(application&&(action!=="read"||!uuid.test(applicationId)))
   return err(422,"VALIDATION_FAILED");
  const authorization=req.headers.get("authorization");
  if(!authorization?.startsWith("Bearer "))return err(401,"UNAUTHENTICATED");
  const base=Deno.env.get("SUPABASE_URL")!,publicKey=Deno.env.get("SUPABASE_ANON_KEY")!,service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const access=async()=>{
   // Discovery reads authorize only through discovery_photo_access,
   // which re-evaluates the full hard filter at issue time, and
   // Application reads only through application_photo_access, which
   // re-evaluates disclosure/block at issue time; there is no
   // fallback to the own/formation relations for either URL, so a
   // disclosure withdrawal cannot be bypassed by relation mixing.
   let r=discovery
    ?await fetch(base+"/rest/v1/rpc/discovery_photo_access",{method:"POST",
     headers:{apikey:publicKey,authorization,"content-type":"application/json"},
     body:JSON.stringify({p_basis_plan_id:basisPlanId,p_opponent_plan_id:opponentPlanId,p_photo_id:id})})
    :application
    ?await fetch(base+"/rest/v1/rpc/application_photo_access",{method:"POST",
     headers:{apikey:publicKey,authorization,"content-type":"application/json"},
     body:JSON.stringify({p_application_id:applicationId,p_photo_id:id})})
    :await fetch(base+"/rest/v1/rpc/profile_photo_access",{method:"POST",
     headers:{apikey:publicKey,authorization,"content-type":"application/json"},
     body:JSON.stringify({p_photo_id:id,p_action:action})});
   if(!discovery&&!application&&action==="read"&&r.status===404){
    // Formation relationship read only; upload remains own-photo only.
    r=await fetch(base+"/rest/v1/rpc/formation_photo_access",{method:"POST",
     headers:{apikey:publicKey,authorization,"content-type":"application/json"},
     body:JSON.stringify({p_photo_id:id})});
   }
   if(!r.ok){
    const b=await r.json().catch(()=>({}));
    const code=["RESOURCE_NOT_FOUND","ACCOUNT_RESTRICTED","PHOTO_REAUTH_REQUIRED","UNAUTHENTICATED","RATE_LIMITED"].includes(b.message)
     ?b.message:r.status===401?"UNAUTHENTICATED":"FORBIDDEN";
    return {error:err(r.status===404?404:r.status===401?401:r.status===429?429:403,code)};
   }
   let data=(await r.json()).data;
   // AI labelling metadata travels with the bytes (OD-B3 A); the
   // client badge is driven by this header and the card photoKind.
   const kind=data?.photoKind;
   if(discovery||application){
    // The caller JWT only ever receives an issue token: the storage
    // object name embeds the owner's account id, so resolving it is
    // a service-role-only RPC confined to this relay.
    if(kind!=="REAL"&&kind!=="AI_GENERATED")return {error:err(500,"INTERNAL")};
    if(data?.photoId!==id||typeof data?.issueToken!=="string")
     return {error:err(500,"INTERNAL")};
    const resolved=await fetch(base+"/rest/v1/rpc/discovery_photo_resolve",{method:"POST",
     headers:{apikey:service,authorization:"Bearer "+service,"content-type":"application/json"},
     body:JSON.stringify({p_issue_token:data.issueToken})});
    if(!resolved.ok)return {error:err(404,"RESOURCE_NOT_FOUND")};
    data=(await resolved.json()).data;
    if(data?.photoKind!==kind)return {error:err(404,"RESOURCE_NOT_FOUND")};
   }
   const name=data?.objectName;
   if(typeof name!=="string"||!/^[0-9a-f-]{36}\/[0-9a-f-]{36}\.png$/.test(name))return {error:err(500,"INTERNAL")};
   return {name,kind:kind==="REAL"||kind==="AI_GENERATED"?kind:null};
  };
  const auth=await access();if(auth.error)return auth.error;
  const object=base+"/storage/v1/object/reel-profile-photos/"+auth.name;
  const download=base+"/storage/v1/object/authenticated/reel-profile-photos/"+auth.name;
  const headers={apikey:service,authorization:"Bearer "+service};
  if(action==="upload"){
   if(req.headers.get("content-type")!=="image/png")return err(422,"VALIDATION_FAILED");
   const bytes=await bounded(req);if(!bytes||!await valid(bytes))return err(422,"VALIDATION_FAILED");
   const current=await access();if(current.error)return current.error;
   const saved=await fetch(object,{method:"POST",headers:{...headers,"content-type":"image/png","x-upsert":"false"},body:bytes});
   // Verify actual stored bytes even after a nominally successful upload.
   const existing=await fetch(download,{headers});if(!existing.ok)return err(503,"PROVIDER_UNAVAILABLE");
   const old=new Uint8Array(await existing.arrayBuffer());
   if(old.length!==bytes.length||!old.every((b,i)=>b===bytes[i]))return err(saved.ok?503:422,saved.ok?"PROVIDER_UNAVAILABLE":"IDEMPOTENCY_KEY_CONFLICT");
   const last=await access();if(last.error)return last.error;
   const attestation=await fetch(base+"/rest/v1/rpc/profile_photo_attest",{method:"POST",
    headers:{...headers,"content-type":"application/json"},
    body:JSON.stringify({p_photo_id:id,p_object_name:auth.name,p_size:bytes.length})});
   if(!attestation.ok)return err(409,"INVALID_STATE");
   const after=await access();if(after.error)return after.error;
   return Response.json({data:{uploaded:true}},{headers:{"cache-control":"no-store"}});
  }
  const stored=await fetch(download,{headers});
  if(!stored.ok)return err(stored.status===404?404:503,stored.status===404?"RESOURCE_NOT_FOUND":"PROVIDER_UNAVAILABLE");
  const bytes=await stored.arrayBuffer();
  // Final re-authorization after the byte fetch: a withdrawal or
  // block committed while downloading stops this response.
  const last=await access();if(last.error)return last.error;
  if(last.name!==auth.name)return err(404,"RESOURCE_NOT_FOUND");
  const responseHeaders:Record<string,string>={"content-type":"image/png","cache-control":"private, no-store","x-content-type-options":"nosniff"};
  if(last.kind)responseHeaders["x-photo-kind"]=last.kind;
  return new Response(bytes,{headers:responseHeaders});
 }catch{return err(503,"PROVIDER_UNAVAILABLE");}
});
