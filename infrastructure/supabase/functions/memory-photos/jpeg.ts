import jpeg from 'npm:jpeg-js@0.4.4';

export const maxPhotoBytes = 950_000;

function decode(bytes: Uint8Array) {
  if (bytes.length > maxPhotoBytes || bytes[0] !== 0xff || bytes[1] !== 0xd8) throw new Error('Invalid JPEG');
  return jpeg.decode(bytes, { useTArray: true, maxResolutionInMP: 1.5, maxMemoryUsageInMB: 28 });
}

function encode({ width, height, data }: { width: number; height: number; data: Uint8Array }, quality: number) {
  // Re-encode only decoded pixels, so private metadata never reaches storage.
  const encoded = jpeg.encode({ width, height, data }, quality).data;
  if (encoded.length > maxPhotoBytes) throw new Error('Photo too large');
  return Uint8Array.from(encoded);
}

export function privateJpeg(bytes: Uint8Array) {
  return encode(decode(bytes), 78);
}

export function profilePhotoVariants(bytes: Uint8Array) {
  const image = decode(bytes);
  const scale = Math.min(1, 192 / Math.max(image.width, image.height));
  const width = Math.max(1, Math.round(image.width * scale));
  const height = Math.max(1, Math.round(image.height * scale));
  const data = new Uint8Array(width * height * 4);
  for (let y = 0; y < height; y += 1) {
    for (let x = 0; x < width; x += 1) {
      const pixel = (Math.floor(y * image.height / height) * image.width + Math.floor(x * image.width / width)) * 4;
      data.set(image.data.subarray(pixel, pixel + 4), (y * width + x) * 4);
    }
  }
  return { original: encode(image, 78), thumbnail: encode({ width, height, data }, 72) };
}
