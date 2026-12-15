import { ImageManipulator, SaveFormat } from 'expo-image-manipulator';

/**
 * Resize (only when the longest side exceeds maxDimension), re-encode as JPEG
 * without EXIF, and release the editor/image handles. Domain policies such as
 * size limits, consent, and upload destinations stay with each caller.
 */
export async function renderJpeg(
  source: { uri: string; width: number; height: number },
  options: { maxDimension: number; compress: number; base64?: boolean },
) {
  const edit = ImageManipulator.manipulate(source.uri);
  try {
    if (Math.max(source.width, source.height) > options.maxDimension) {
      edit.resize(source.width >= source.height
        ? { width: options.maxDimension } : { height: options.maxDimension });
    }
    const image = await edit.renderAsync();
    try {
      return await image.saveAsync({ format: SaveFormat.JPEG, compress: options.compress, base64: options.base64 });
    } finally {
      image.release();
    }
  } finally {
    edit.release();
  }
}
