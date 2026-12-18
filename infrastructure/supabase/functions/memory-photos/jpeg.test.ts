import assert from 'node:assert/strict';
import jpeg from 'npm:jpeg-js@0.4.4';
import { maxPhotoBytes, privateJpeg, profilePhotoVariants } from './jpeg.ts';

Deno.test('profile variants use one bounded source and a 192-pixel thumbnail', () => {
  const width = 640;
  const height = 480;
  const data = new Uint8Array(width * height * 4);
  for (let i = 0; i < data.length; i += 4) {
    data[i] = i % 255;
    data[i + 1] = (i / 37) % 255;
    data[i + 3] = 255;
  }
  const jpegBytes = jpeg.encode({ width, height, data }, 75).data;
  const { original, thumbnail } = profilePhotoVariants(jpegBytes);
  const fullImage = jpeg.decode(original, { useTArray: true });
  const smallImage = jpeg.decode(thumbnail, { useTArray: true });
  assert.deepEqual([fullImage.width, fullImage.height], [640, 480]);
  assert.deepEqual([smallImage.width, smallImage.height], [192, 144]);
  assert(thumbnail.length < original.length);
  console.log(`Synthetic JPEG transfer bytes: original=${original.length}, thumbnail=${thumbnail.length}`);
});

Deno.test('profile variants reject malformed and oversized image data', () => {
  assert.throws(() => profilePhotoVariants(Uint8Array.of(255, 216, 11, 12)));
  assert.throws(() => profilePhotoVariants(new Uint8Array(maxPhotoBytes + 1)));
});

Deno.test('private encodings strip the decoded JPEG EXIF buffer', () => {
  const source = jpeg.encode({ width: 1, height: 1, data: Uint8Array.of(0, 60, 120, 255) }, 95).data;
  const marker = Uint8Array.of(0xff, 0xe1, 0x00, 0x0f, ...new TextEncoder().encode('Exif\0\0TESTGPS'));
  const input = Uint8Array.of(...source.subarray(0, 2), ...marker, ...source.subarray(2));
  const { original, thumbnail } = profilePhotoVariants(input);
  for (const output of [original, thumbnail, privateJpeg(input)]) {
    assert.equal(new TextDecoder().decode(output).includes('TESTGPS'), false);
    assert.equal(jpeg.decode(output).width, 1);
  }
});
