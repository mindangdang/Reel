import { router } from 'expo-router';
import { useState } from 'react';
import { Pressable } from 'react-native';
import { Avatar } from '@/components/photos';
import { Button, Card, ErrorText, Heading, Row, Skeleton, T } from '@/components/ui';
import { sessionTime } from '@/features/experience-programs/contract';
import { useData } from '@/lib/api';
import { useGroupActivities, type FriendGroup } from './api';
import { useExperiencePlan } from './experience-plan-api';
import { useHomeCommitments } from './commitment-api';
import { conversationStage, openGroupPoll } from './group-engagement';
import { deriveGroupHomeAction } from './home-state';

export function GroupOverview({ group, room, self }: {
  group: FriendGroup; room: string; self?: { nickname?: string | null; photo?: string | null };
}) {
  const schedule = useGroupActivities(room);
  const planMatch = group.socialing?.experienceFlow ? group.socialing.match : undefined;
  const planning = useExperiencePlan(planMatch);
  const followup = planning.data;
  const coordinatingFollowup = Boolean(followup?.followup && !followup.appointment && followup.availabilityCount > 0);
  const clock = useData('self').data?.now;
  const [loadedAt] = useState(Date.now);
  const now = clock ? Date.parse(clock) : loadedAt;
  const scheduled = (schedule.data ?? []).flatMap((item) => {
    const start = item.chosen && item.options[item.chosen - 1];
    return start && !item.private && item.state !== 'CANCELLED' ? [{ item, start, at: Date.parse(start) }] : [];
  }).sort((a, b) => a.at - b.at);
  const commitments = scheduled.filter(({ item }) => item.commitmentStarted);
  const reads = useHomeCommitments(commitments.map(({ item }) => item.id));
  const receipts = new Map(commitments.map(({ item }, index) => [item.id, reads[index].data]));
  const awaiting = reads.find((read) => read.isLoading);
  const failed = reads.find((read) => read.isError);
  const stage = conversationStage(group.lastMessageAt, group.inactive, now);
  const poll = openGroupPoll(schedule.data, now);
  const chat = { pathname: '/group/[id]' as const, params: { id: room } };
  const plan = { pathname: '/group-appointment/[id]' as const, params: { id: room } };
  const extension = { pathname: '/my-group' as const, params: { section: 'engagement', room } };
  const action = deriveGroupHomeAction({
    appointments: homeAppointments(scheduled, receipts, now),
    deadline: group.engagement?.deadlineNotice, coordinating: Boolean(poll) || coordinatingFollowup, firstConversation: stage === 'first',
  });
  const planStatus = planActionStatus(planMatch, action.kind, planning);
  const pendingAction = schedule.isPending || awaiting || planStatus?.isPending;
  const actionError = schedule.error ?? failed?.error ?? planStatus?.error;
  const retryAction = () => void (schedule.error ? schedule.refetch() : failed ? failed.refetch() : planning.refetch());
  const next = groupHomeLink(action, { chat, plan, extension });
  const activity = 'id' in action ? scheduled.find(({ item }) => item.id === action.id) : undefined;
  return <>
    <MembersCard group={group} room={room} self={self} />
    {pendingAction && <Skeleton count={1} />}
    <ErrorText error={actionError} retry={retryAction} />
    {!pendingAction && !actionError && <Card>
      <Heading title={next.title} subtitle={activity ? activity.item.title + ' · ' + sessionTime(activity.start) : poll?.title} />
      <Button label={next.label} icon={action.kind === 'chat' ? 'message-circle' : 'calendar'} onPress={() => router.push(next.href)} />
    </Card>}
  </>;
}

function MembersCard({ group, room, self }: {
  group: FriendGroup; room: string; self?: { nickname?: string | null; photo?: string | null };
}) {
  return (
      <Card>
        <Heading title={group.identity?.title ?? '현재 친구 그룹'} />
        <Row style={{ flexWrap: 'wrap', gap: 10 }}>
          {self?.nickname ? <Row><Avatar path={self.photo} name={self.nickname} size={30} /><T type="small">나</T></Row> : null}
          {group.members.map((member) => <Pressable key={member.id} accessibilityRole="button" accessibilityLabel={member.name + ' 프로필'}
            onPress={() => router.push({ pathname: '/my-group', params: { member: member.id, room } })}>
            <Row>
              <Avatar path={group.intro.find((intro) => intro.id === member.id)?.photo} name={member.name} size={32} />
              <T type="small">{member.name}</T>
            </Row>
          </Pressable>)}
        </Row>
      </Card>
  );
}

type ScheduledActivity = {
  item: NonNullable<ReturnType<typeof useGroupActivities>['data']>[number]; start: string; at: number;
};
type HomeReceipt = ReturnType<typeof useHomeCommitments>[number]['data'];

function homeAppointments(scheduled: ScheduledActivity[], receipts: Map<string, HomeReceipt>, now: number) {
  return scheduled.map(({ item, at }) => {
    const receipt = receipts.get(item.id);
    return {
      id: item.id, confirmed: item.confirmed,
      live: (item.confirmed || item.commitmentStarted) && at + (item.confirmed ? item.minutes * 60_000 : 0) >= now
        && (!receipt || ['CONSENT_PENDING', 'PROPOSED', 'CONFIRMED'].includes(receipt.status)),
      canCheckIn: receipt?.canCheckIn,
      canDeposit: receipt?.canDeposit,
      settlement: receipt?.review === 'OPEN' || receipt?.canDispute || receipt?.deposit === 'UNDER_REVIEW'
        || Boolean(receipt && !receipt.attendance && receipt.status === 'CONFIRMED')
        || Boolean(receipt?.deposit && ['CANCEL_PENDING', 'REFUND_PENDING', 'REFUND_PROCESSING'].includes(receipt.deposit)),
    };
  });
}

function planActionStatus(match: string | null | undefined, action: ReturnType<typeof deriveGroupHomeAction>['kind'],
  query: ReturnType<typeof useExperiencePlan>) {
  const timeSensitive = ['check-in', 'deposit', 'deadline', 'terms'].includes(action);
  return match && !timeSensitive ? query : undefined;
}

const activityActions = {
  'check-in': { title: '지금 체크인할 수 있어요', label: 'GPS 체크인 열기' },
  deposit: { title: '내 예치로 참가를 확정해 주세요', label: '참가 확정 열기' },
  terms: { title: '약속 조건과 참가 상태를 확인해요', label: '참가 조건 확인' },
  upcoming: { title: '예정된 약속', label: '약속 상세 보기' },
  settlement: { title: '참석 및 정산 상태를 확인해요', label: '참석과 반환 보기' },
  completed: { title: '함께한 만남을 돌아봐요', label: '첫 활동과 다음 행동 보기' },
};

function groupHomeLink(action: ReturnType<typeof deriveGroupHomeAction>, links: {
  chat: { pathname: '/group/[id]'; params: { id: string } };
  plan: { pathname: '/group-appointment/[id]'; params: { id: string } };
  extension: { pathname: '/my-group'; params: { section: string; room: string } };
}) {
  if (action.id) return { ...activityActions[action.kind], href: {
    pathname: '/group-activity/[id]' as const, params: { id: action.id },
  } };
  if (action.kind === 'deadline') return { title: '소셜링 시간이 얼마 남지 않았어요', label: '그룹 지속 여부 확인', href: links.extension };
  if (action.kind === 'chat') return { title: '서로 알아가는 첫 대화', label: '첫 대화 시작하기', href: links.chat };
  return { title: '함께할 약속을 정해요', label: '약속 정하기', href: links.plan };
}
