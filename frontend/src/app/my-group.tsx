import { Redirect, useLocalSearchParams } from 'expo-router';
import { Empty, ErrorText, Screen, Skeleton } from '@/components/ui';
import FriendGroupHome from '@/features/friend-groups/FriendGroupHome';
import { useFriendGroup } from '@/features/friend-groups/api';
import { idSchema } from '@/infrastructure/supabase/contracts';

export default function LegacyGroup() {
  const { activity, member, room, section } = useLocalSearchParams<{ activity?: string; member?: string; room?: string; section?: string }>();
  const id = idSchema.safeParse(activity).data;
  const roomId = idSchema.safeParse(room).data;
  const memberId = idSchema.safeParse(member).data;
  if (id) return <Redirect href={{ pathname: '/group-activity/[id]', params: { id } }} />;
  if ((activity !== undefined) || (room !== undefined && !roomId) || (member !== undefined && !memberId)) {
    return <Screen back><Empty title="그룹 주소를 확인해 주세요" /></Screen>;
  }
  if (section === 'activity' && roomId) return <AppointmentRedirect room={roomId} />;
  return <LegacyCurrentGroup room={roomId} member={memberId} section={section} />;
}

function AppointmentRedirect({ room }: { room: string }) {
  return <Redirect href={{ pathname: '/group-appointment/[id]', params: { id: room } }} />;
}

function LegacyCurrentGroup({ room, member, section }: { room?: string; member?: string; section?: string }) {
  const active = useFriendGroup();
  if (active.isPending) return <Screen back><Skeleton /></Screen>;
  if (active.error) return <Screen back><ErrorText error={active.error} retry={() => void active.refetch()} /></Screen>;
  const current = active.data?.state === 'ACTIVE' ? active.data.room : undefined;
  if (room && current !== room) return <Screen back><Empty title="이 그룹의 현재 설정을 열 수 없어요" /></Screen>;
  if (section === 'activity') return current ? <AppointmentRedirect room={current} />
    : <Screen back><Empty title="조율할 그룹 약속이 없어요" /></Screen>;
  return <FriendGroupHome manage member={member} section={section} />;
}
