import { BlurTargetView, BlurView } from 'expo-blur';
import { router } from 'expo-router';
import { useRef, useState, type ElementRef } from 'react';
import { Platform, Pressable, StyleSheet, useWindowDimensions, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import Svg, { Defs, LinearGradient, Rect, Stop } from 'react-native-svg';
import { GlassSurface } from '@/components/glass';
import { Avatar } from '@/components/photos';
import { Icon, Row, T, useColors } from '@/components/ui';
import { useReduceTransparency } from '@/design/theme';
import { layout } from '@/design/tokens';
import type { Self } from '@/lib/types';

function profileMetadata(self: Self) {
  return [self.age == null ? null : `${self.age}세`, self.region, self.identity ? '본인 인증 완료' : null,
    self.face ? '얼굴 확인 완료' : null].filter(Boolean).join(' · ');
}

export function ProfileHero({ self }: { self: Self }) {
  const colors = useColors();
  const insets = useSafeAreaInsets();
  const { height, fontScale } = useWindowDimensions();
  const reduced = useReduceTransparency();
  const target = useRef<ElementRef<typeof View>>(null);
  const name = self.nickname || '내 프로필';
  return <View style={{ marginHorizontal: -layout.gutter, marginTop: -(Math.max(insets.top, 16) + 12) }}>
    <View>
      <BlurTargetView ref={target}>
        <Avatar path={self.photo} name={name} size={Math.max(280, height * 0.46)} hero />
      </BlurTargetView>
      <View style={styles.bottom} pointerEvents="none">
        {Boolean(self.photo) && !reduced && <BlurView nativeID="profile-photo-blur" style={StyleSheet.absoluteFill}
          intensity={28} tint={colors.dark ? 'dark' : 'light'} blurTarget={target} blurMethod="dimezisBlurViewSdk31Plus" />}
        <Svg style={StyleSheet.absoluteFill} width="100%" height="100%">
          <Defs><LinearGradient id="profile-fade" x1="0%" y1="0%" x2="0%" y2="100%">
            <Stop offset="0%" stopColor={colors.background} stopOpacity={reduced ? 1 : 0} />
            <Stop offset="100%" stopColor={colors.background} stopOpacity={1} />
          </LinearGradient></Defs>
          <Rect width="100%" height="100%" fill="url(#profile-fade)" />
        </Svg>
      </View>
    </View>
    <GlassSurface radius={24} blurTarget={Platform.OS === 'android' ? undefined : target}
      style={{ position: 'absolute', top: insets.top + 12, right: 16 }}>
      <Pressable accessibilityRole="button" accessibilityLabel="알림" style={styles.circular} onPress={() => router.push('/notifications')}>
        <Icon name="bell" />
      </Pressable>
    </GlassSurface>
    <View style={{ gap: 7, paddingHorizontal: layout.gutter, backgroundColor: colors.background }}>
      <ProfileName key={name + fontScale} name={name} verified={Boolean(self.identity)} />
      <T type="small" color={colors.textSecondary}>{profileMetadata(self)}</T>
      <Pressable accessibilityRole="button" onPress={() => router.push('/profile-edit')} style={[styles.edit,
        { backgroundColor: colors.dark ? colors.actionPrimary : colors.surface, borderColor: colors.borderStrong }]}>
        <T color={colors.dark ? colors.actionForeground : colors.textPrimary} style={{ fontWeight: '600' }}>프로필 수정</T>
      </Pressable>
    </View>
  </View>;
}

const nameSizes = [44, 36, 30];

function ProfileName({ name, verified }: { name: string; verified: boolean }) {
  const colors = useColors();
  const [width, setWidth] = useState(0);
  const [measured, setMeasured] = useState<Record<number, number>>({});
  const size = nameSizes.find((font) => measured[font] <= width - (verified ? 41 : 0)) ?? 30;
  return <Row style={{ alignSelf: 'stretch', gap: 9, overflow: 'hidden' }}
    onLayout={(event) => setWidth(event.nativeEvent.layout.width)}>
    <T numberOfLines={1} accessibilityRole="header" accessibilityLabel={name}
      style={{ flexShrink: 1, minWidth: 0, fontSize: size, lineHeight: size + 6, fontWeight: '800' }}>{name}</T>
    {verified && <View accessible accessibilityLabel="본인 인증 완료" style={[styles.verified, { backgroundColor: colors.accentSurface }]}>
      <Icon name="shield" color={colors.textPrimary} size={18} />
      <View style={{ backgroundColor: colors.accent, width: 5, height: 5, borderRadius: 3, position: 'absolute', right: 5, bottom: 5 }} />
    </View>}
    <View pointerEvents="none" accessibilityElementsHidden importantForAccessibility="no-hide-descendants" aria-hidden
      style={styles.nameMeasurement}>
      {nameSizes.map((fontSize) => <T key={fontSize} style={{ alignSelf: 'flex-start', fontSize, lineHeight: fontSize + 6, fontWeight: '800' }}
        onLayout={(event) => {
          const naturalWidth = event.nativeEvent.layout.width;
          setMeasured((current) => current[fontSize] === naturalWidth ? current : { ...current, [fontSize]: naturalWidth });
        }}>{name}</T>)}
    </View>
  </Row>;
}

const styles = StyleSheet.create({
  nameMeasurement: { position: 'absolute', left: 0, top: 0, width: 2400, opacity: 0 },
  bottom: { position: 'absolute', left: 0, right: 0, bottom: 0, height: 120, overflow: 'hidden' },
  circular: { width: 46, height: 46, borderRadius: 23, justifyContent: 'center', alignItems: 'center' },
  verified: { width: 32, height: 32, borderRadius: 16, justifyContent: 'center', alignItems: 'center' },
  edit: { alignSelf: 'flex-start', minHeight: 52, justifyContent: 'center', borderRadius: 28, paddingHorizontal: 22,
    borderWidth: StyleSheet.hairlineWidth },
});
