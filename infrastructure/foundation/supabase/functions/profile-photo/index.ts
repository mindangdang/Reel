// Gate 2a only. Every byte request uses the caller JWT at PostgREST;
// service credentials are confined to immutable Storage I/O after authorization.
const maxBytes=5*1024*1024;
const err=(status:number,code:string)=>Response.json({error:{code,message:code}},
 {status,headers:{"cache-control":"no-store"}});
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const allowed=new Set(["IHDR","PLTE","IDAT","IEND","tRNS","sRGB","gAMA","cHRM","pHYs"]);
// Restrict PNG to ordinary image chunks, rejecting EXIF/text/trailers.
async function valid(bytes:Uint8Array):Promise<boolean> {
 if(bytes.length<45||bytes.length>maxBytes||![137,80,78,71,13,10,26,10].every((b,i)=>bytes[i]===b))return false;
 const v=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength);
 let off=8,data=false,width=0,height=0,depth=0,color=0; const compressed:Uint8Array[]=[];
 while(off+12<=bytes.length){
  const len=v.getUint32(off),type=String.fromCharCode(...bytes.subarray(off+4,off+8));
  if(!allowed.has(type)||len>bytes.length-off-12)return false;
  let crc=0xffffffff;
  for(const b of bytes.subarray(off+4,off+8+len)){crc^=b;for(let n=0;n<8;n++)crc=(crc>>>1)^((crc&1)?0xedb88320:0);}
  if((crc^0xffffffff)>>>0!==v.getUint32(off+8+len))return false;
  if(off===8){if(type!=="IHDR"||len!==13)return false;const w=v.getUint32(off+8),h=v.getUint32(off+12);
   if(!w||!h||w>4096||h>4096)return false;
   width=w;height=h;depth=bytes[off+16];color=bytes[off+17];
   // SwiftUI standard non-interlaced PNG; validate actual compressed scanlines.
   if(bytes[off+18]||bytes[off+19]||bytes[off+20]||!({0:[1,2,4,8,16],2:[8,16],3:[1,2,4,8],4:[8,16],6:[8,16]} as Record<number,number[]>)[color]?.includes(depth))return false;}
  else if(type==="IHDR")return false;
  if(type==="IDAT"){data=true;compressed.push(bytes.slice(off+8,off+8+len));}
  off+=len+12;
  if(type==="IEND"){
   if(len!==0||!data||off!==bytes.length)return false;
   const channels=({0:1,2:3,3:1,4:2,6:4} as Record<number,number>)[color];
   const stride=Math.ceil(width*channels*depth/8)+1,expected=stride*height;
   try{
    const reader=new Blob(compressed).stream().pipeThrough(new DecompressionStream("deflate")).getReader();
    let count=0;
    while(true){const {done,value}=await reader.read();if(done)break;
     for(const b of value){if(count%stride===0&&b>4){await reader.cancel();return false;}count++;}
     if(count>expected){await reader.cancel();return false;}
    }return count===expected;
   }catch{return false;}
  }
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
  const last=await access();if(last.error)return last.error;
  return new Response(bytes,{headers:{"content-type":"image/png","cache-control":"private, no-store","x-content-type-options":"nosniff"}});
 }catch{return err(503,"PROVIDER_UNAVAILABLE");}
});
