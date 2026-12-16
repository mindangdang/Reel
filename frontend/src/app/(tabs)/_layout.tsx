import { Redirect, Tabs } from 'expo-router';
import { StyleSheet, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { GlassSurface } from '@/components/glass';
import { Busy, ErrorText, Icon, Screen, useColors } from '@/components/ui';
import type { IconName } from '@/components/ui';
import { layout } from '@/design/tokens';
import { useApp, useData } from '@/lib/api';

type Destination = { name: string; label: string; icon: IconName };

const tabs: Destination[] = [
  { name: 'index', label: '홈', icon: 'home' },
  { name: 'social', label: '채팅', icon: 'message-circle' },
  { name: 'me', label: '프로필', icon: 'user' },
];

export default function TabLayout() {
  const colors = useColors();
  const inset = useSafeAreaInsets();
  const ready = useApp((state) => state.ready);
  const uid = useApp((state) => state.uid);
  const self = useData('self');
  if (!ready || (uid && self.isPending)) return <View style={{ flex: 1, backgroundColor: colors.background }}><Busy /></View>;
  if (!uid) return <Redirect href="/socialing-welcome" />;
  if (self.error) return <Screen header={false}><ErrorText error={self.error} retry={() => void self.refetch()} /></Screen>;
  if (!self.data?.active) return <Redirect href="/onboarding" />;
  return <Tabs screenOptions={{
    headerShown: false, tabBarActiveTintColor: colors.textPrimary, tabBarInactiveTintColor: colors.textMuted,
    tabBarHideOnKeyboard: true,
    tabBarStyle: [styles.bar, { bottom: inset.bottom + 8 }],
    tabBarItemStyle: styles.item, tabBarLabelStyle: styles.label, tabBarLabelPosition: 'below-icon',
    tabBarBackground: () => <GlassSurface pointerEvents="none" style={StyleSheet.absoluteFill} />,
  }} safeAreaInsets={{ bottom: 0 }}>
    {tabs.map((tab) => <Tabs.Screen key={tab.name} name={tab.name} options={{
      title: tab.label,
      tabBarAccessibilityLabel: tab.label,
      tabBarIcon: ({ color, focused }) => <View style={[styles.tabIcon, focused && { backgroundColor: colors.surfaceSubtle }]}>
        <Icon name={tab.icon} color={color} size={24} />
        {focused && <View style={[styles.dot, { backgroundColor: colors.accent, borderColor: colors.actionPrimary }]} />}
      </View>,
    }} />)}
    <Tabs.Screen name="activities" options={{ href: null }} />
  </Tabs>;
}

const styles = StyleSheet.create({
  bar: {
    position: 'absolute', left: 16, right: 16, maxWidth: layout.dockWidth, marginHorizontal: 'auto',
    height: layout.tabsHeight, minHeight: layout.tabsHeight, borderTopWidth: 0, elevation: 0,
    borderRadius: layout.glassRadius, backgroundColor: 'transparent', paddingHorizontal: 8,
  },
  item: { minHeight: 48, paddingVertical: 6 },
  label: { fontWeight: '700', fontSize: 11 },
  tabIcon: { minWidth: 41, height: 30, alignItems: 'center', justifyContent: 'center', paddingBottom: 4, borderRadius: 14 },
  dot: { position: 'absolute', bottom: 0, alignSelf: 'center', width: 6, height: 6, borderRadius: 3, borderWidth: 1 },
});
