import { router } from 'expo-router';
import { Button, Card, Heading, NavRow, T } from '@/components/ui';
import { observeSocialEngagement } from '@/lib/product-observation';
import { useFriendCommitment } from './commitment-api';

export function PostActivityActions({ id, room, finished }: { id: string; room: string; finished: boolean }) {
  const receipt = useFriendCommitment(id, finished);
  if (!finished || receipt.isError || !receipt.data?.attendance) return null;
  const points = receipt.data.pointsEarned;
  return <Card>
    <Heading title="함께한 활동을 이어가 볼까요?" />
    {typeof points === 'number' && points > 0 && <T type="small">이번 참석 보상 +{points}{receipt.data.creditMode ? 'C' : 'P'}</T>}
    {receipt.data.deposit && <T type="small">이 화면의 내 참가 내역에서 {receipt.data.creditMode ? '크레딧' : '보증금'} 반환 상태를 확인할 수 있어요.</T>}
    <Button label="우리 그룹과 다음 활동 정하기" icon="calendar" onPress={() => {
      observeSocialEngagement('post_activity_action_selected', 'activity_completed', 'next', undefined, id);
      router.push({ pathname: '/group-appointment/[id]', params: { id: room } });
    }} />
    <NavRow href={{ pathname: '/my-group', params: { section: 'members', room } }} title="함께 만난 그룹원" icon="users" push />
  </Card>;
}
