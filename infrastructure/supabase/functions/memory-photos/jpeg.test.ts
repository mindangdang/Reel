import assert from 'node:assert/strict';
import jpeg from 'npm:jpeg-js@0.4.4';
import { maxPhotoBytes, profilePhotoVariants } from './jpeg.ts';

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
