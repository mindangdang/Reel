import { BlurView } from 'expo-blur';
import type { BlurViewProps } from 'expo-blur';
import { GlassView, isGlassEffectAPIAvailable, isLiquidGlassAvailable } from 'expo-glass-effect';
import { Platform, StyleSheet, View } from 'react-native';
import type { ViewProps } from 'react-native';
import { useColors, useReduceTransparency } from '@/design/theme';
import { layout } from '@/design/tokens';

type GlassProps = ViewProps & { blurTarget?: BlurViewProps['blurTarget']; radius?: number };

export function GlassSurface({ children, style, blurTarget, radius = layout.glassRadius, ...props }: GlassProps) {
  const colors = useColors();
  const reduced = useReduceTransparency();
  const nativeGlass = !reduced && Platform.OS === 'ios' && isGlassEffectAPIAvailable() && isLiquidGlassAvailable();
  const blur = !reduced && !nativeGlass && (Platform.OS !== 'android' || (Number(Platform.Version) >= 31 && blurTarget));
  return <View {...props} style={[styles.shell, {
    backgroundColor: nativeGlass ? undefined : colors.surfaceElevated, borderRadius: radius,
    borderColor: nativeGlass || blur ? colors.glassBorder : colors.border, shadowColor: colors.shadow,
    boxShadow: '0 8px 24px ' + colors.shadowSoft,
  }, (nativeGlass || blur) && { backgroundColor: 'transparent' }, style]}>
    <View pointerEvents="none" style={[StyleSheet.absoluteFill, { borderRadius: radius, overflow: 'hidden' }]}>
      {nativeGlass ? <GlassView style={StyleSheet.absoluteFill} glassEffectStyle="regular" /> : blur ? (
        <BlurView style={StyleSheet.absoluteFill} tint={colors.dark ? 'dark' : 'light'} intensity={28}
          blurTarget={blurTarget} blurMethod="dimezisBlurViewSdk31Plus" />
      ) : null}
      {(nativeGlass || blur) && <View style={[StyleSheet.absoluteFill, { backgroundColor: colors.glass }]} />}
    </View>
    {children}
  </View>;
}

const styles = StyleSheet.create({
  shell: {
    borderWidth: StyleSheet.hairlineWidth,
  },
});
