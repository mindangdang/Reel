import AsyncStorage from '@react-native-async-storage/async-storage';
import { useQuery } from '@tanstack/react-query';
import { router } from 'expo-router';
import { useState } from 'react';
import { Pressable } from 'react-native';
import { Avatar } from '@/components/photos';
import { Badge, Button, Card, ErrorText, Heading, NavRow, Row, Screen, Skeleton, T } from '@/components/ui';
import { money, sessionTime } from '@/features/experience-programs/contract';
import { useTeamOnboarding } from '@/features/social-profile/api';
import { hasOpenSocialing, useSocialingRound, useSocialingStatus } from '@/features/socialing/api';
import { formats, seoulTime } from '@/features/socialing/contract';
import { queryClient, useApp, useCommand, useData } from '@/lib/api';
import { useFriendGroup, useFriendGroupWrite, useGroupActivities, type FriendGroup } from './api';
import { GroupEngagementNotice } from './GroupEngagementNotice';
import { GroupWorkspace } from './GroupWorkspace';
import { useExperiencePlan } from './experience-plan-api';
import { useHomeCommitments } from './commitment-api';
import { conversationStage, openGroupPoll } from './group-engagement';
import { TeamOffer } from './TeamOffer';
import { deriveGroupHomeAction, deriveSocialingHomeView } from './home-state';
import { IntroDeck } from './IntroDeck';
import { IntroSafety } from './IntroSafety';

export default function FriendGroupHome({ manage = false, member, section }: { manage?: boolean; member?: string; section?: string }) {
  const uid = useApp((state) => state.uid);
  return <GroupScreen key={uid} manage={manage} member={member} section={section} />;
}

