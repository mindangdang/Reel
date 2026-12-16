import { router } from 'expo-router';
import { Pressable, StyleSheet, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { GlassSurface } from '@/components/glass';
import { Avatar } from '@/components/photos';
import { Icon, Row, T, useColors, type IconName } from '@/components/ui';
import { layout } from '@/design/tokens';
import { useFriendGroup } from '@/features/friend-groups/api';
import type { Group, Self } from '@/lib/types';

export function FriendChatHeader({ item, self, settings, toggle }: {
  item: Group; self?: Self; settings: boolean; toggle: () => void;
}) {
  const colors = useColors();
  const inset = useSafeAreaInsets();
  const group = useFriendGroup();
  const current = group.data?.room === item.id;
  const intro = current ? group.data?.intro ?? [] : [];
  const people = item.members.map((member) => ({
    id: member.id, name: member.nickname, photo: self?.id === member.id ? self.photo : intro.find(({ id }) => id === member.id)?.photo,
  }));
  const remaining = Math.max(0, item.memberCount - 3);
  return <View pointerEvents="box-none" style={[styles.wrap, { top: inset.top + 8 }]}>
    <GlassSurface style={styles.bar}>
      <HeaderButton name="arrow-left" label="뒤로 가기" onPress={() => router.canGoBack() ? router.back() : router.replace('/social')} />
      <View style={{ flex: 1, gap: 2, minWidth: 0 }}>
        <T type="h3" numberOfLines={1} accessibilityRole="header" style={{ fontSize: 17, lineHeight: 22 }}>{item.name}</T>
        <T type="caption" style={{ fontSize: 13 }}>{item.memberCount}명</T>
      </View>
      <Pressable accessibilityRole="button" accessibilityLabel="그룹 멤버 보기"
        onPress={() => current ? router.push({ pathname: '/my-group', params: { room: item.id, section: 'members' } }) : !settings && toggle()}>
        <Row style={{ gap: 0, minHeight: 44 }}>
          {people.slice(0, 3).map((person, index) => <View key={person.id} accessibilityElementsHidden aria-hidden
            style={{ marginLeft: index > 0 ? -10 : 0, borderRadius: 20, borderWidth: 1, borderColor: colors.surface }}>
            <Avatar path={person.photo} name={person.name} size={34} circle />
          </View>)}
          {remaining > 0 && <View style={[styles.more, { backgroundColor: colors.surfaceSubtle }]}>
            <T type="caption">+{remaining}</T>
          </View>}
        </Row>
      </Pressable>
      <HeaderButton name={settings ? 'message-circle' : 'more-horizontal'} label={settings ? '채팅 보기' : '더보기'} onPress={toggle} />
    </GlassSurface>
  </View>;
}

function HeaderButton({ name, label, onPress }: { name: IconName; label: string; onPress: () => void }) {
  const colors = useColors();
  return <Pressable accessibilityRole="button" accessibilityLabel={label} onPress={onPress}
    style={({ pressed }) => [styles.control, { backgroundColor: colors.surfaceSubtle }, pressed && { opacity: 0.72 }]}>
    <Icon name={name} size={20} />
  </Pressable>;
}

const styles = StyleSheet.create({
  wrap: { position: 'absolute', left: 16, right: 16, zIndex: 2, alignItems: 'center' },
  bar: { width: '100%', maxWidth: layout.maxWidth, minHeight: 64, flexDirection: 'row', gap: 7, alignItems: 'center', padding: 7 },
  control: { width: 44, height: 44, borderRadius: 22, alignItems: 'center', justifyContent: 'center' },
  more: { width: 29, height: 29, marginLeft: -9, borderRadius: 15, justifyContent: 'center', alignItems: 'center' },
});
