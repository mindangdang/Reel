import { Image } from 'expo-image';
import { useEffect } from 'react';
import { StyleSheet, View } from 'react-native';
import { useApp } from '@/lib/api';
import { avatarMediaKey, loadProfilePhoto } from '@/lib/media/profile-photo';
import { useMediaResource } from '@/lib/media/use-media-resource';
import { mockMode } from '@/lib/config';
import { Icon, T, useColors } from './ui';

const demoPhotos = [
  require('@/assets/generated/person-1.webp'), require('@/assets/generated/person-2.webp'), require('@/assets/generated/person-3.webp'),
  require('@/assets/generated/person-4.webp'), require('@/assets/generated/person-5.webp'), require('@/assets/generated/person-6.webp'),
  require('@/assets/generated/person-7.webp'), require('@/assets/generated/person-8.webp'), require('@/assets/generated/person-9.webp'),
  require('@/assets/generated/person-10.webp'), require('@/assets/generated/person-11.webp'), require('@/assets/generated/person-12.webp'),
  require('@/assets/generated/person-13.webp'), require('@/assets/generated/person-14.webp'), require('@/assets/generated/person-15.webp'),
  require('@/assets/generated/person-16.webp'), require('@/assets/generated/person-17.webp'), require('@/assets/generated/person-18.webp'),
  require('@/assets/generated/person-19.webp'),
];

function avatarRadius(size: number, hero: boolean, circle: boolean, fillWidth: boolean) {
  if (hero) return 0;
  if (circle) return size / 2;
  return fillWidth ? 12 : size / 4;
}

function AvatarFallback({ name, size, hero, circle }: { name: string; size: number; hero: boolean; circle: boolean }) {
  if (!hero && !circle) return <Icon name="user" size={Math.min(30, size / 2)} />;
  return <T aria-hidden style={{ fontSize: hero ? 76 : 13, lineHeight: hero ? 86 : 19, fontWeight: '800' }}>
    {Array.from(name.trim()).slice(0, hero ? 2 : 1).join('')}
  </T>;
}

export function Avatar({ path, size = 68, name, fillWidth = false, circle = false, hero = false, revision = 0, onLoad, onError }: {
  path: string | null | undefined; size?: number; name: string; fillWidth?: boolean; revision?: number;
  circle?: boolean; hero?: boolean; onLoad?: () => void; onError?: () => void;
}) {
  const colors = useColors();
  const uid = useApp((state) => state.uid);
  const isFixture = path?.startsWith('fixture:');
  const demo = isFixture && mockMode ? demoPhotos[Number(path?.split(':')[1]) - 1] : null;
  const mediaKey = avatarMediaKey(uid, path, size, hero, revision);
  const photo = useMediaResource(
    mediaKey,
    (signal) => loadProfilePhoto(path!, mediaKey?.variant ?? 'full', signal),
    Boolean(mediaKey),
  );
  const source = demo ?? photo.uri;
  useEffect(() => {
    if (path && !source && (isFixture || photo.error)) onError?.();
  }, [path, source, isFixture, photo.error, onError]);
  const radius = avatarRadius(size, hero, circle, fillWidth);
  return <View style={[styles.avatar, { width: fillWidth || hero ? '100%' : size, height: size, borderRadius: radius, backgroundColor: colors.surfaceSubtle }]}>
    {source ? <Image source={source} style={StyleSheet.absoluteFill} contentFit="cover" cachePolicy={demo ? 'memory-disk' : 'none'}
      recyclingKey={demo ? path ?? undefined : photo.uri ?? undefined} onLoad={onLoad} onError={onError}
      accessible accessibilityLabel={name + ' 프로필 사진'} />
      : <AvatarFallback name={name} size={size} hero={hero} circle={circle} />}
  </View>;
}

export const cafePhoto = require('@/assets/generated/cafe.webp');
const styles = StyleSheet.create({ avatar: { overflow: 'hidden', alignItems: 'center', justifyContent: 'center', flexShrink: 0 } });
