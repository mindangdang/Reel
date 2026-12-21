// Real CRC/zlib-valid one-pixel non-interlaced RGBA PNG, synthetic pixels.
import {deflateSync} from 'node:zlib';
export const chunk=(name,bytes)=>{
  const data=Buffer.concat([Buffer.from(name),bytes]);
  let crc=0xffffffff;
  for(const b of data){crc^=b;for(let i=0;i<8;i++)crc=(crc>>>1)^((crc&1)?0xedb88320:0);}
  const len=Buffer.alloc(4),sum=Buffer.alloc(4);len.writeUInt32BE(bytes.length);sum.writeUInt32BE((crc^0xffffffff)>>>0);
  return Buffer.concat([len,data,sum]);
 };
export function fixturePNG(red=0){
 const ihdr=Buffer.alloc(13);ihdr.writeUInt32BE(1,0);ihdr.writeUInt32BE(1,4);ihdr[8]=8;ihdr[9]=6;
 return Buffer.concat([Buffer.from([137,80,78,71,13,10,26,10]),chunk('IHDR',ihdr),chunk('IDAT',deflateSync(Buffer.from([0,red,0,0,255]))),chunk('IEND',Buffer.alloc(0))]);
}

const signature=Buffer.from([137,80,78,71,13,10,26,10]);
const empty=Buffer.alloc(0);
function header(color=6,depth=8){
 const h=Buffer.alloc(13);h.writeUInt32BE(1,0);h.writeUInt32BE(1,4);h[8]=depth;h[9]=color;
 return chunk('IHDR',h);
}
const end=chunk('IEND',empty);
const rgba=deflateSync(Buffer.from([0,1,2,3,255]));
const data=chunk('IDAT',rgba);
const palette=chunk('PLTE',Buffer.from([1,2,3]));
const indexed=chunk('IDAT',deflateSync(Buffer.from([0,0])));
const png=(...chunks)=>Buffer.concat([signature,...chunks]);
export function invalidPNGs(){
 return {
  'indexed without PLTE':png(header(3),indexed,end),
  'indexed even with PLTE (unsupported)':png(header(3),palette,indexed,end),
  'missing IHDR':png(data,end),
  'missing IDAT':png(header(),end),
  'missing IEND':png(header(),data),
  'duplicate IHDR':png(header(),header(),data,end),
  'duplicate PLTE':png(header(),palette,palette,data,end),
  'PLTE invalid length':png(header(),chunk('PLTE',Buffer.from([1,2])),data,end),
  'PLTE on grayscale':png(header(0),palette,indexed,end),
  'PLTE after IDAT':png(header(),data,palette,end),
  'IDAT interrupted':png(header(),chunk('IDAT',rgba.subarray(0,5)),chunk('sRGB',Buffer.from([0])),chunk('IDAT',rgba.subarray(5)),end),
  'invalid IEND length':png(header(),data,chunk('IEND',Buffer.from([0]))),
  'trailing bytes':png(header(),data,end,empty,Buffer.from([0])),
  'tRNS on RGBA':png(header(),chunk('tRNS',Buffer.from([0,0])),data,end),
  'tRNS bad RGB length':png(header(2),chunk('tRNS',Buffer.from([0,0])),chunk('IDAT',deflateSync(Buffer.from([0,1,2,3]))),end),
  'tRNS sample exceeds depth':png(header(0),chunk('tRNS',Buffer.from([1,0])),indexed,end),
  'duplicate sRGB':png(header(),chunk('sRGB',Buffer.from([0])),chunk('sRGB',Buffer.from([0])),data,end),
  'bad sRGB intent':png(header(),chunk('sRGB',Buffer.from([4])),data,end),
  'bad gAMA length':png(header(),chunk('gAMA',Buffer.alloc(3)),data,end),
  'zero gAMA':png(header(),chunk('gAMA',Buffer.alloc(4)),data,end),
  'bad cHRM length':png(header(),chunk('cHRM',Buffer.alloc(31)),data,end),
  'bad pHYs unit':png(header(),chunk('pHYs',Buffer.from([0,0,0,1,0,0,0,1,2])),data,end),
  'sRGB after PLTE':png(header(),palette,chunk('sRGB',Buffer.from([0])),data,end),
  'bad filter':png(header(),chunk('IDAT',deflateSync(Buffer.from([5,1,2,3,255]))),end),
  'short scanline':png(header(),chunk('IDAT',deflateSync(Buffer.from([0,1,2,3]))),end),
  'long scanline':png(header(),chunk('IDAT',deflateSync(Buffer.from([0,1,2,3,255,0]))),end),
  'invalid zlib':png(header(),chunk('IDAT',Buffer.from([0,0,0])),end),
  'bad zlib checksum':png(header(),chunk('IDAT',Buffer.concat([rgba.subarray(0,-1),Buffer.from([rgba[rgba.length-1]^1])])),end),
  'empty IDAT':png(header(),chunk('IDAT',empty),end),
  'bad CRC':Buffer.concat([fixturePNG().subarray(0,-1),Buffer.from([0])]),
 };
}
export function validPNGs(){
 return {
  'RGBA':fixturePNG(),
  'RGB with optional palette':png(header(2),palette,chunk('IDAT',deflateSync(Buffer.from([0,1,2,3]))),end),
  'grayscale with transparency':png(header(0),chunk('tRNS',Buffer.from([0,0])),indexed,end),
  'grayscale alpha':png(header(4),chunk('IDAT',deflateSync(Buffer.from([0,1,255]))),end),
  'contiguous IDAT':png(header(),chunk('IDAT',rgba.subarray(0,5)),chunk('IDAT',rgba.subarray(5)),end),
  'Swift ImageIO RGB (metadata stripped)':swiftPNG(false),
  'Swift ImageIO RGBA (metadata stripped)':swiftPNG(true),
 };
}
// Generated from a synthetic 2x2 sRGB CGContext in Swift with
// CGImageDestination (UTType.png). Remove EXIF without changing pixel bytes;
// the existing upload contract intentionally disallows location metadata.
export function swiftPNG(alpha=true){
 const original=Buffer.from(alpha
  ?'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAAXNSR0IArs4c6QAAAERlWElmTU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAAABAAAAAqADAAQAAAABAAAAAgAAAADtGLyqAAAAE0lEQVQIHWM0aTjdwAAETCACBAAejwIDfFYN8wAAAABJRU5ErkJggg=='
  :'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAAXNSR0IArs4c6QAAAERlWElmTU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAAABAAAAAqADAAQAAAABAAAAAgAAAADtGLyqAAAAE0lEQVQIHWM0bjjDwMDABMRAAAARhQGDwP/DiQAAAABJRU5ErkJggg==','base64');
 const chunks=[signature];
 for(let i=8;i<original.length;){
  const next=i+12+original.readUInt32BE(i);
  if(original.toString('ascii',i+4,i+8)!=='eXIf')chunks.push(original.subarray(i,next));
  i=next;
 }
 return Buffer.concat(chunks);
}
