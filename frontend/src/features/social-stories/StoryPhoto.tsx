import { Image } from 'expo-image';
import { ErrorText } from '@/components/ui';
import { useStoryPhoto } from './api';

function StoryPhotoImage({ base64 }: { base64: string }) {
  return <Image source={`data:image/jpeg;base64,${base64}`} cachePolicy="none" contentFit="contain"
    alt="스토리에 공유한 일상 사진" style={{ width: '100%', height: 190 }} />;
}

export function StoryPhoto({ target, storyId, version }: { target: string; storyId: string; version: string }) {
  const photo = useStoryPhoto(target, storyId, version);
  if (photo.error) return <ErrorText error={photo.error} retry={() => void photo.refetch()} />;
  return photo.data ? <StoryPhotoImage base64={photo.data} /> : null;
}
