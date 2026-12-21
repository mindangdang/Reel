// Restricted non-interlaced, non-indexed PNG profile format. Reject metadata
// outside this allowlist and validate the actual decompressed scanlines.
export const maxBytes=5*1024*1024;
const allowed=new Set(["IHDR","PLTE","IDAT","IEND","tRNS","sRGB","gAMA","cHRM","pHYs"]);
export async function valid(bytes:Uint8Array):Promise<boolean> {
 if(bytes.length<45||bytes.length>maxBytes||![137,80,78,71,13,10,26,10].every((b,i)=>bytes[i]===b))return false;
 const v=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength);
 let off=8,data=false,width=0,height=0,depth=0,color=0; const compressed:Uint8Array[]=[];
 const seen=new Set<string>();
 while(off+12<=bytes.length){
  const len=v.getUint32(off),type=String.fromCharCode(...bytes.subarray(off+4,off+8));
  if(!allowed.has(type)||len>bytes.length-off-12)return false;
  if(type!=="IDAT"&&seen.has(type))return false;
  // Every supported non-IDAT chunk except IEND must precede the first IDAT.
  // This also forbids non-consecutive IDAT chunks.
  if(data&&type!=="IDAT"&&type!=="IEND")return false;
  let crc=0xffffffff;
  for(const b of bytes.subarray(off+4,off+8+len)){crc^=b;for(let n=0;n<8;n++)crc=(crc>>>1)^((crc&1)?0xedb88320:0);}
  if((crc^0xffffffff)>>>0!==v.getUint32(off+8+len))return false;
  const p=off+8;
  if(off===8){
   if(type!=="IHDR"||len!==13)return false;
   width=v.getUint32(p);height=v.getUint32(p+4);depth=bytes[p+8];color=bytes[p+9];
   if(!width||!height||width>4096||height>4096)return false;
   // Indexed color (3) deliberately unsupported: validating palette indices
   // would require reversing PNG filters. Swift RGB/RGBA and grayscale remain.
   if(bytes[p+10]||bytes[p+11]||bytes[p+12]||!({0:[1,2,4,8,16],2:[8,16],4:[8,16],6:[8,16]} as Record<number,number[]>)[color]?.includes(depth))return false;
  }else if(type==="IHDR")return false;
  if(type==="PLTE"){
   if((color!==2&&color!==6)||!len||len>768||len%3||seen.has("tRNS"))return false;
  }
  if(type==="tRNS"){
   if(!((color===0&&len===2)||(color===2&&len===6)))return false;
   for(let i=0;i<len;i+=2)if(v.getUint16(p+i)>(2**depth-1))return false;
  }
  if(type==="sRGB"||type==="gAMA"||type==="cHRM"){
   if(seen.has("PLTE"))return false;
   if(type==="sRGB"&&(len!==1||bytes[p]>3))return false;
   if(type==="gAMA"&&(len!==4||v.getUint32(p)===0))return false;
   if(type==="cHRM"){
    if(len!==32)return false;
    for(let i=0;i<32;i+=8){
     const x=v.getUint32(p+i),y=v.getUint32(p+i+4);
     if(x+y>100000)return false;
    }
   }
  }
  if(type==="pHYs"&&(len!==9||bytes[p+8]>1))return false;
  if(type==="IDAT"){data=true;compressed.push(bytes.slice(p,p+len));}
  seen.add(type);off+=len+12;
  if(type==="IEND"){
   if(len!==0||!data||off!==bytes.length)return false;
   const channels=({0:1,2:3,4:2,6:4} as Record<number,number>)[color];
   const stride=Math.ceil(width*channels*depth/8)+1,expected=stride*height;
   try{
    const reader=new Blob(compressed).stream().pipeThrough(new DecompressionStream("deflate")).getReader();
    let count=0;
    while(true){const {done,value}=await reader.read();if(done)break;
     for(const b of value){if(count>=expected||(count%stride===0&&b>4)){await reader.cancel();return false;}count++;}
    }return count===expected;
   }catch{return false;}
  }
 }
 return false;
}
