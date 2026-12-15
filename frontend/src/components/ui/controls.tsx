import { useState } from 'react';
import { ActivityIndicator, Animated, Platform, Pressable, StyleSheet, TextInput, View, type TextInputProps } from 'react-native';
import { useColors, useReduceMotion } from '@/design/theme';
import { motion } from '@/design/tokens';
import { Icon, T, type IconName } from './primitives';

const AnimatedPressable = Animated.createAnimatedComponent(Pressable);

/** Spring press feedback that follows touch-down and can be interrupted mid-flight. */
export function usePressScale() {
  const reduced = useReduceMotion();
  const [scale] = useState(() => new Animated.Value(1));
  const to = (value: number) => {
    if (reduced) { scale.setValue(1); return; }
    Animated.spring(scale, { toValue: value, ...motion.spring, useNativeDriver: Platform.OS !== 'web' }).start();
  };
  return {
    scale,
    onPressIn: () => to(motion.pressScale),
    onPressOut: () => to(1),
  };
}

export function Button({ label, onPress, icon, variant = 'primary', disabled = false, busy = false, compact = false }: {
  label: string; onPress: () => void; icon?: IconName; variant?: 'primary' | 'secondary' | 'ghost' | 'danger'; disabled?: boolean; busy?: boolean; compact?: boolean;
}) {
  const colors = useColors();
  const press = usePressScale();
  const variants = {
    primary: { foreground: colors.actionForeground, background: colors.actionPrimary, border: 'transparent' },
    secondary: { foreground: colors.textPrimary, background: colors.surfaceSubtle, border: 'transparent' },
    ghost: { foreground: colors.textPrimary, background: 'transparent', border: colors.border },
    danger: { foreground: colors.dangerForeground, background: colors.dangerSurface, border: colors.dangerForeground },
  };
  const { foreground, background, border } = disabled
    ? { foreground: colors.textMuted, background: colors.surfaceSubtle, border: 'transparent' }
    : variants[variant];
  return <AnimatedPressable accessibilityRole="button" accessibilityLabel={label} accessibilityState={{ disabled: disabled || busy, busy }}
    disabled={disabled || busy} onPress={onPress} onPressIn={press.onPressIn} onPressOut={press.onPressOut}
    style={({ pressed }) => [styles.button, compact && styles.compact,
      { backgroundColor: background, borderColor: border, transform: [{ scale: press.scale }] },
      pressed && !disabled && { opacity: 0.92 }]}>
    {busy ? <ActivityIndicator size="small" color={foreground} /> : (icon || variant === 'danger') && <Icon name={icon ?? 'alert-triangle'} size={17} color={foreground} />}
    <T type="small" color={foreground} style={{ fontWeight: '700', flexShrink: 1, textAlign: 'center' }}>{label}</T>
  </AnimatedPressable>;
}

export function IconButton({ name, label, onPress, surface = false }: {
  name: IconName; label: string; onPress: () => void; surface?: boolean;
}) {
  const colors = useColors();
  const press = usePressScale();
  return <AnimatedPressable accessibilityRole="button" accessibilityLabel={label} onPress={onPress}
    onPressIn={press.onPressIn} onPressOut={press.onPressOut}
    style={({ pressed }) => [styles.iconButton,
      surface && { backgroundColor: colors.glassInput, borderColor: colors.glassBorder, borderWidth: StyleSheet.hairlineWidth },
      { transform: [{ scale: press.scale }] }, pressed && { opacity: 0.8 }]}>
    <Icon name={name} />
  </AnimatedPressable>;
}
export function Field({ label, style, ...props }: TextInputProps & { label: string }) {
  const colors = useColors();
  return <View style={{ gap: 7 }}>
    <T type="small" style={{ fontWeight: '700' }}>{label}</T>
    <TextInput accessibilityLabel={label} placeholderTextColor={colors.textMuted}
      selectionColor={colors.selection} cursorColor={colors.textPrimary} {...props}
      style={[styles.input, { backgroundColor: colors.surface, borderColor: colors.borderStrong, color: colors.textPrimary },
        props.multiline && { minHeight: 88, textAlignVertical: 'top' }, style]} />
  </View>;
}

export function Choice({ label, accessibilityLabel = label, active, onPress, icon, compact = false }: {
  label: string; accessibilityLabel?: string; active: boolean; onPress: () => void; icon?: IconName; compact?: boolean;
}) {
  const colors = useColors();
  const press = usePressScale();
  return <AnimatedPressable accessibilityRole="button" accessibilityLabel={accessibilityLabel} accessibilityState={{ selected: active }} aria-pressed={active} onPress={onPress}
    onPressIn={press.onPressIn} onPressOut={press.onPressOut}
    style={({ pressed }) => [styles.choice, compact && styles.choiceCompact, { backgroundColor: active ? colors.actionPrimary : colors.surface,
      borderColor: active ? colors.actionPrimary : colors.border, transform: [{ scale: press.scale }] },
      pressed && { opacity: 0.92 }]}>
    {icon && <Icon name={icon} size={15} color={active ? colors.actionForeground : colors.textPrimary} />}
    <T type="small" color={active ? colors.actionForeground : colors.textPrimary} style={{ fontWeight: '700', flexShrink: 1 }}>{label}</T>
  </AnimatedPressable>;
}

const styles = StyleSheet.create({
  button: { flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: 7, paddingHorizontal: 15, paddingVertical: 8,
    minHeight: 52, borderRadius: 16, borderWidth: 1 },
  compact: { minHeight: 48, paddingHorizontal: 12 },
  iconButton: { width: 48, height: 48, alignItems: 'center', justifyContent: 'center', borderRadius: 24 },
  input: { borderWidth: StyleSheet.hairlineWidth, borderRadius: 12, paddingHorizontal: 13, paddingVertical: 12, fontSize: 16, minHeight: 50 },
  choice: { paddingHorizontal: 13, minHeight: 48, borderRadius: 100, borderWidth: StyleSheet.hairlineWidth,
    flexDirection: 'row', alignItems: 'center', gap: 6 },
  choiceCompact: { minHeight: 44, paddingHorizontal: 12 },
});