function GroupScreen({ manage, member, section }: { manage: boolean; member?: string; section?: string }) {
  const self = useData('self').data;
  const region = self?.region;
  const status = useFriendGroup();
  const socialing = useSocialingStatus(Boolean(self?.active) && status.data?.state === 'IDLE');
  const team = useTeamOnboarding(self?.active && status.data?.state === 'IDLE' ? self.id : null);
  const round = useSocialingRound(status.data?.state === 'IDLE' && Boolean(socialing.data?.v15), socialing.data?.state);
  const group = status.error ? undefined : status.data;
  const [loadedAt] = useState(Date.now);
  const now = self?.now ? Date.parse(self.now) : loadedAt;
  const [reviewRoom, setReviewRoom] = useState<string>();
  const write = useFriendGroupWrite();
  const leaveGroup = useCommand();
  const active = group?.state === 'ACTIVE' && group.room;
  const unseen = group?.intro.findIndex((member) => !member.seen) ?? -1;
  const storageKey = 'friend-intro:' + (self?.id ?? '') + ':' + (active || '');
  const introKey = [self?.id, 'friend-intro', active];
  const snoozed = useQuery({
    queryKey: introKey, queryFn: () => AsyncStorage.getItem(storageKey).catch(() => null),
    enabled: Boolean(self && active && unseen >= 0 && !group?.introRequired && !group?.socialing?.experienceFlow),
    staleTime: Infinity,
  });
  const studyingCards = Boolean(active && (group?.introRequired || reviewRoom === active && group?.intro.length ||
    (!group?.socialing?.experienceFlow && unseen >= 0 && snoozed.isSuccess && !snoozed.data)));
  const closeIntro = () => {
    setReviewRoom(undefined);
    if (group?.introRequired && active) {
      router.push({ pathname: '/group/[id]', params: { id: active } });
      return;
    }
    queryClient.setQueryData(introKey, '1');
    void AsyncStorage.setItem(storageKey, '1').catch(() => undefined);
  };
  const invite = group?.state === 'PROPOSED' || group?.state === 'ACCEPTED';
  const closed = group?.engagement && ['EXPIRED', 'CLOSED'].includes(group.engagement.state) ? group.engagement : undefined;
  const matchingError = socialing.error ?? round.error;
  const matchingLoading = socialing.isLoading || round.isLoading;
  const currentRound = round.data?.unit === socialing.data?.id ? round.data : undefined;
  const currentFriend = hasOpenSocialing(socialing.data?.state)
    ? team.data?.friends.find((friend) => friend.id === socialing.data?.teamFriend)
    : team.data?.friends.length === 1 ? team.data.friends[0] : undefined;
  const idleHome = deriveSocialingHomeView({
    unit: socialing.data,
    round: currentRound,
    now,
    teamComplete: Boolean(team.data?.complete),
    friendInvitePending: Boolean(team.data?.invites.some((item) => item.state === 'PENDING'
      && Date.parse(item.expiresAt) > now)),
  });
  return <Screen pageWidth={720} location={region} back={manage} homeHeader={!manage}>
    {manage && <Heading title={section === 'activity' ? '그룹 활동' : '그룹 관리'} />}
    {status.isPending && <Skeleton count={2} />}
    <ErrorText error={status.error} retry={() => void status.refetch()} />
    {group && !active && <>
      {group.state === 'IDLE' && team.data?.enabled && !matchingError && !matchingLoading && <Card>
        <Heading title={idleHome.title} />
        {currentFriend && <T type="small">함께할 친구 · {currentFriend.name}</T>}
        <NavRow title={idleHome.action} href={team.data.complete ? '/socialing' : team.data.setupFinished ? '/settings?section=team' : '/onboarding'}
          icon="users" push />
      </Card>}
      {group.state === 'IDLE' && team.data?.enabled === false && !matchingError && !matchingLoading && <Card>
        <Heading title={closed ? '다음 친구 그룹을 찾아보세요' : '같이할 활동부터 골라보세요'} />
        {closed && <GroupEngagementNotice engagement={closed} />}
        {hasOpenSocialing(socialing.data?.state) ? <NavRow href="/socialing" title="내 소셜링 상태 확인" icon="clock" push />
          : <>
            <Button label="친구와 2:2 소셜링" icon="users"
              onPress={() => router.push({ pathname: '/socialing', params: { mode: 'friend' } })} />
            <NavRow href={{ pathname: '/socialing', params: { mode: 'solo' } }} title="혼자 참여하기" icon="compass" push />
            <NavRow href={{ pathname: '/socialing', params: { mode: 'known' } }} title="아는 사람과 새 활동하기" icon="calendar" push />
          </>}
      </Card>}
      {group.state === 'IDLE' && (team.isPending || matchingLoading) && <Skeleton count={1} />}
      {group.state === 'IDLE' && <ErrorText error={matchingError} retry={() => void (socialing.error ? socialing.refetch() : round.refetch())} />}
      {group.state === 'IDLE' && <ErrorText error={team.error} retry={() => void team.refetch()} />}
      {invite && group.offer ? (group.socialing?.review ? <TeamOffer key={group.offer} group={group} offer={group.offer}
        review={group.socialing.review} context={<SocialingContext details={group.socialing} />} /> : <Card>
        <Badge tone="success" icon="users">새 그룹 제안</Badge>
        <Heading title={group.state === 'ACCEPTED' ? '다른 그룹원의 응답을 기다려요' : '이 친구 그룹에 참여할까요?'}
          subtitle={group.expiresAt ? sessionTime(group.expiresAt) + '까지 응답 · ' + group.accepted + '/' + group.offered + '명 수락' : undefined} />
        {group.socialing && <SocialingContext details={group.socialing} />}
        <T>{group.v113 ? '네 명이 모두 수락하면 그룹이 열리고 소개를 확인할 수 있어요.'
          : '전원이 수락하거나 응답 마감까지 4명 이상이 수락하면 그룹이 열려요.'}</T>
        {group.replacements > 0 && <T>그룹 후보가 바뀌었어요. 기존 수락은 유지되며 여기서 철회할 수 있어요.</T>}
        {group.state === 'PROPOSED' && <Button label="그룹 참여 수락" busy={write.isPending}
          onPress={() => write.mutate({ action: 'accept', body: { id: group.offer } })} />}
        <Button label={group.state === 'ACCEPTED' ? '수락 철회' : '이번 제안 거절'} variant="ghost" disabled={write.isPending}
          onPress={() => write.mutate({ action: 'decline', body: { id: group.offer } })} />
      </Card>) : null}
      <ErrorText error={write.error} />
    </>}
    {active && group ? <>
      {studyingCards ? <>
        {group.engagement && <GroupEngagementNotice engagement={group.engagement} />}
        <IntroDeck key={active} group={group} room={active} initial={Math.max(0, unseen)} close={closeIntro} />
      </>
        : <>
          {group.socialing && <>
            {manage && !section && !member && <NavRow href={{ pathname: '/group/[id]', params: { id: active } }}
              title="그룹 대화 열기" icon="message-circle" push />}
          </>}
          {manage ? <GroupWorkspace key={active + ':' + (member ?? '') + ':' + (section ?? '')} group={group} room={active} initialMember={member} section={section}
            leaving={leaveGroup.isPending} leaveError={leaveGroup.error}
            onLeave={(rematch) => leaveGroup.mutate({ action: 'leave_group', body: { groupId: active } },
              { onSuccess: () => { if (rematch) router.push('/socialing'); } })} />
            : <GroupOverview group={group} room={active} self={self} />}
          {manage && !section && !member && group.intro.length > 0 && <Button label={unseen >= 0 ? '멤버 소개 이어보기' : '멤버 소개 다시보기'}
            variant="ghost" onPress={() => setReviewRoom(active)} />}
        </>}
      {group.introRequired && <IntroSafety group={group} room={active} />}
    </> : null}
    {!manage && <NavRow href="/activities" title="공개 활동 둘러보기" icon="compass" />}
  </Screen>;
}

