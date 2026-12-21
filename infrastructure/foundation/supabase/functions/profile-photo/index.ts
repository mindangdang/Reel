// Gate 2a only. Every byte request uses the caller JWT at PostgREST;
// service credentials are confined to immutable Storage I/O after authorization.
const maxBytes=5*1024*1024;
const err=(status:number,code:string)=>Response.json({error:{code,message:code}},
 {status,headers:{"cache-control":"no-store"}});
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const allowed=new Set(["IHDR","PLTE","IDAT","IEND","tRNS","sRGB","gAMA","cHRM","pHYs"]);
// Restrict PNG to ordinary image chunks, rejecting EXIF/text/trailers.
function valid(bytes:Uint8Array):boolean {
 if(bytes.length<45||bytes.length>maxBytes||![137,80,78,71,13,10,26,10].every((b,i)=>bytes[i]===b))return false;
 const v=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength);
 let off=8,data=false;
 while(off+12<=bytes.length){
  const len=v.getUint32(off),type=String.fromCharCode(...bytes.subarray(off+4,off+8));
  if(!allowed.has(type)||len>bytes.length-off-12)return false;
  if(off===8){if(type!=="IHDR"||len!==13)return false;const w=v.getUint32(off+8),h=v.getUint32(off+12);
   if(!w||!h||w>4096||h>4096)return false;}
  else if(type==="IHDR")return false;
  if(type==="IDAT")data=true;
  off+=len+12;
  if(type==="IEND")return len===0&&data&&off===bytes.length;
 }
 return false;
}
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
  const id=new URL(req.url).searchParams.get("photoId")??"";
  const action=req.method==="POST"?"upload":req.method==="GET"?"read":null;
  if(!action||!uuid.test(id))return err(422,"VALIDATION_FAILED");
  const authorization=req.headers.get("authorization");
  if(!authorization?.startsWith("Bearer "))return err(401,"UNAUTHENTICATED");
  const base=Deno.env.get("SUPABASE_URL")!,publicKey=Deno.env.get("SUPABASE_ANON_KEY")!,service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const access=async()=>{
   const r=await fetch(base+"/rest/v1/rpc/profile_photo_access",{method:"POST",
    headers:{apikey:publicKey,authorization,"content-type":"application/json"},
    body:JSON.stringify({p_photo_id:id,p_action:action})});
   if(!r.ok){
    const b=await r.json().catch(()=>({}));
    const code=["RESOURCE_NOT_FOUND","ACCOUNT_RESTRICTED","PHOTO_REAUTH_REQUIRED","UNAUTHENTICATED"].includes(b.message)
     ?b.message:r.status===401?"UNAUTHENTICATED":"FORBIDDEN";
    return {error:err(r.status===404?404:r.status===401?401:403,code)};
   }
   const name=(await r.json()).data?.objectName;
   if(typeof name!=="string"||!/^[0-9a-f-]{36}\/[0-9a-f-]{36}\.png$/.test(name))return {error:err(500,"INTERNAL")};
   return {name};
  };
  const auth=await access();if(auth.error)return auth.error;
  const object=base+"/storage/v1/object/reel-profile-photos/"+auth.name;
  const download=base+"/storage/v1/object/authenticated/reel-profile-photos/"+auth.name;
  const headers={apikey:service,authorization:"Bearer "+service};
  if(action==="upload"){
   if(req.headers.get("content-type")!=="image/png")return err(422,"VALIDATION_FAILED");
   const bytes=await bounded(req);if(!bytes||!valid(bytes))return err(422,"VALIDATION_FAILED");
   const current=await access();if(current.error)return current.error;
   const saved=await fetch(object,{method:"POST",headers:{...headers,"content-type":"image/png","x-upsert":"false"},body:bytes});
   if(!saved.ok){
    const existing=await fetch(download,{headers});if(!existing.ok)return err(503,"PROVIDER_UNAVAILABLE");
    const old=new Uint8Array(await existing.arrayBuffer());
    if(old.length!==bytes.length||!old.every((b,i)=>b===bytes[i]))return err(422,"IDEMPOTENCY_KEY_CONFLICT");
   }
   const last=await access();if(last.error)return last.error;
   return Response.json({data:{uploaded:true}},{headers:{"cache-control":"no-store"}});
  }
  const stored=await fetch(download,{headers});
  if(!stored.ok)return err(stored.status===404?404:503,stored.status===404?"RESOURCE_NOT_FOUND":"PROVIDER_UNAVAILABLE");
  const bytes=await stored.arrayBuffer();
  const last=await access();if(last.error)return last.error;
  return new Response(bytes,{headers:{"content-type":"image/png","cache-control":"private, no-store","x-content-type-options":"nosniff"}});
 }catch{return err(503,"PROVIDER_UNAVAILABLE");}
});