function SocialingContext({ details }: { details: NonNullable<FriendGroup['socialing']> }) {
  return <Card>
    <T type="h3">{details.activity} · {formats[details.composition]}</T>
    <T>서울 {details.district} · 최소 {details.minutes}분 · 1인 최대 {money(details.budget)}</T>
    {details.windows.map(({ start, end }) => <T key={start} type="small">{seoulTime(start)}–{seoulTime(end, false)}</T>)}
    <T type="small">함께 가능한 시간이에요. 장소와 비용을 확인하고 각자 동의하면 확정돼요.</T>
  </Card>;
}

function GroupOverview({ group, room, self }: {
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
    appointments: scheduled.map(({ item, at }) => {
      const receipt = receipts.get(item.id);
      return {
        id: item.id, confirmed: item.confirmed,
        live: (item.confirmed || item.commitmentStarted) && at + (item.confirmed ? item.minutes * 60_000 : 0) >= now
          && (!receipt || ['CONSENT_PENDING', 'PROPOSED', 'CONFIRMED'].includes(receipt.status)),
        canCheckIn: receipt?.canCheckIn,
        canDeposit: receipt?.canDeposit,
        settlement: receipt?.review === 'OPEN' || receipt?.canDispute || receipt?.deposit === 'UNDER_REVIEW' || Boolean(receipt && !receipt.attendance && receipt.status === 'CONFIRMED')
          || Boolean(receipt?.deposit && ['CANCEL_PENDING', 'REFUND_PENDING', 'REFUND_PROCESSING'].includes(receipt.deposit)),
      };
    }),
    deadline: group.engagement?.deadlineNotice, coordinating: Boolean(poll) || coordinatingFollowup, firstConversation: stage === 'first',
  });
  const planStatus = planActionStatus(planMatch, action.kind, planning);
  const pendingAction = schedule.isPending || awaiting || planStatus?.isPending;
  const actionError = schedule.error ?? failed?.error ?? planStatus?.error;
  const retryAction = () => void (schedule.error ? schedule.refetch() : failed ? failed.refetch() : planning.refetch());
  const next = groupHomeLink(action, { chat, plan, extension });
  const activity = 'id' in action ? scheduled.find(({ item }) => item.id === action.id) : undefined;
  return <>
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
    {pendingAction && <Skeleton count={1} />}
    <ErrorText error={actionError} retry={retryAction} />
    {!pendingAction && !actionError && <Card>
      <Heading title={next.title} subtitle={activity ? activity.item.title + ' · ' + sessionTime(activity.start) : poll?.title} />
      <Button label={next.label} icon={action.kind === 'chat' ? 'message-circle' : 'calendar'} onPress={() => router.push(next.href)} />
    </Card>}
  </>;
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
