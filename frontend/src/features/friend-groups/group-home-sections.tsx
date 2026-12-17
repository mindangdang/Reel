import AsyncStorage from '@react-native-async-storage/async-storage';
import { useQuery } from '@tanstack/react-query';
import { router } from 'expo-router';
import { useState } from 'react';
import { Badge, Button, Card, ErrorText, Heading, NavRow, Skeleton, T } from '@/components/ui';
import { money, sessionTime } from '@/features/experience-programs/contract';
import { useTeamOnboarding } from '@/features/social-profile/api';
import { hasOpenSocialing, useSocialingRound, useSocialingStatus } from '@/features/socialing/api';
import { formats, seoulTime } from '@/features/socialing/contract';
import { queryClient, useCommand, useData } from '@/lib/api';
import { useFriendGroup, useFriendGroupWrite, type FriendGroup } from './api';
import { GroupEngagementNotice } from './GroupEngagementNotice';
import { GroupWorkspace } from './GroupWorkspace';
import { TeamOffer } from './TeamOffer';
import { deriveSocialingHomeView } from './home-state';
import { IntroDeck } from './IntroDeck';
import { IntroSafety } from './IntroSafety';
import { GroupOverview } from './group-overview';

export function useGroupHomeData() {
  const self = useData('self').data;
  const status = useFriendGroup();
  const socialing = useSocialingStatus(Boolean(self?.active) && status.data?.state === 'IDLE');
  const team = useTeamOnboarding(self?.active && status.data?.state === 'IDLE' ? self.id : null);
  const round = useSocialingRound(status.data?.state === 'IDLE' && Boolean(socialing.data?.v15), socialing.data?.state);
  const group = status.error ? undefined : status.data;
  const [loadedAt] = useState(Date.now);
  const now = self?.now ? Date.parse(self.now) : loadedAt;
  const write = useFriendGroupWrite();
  const leaveGroup = useCommand();
  const active = group?.state === 'ACTIVE' && group.room;
  const invite = group?.state === 'PROPOSED' || group?.state === 'ACCEPTED';
  const closed = group?.engagement && ['EXPIRED', 'CLOSED'].includes(group.engagement.state)
    ? group.engagement : undefined;
  const matching = deriveMatching({ socialing, round, team, now });
  return { self, status, socialing, team, round, group, active, invite, closed, matching, write, leaveGroup };
}

export function useIntroCards({ group, selfId, active, reviewRoom, clearReview }: {
  group: FriendGroup | undefined; selfId?: string; active: string | false | null | undefined;
  reviewRoom?: string; clearReview: () => void;
}) {
  const unseen = group?.intro.findIndex((member) => !member.seen) ?? -1;
  const storageKey = 'friend-intro:' + (selfId ?? '') + ':' + (active || '');
  const introKey = [selfId, 'friend-intro', active];
  const snoozed = useQuery({
    queryKey: introKey, queryFn: () => AsyncStorage.getItem(storageKey).catch(() => null),
    enabled: Boolean(selfId && active && unseen >= 0 && !group?.introRequired && !group?.socialing?.experienceFlow),
    staleTime: Infinity,
  });
  const studyingCards = Boolean(active && (group?.introRequired || reviewRoom === active && group?.intro.length ||
    (!group?.socialing?.experienceFlow && unseen >= 0 && snoozed.isSuccess && !snoozed.data)));
  const closeIntro = () => {
    clearReview();
    if (group?.introRequired && active) {
      router.push({ pathname: '/group/[id]', params: { id: active } });
      return;
    }
    queryClient.setQueryData(introKey, '1');
    void AsyncStorage.setItem(storageKey, '1').catch(() => undefined);
  };
  return { unseen, studyingCards, closeIntro };
}

function deriveMatching({ socialing, round, team, now }: {
  socialing: ReturnType<typeof useSocialingStatus>; round: ReturnType<typeof useSocialingRound>;
  team: ReturnType<typeof useTeamOnboarding>; now: number;
}) {
  const error = socialing.error ?? round.error;
  const loading = socialing.isLoading || round.isLoading;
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
  return { error, loading, currentFriend, idleHome };
}

export function IdleHome({ group, team, matching, closed, socialingState, retryMatching }: {
  group: FriendGroup; team: ReturnType<typeof useTeamOnboarding>;
  matching: ReturnType<typeof deriveMatching>; closed: FriendGroup['engagement'] | undefined;
  socialingState: Parameters<typeof hasOpenSocialing>[0]; retryMatching: () => void;
}) {
  const { error: matchingError, loading: matchingLoading, currentFriend, idleHome } = matching;
  if (group.state !== 'IDLE') return null;
  return <>
    {team.data?.enabled && !matchingError && !matchingLoading && <Card>
      <Heading title={idleHome.title} />
      {currentFriend && <T type="small">함께할 친구 · {currentFriend.name}</T>}
      <NavRow title={idleHome.action} href={team.data.complete ? '/socialing' : team.data.setupFinished ? '/settings?section=team' : '/onboarding'}
        icon="users" push />
    </Card>}
    {team.data?.enabled === false && !matchingError && !matchingLoading &&
      <IdleStartCard closed={closed} socialingState={socialingState} />}
    {(team.isPending || matchingLoading) && <Skeleton count={1} />}
    <ErrorText error={matchingError} retry={retryMatching} />
    <ErrorText error={team.error} retry={() => void team.refetch()} />
  </>;
}

function IdleStartCard({ closed, socialingState }: {
  closed: FriendGroup['engagement'] | undefined;
  socialingState: Parameters<typeof hasOpenSocialing>[0];
}) {
  return <Card>
    <Heading title={closed ? '다음 친구 그룹을 찾아보세요' : '같이할 활동부터 골라보세요'} />
    {closed && <GroupEngagementNotice engagement={closed} />}
    {hasOpenSocialing(socialingState) ? <NavRow href="/socialing" title="내 소셜링 상태 확인" icon="clock" push />
      : <>
        <Button label="친구와 2:2 소셜링" icon="users"
          onPress={() => router.push({ pathname: '/socialing', params: { mode: 'friend' } })} />
        <NavRow href={{ pathname: '/socialing', params: { mode: 'solo' } }} title="혼자 참여하기" icon="compass" push />
        <NavRow href={{ pathname: '/socialing', params: { mode: 'known' } }} title="아는 사람과 새 활동하기" icon="calendar" push />
      </>}
  </Card>;
}

export function InviteOffer({ group, write }: { group: FriendGroup; write: ReturnType<typeof useFriendGroupWrite> }) {
  if (!group.offer) return null;
  return <>
    {group.socialing?.review ? <TeamOffer key={group.offer} group={group} offer={group.offer}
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
    </Card>}
  </>;
}

export function ActiveGroup({ group, room: active, manage, member, section, self, studyingCards, unseen, closeIntro, leaveGroup, reviewRoom }: {
  group: FriendGroup; room: string; manage: boolean; member?: string; section?: string;
  self: ReturnType<typeof useData<'self'>>['data']; studyingCards: boolean; unseen: number;
  closeIntro: () => void; leaveGroup: ReturnType<typeof useCommand>; reviewRoom: () => void;
}) {
  const showManageTools = manage && !section && !member;
  return <>
      {studyingCards ? <>
        {group.engagement && <GroupEngagementNotice engagement={group.engagement} />}
        <IntroDeck key={active} group={group} room={active} initial={Math.max(0, unseen)} close={closeIntro} />
      </>
        : <>
          {group.socialing && <>
            {showManageTools && <NavRow href={{ pathname: '/group/[id]', params: { id: active } }}
              title="그룹 대화 열기" icon="message-circle" push />}
          </>}
          {manage ? <GroupWorkspace key={active + ':' + (member ?? '') + ':' + (section ?? '')} group={group} room={active} initialMember={member} section={section}
            leaving={leaveGroup.isPending} leaveError={leaveGroup.error}
            onLeave={(rematch) => leaveGroup.mutate({ action: 'leave_group', body: { groupId: active } },
              { onSuccess: () => { if (rematch) router.push('/socialing'); } })} />
            : <GroupOverview group={group} room={active} self={self} />}
          {showManageTools && group.intro.length > 0 && <Button label={unseen >= 0 ? '멤버 소개 이어보기' : '멤버 소개 다시보기'}
            variant="ghost" onPress={reviewRoom} />}
        </>}
      {group.introRequired && <IntroSafety group={group} room={active} />}
  </>;
}

function SocialingContext({ details }: { details: NonNullable<FriendGroup['socialing']> }) {
  return <Card>
    <T type="h3">{details.activity} · {formats[details.composition]}</T>
    <T>서울 {details.district} · 최소 {details.minutes}분 · 1인 최대 {money(details.budget)}</T>
    {details.windows.map(({ start, end }) => <T key={start} type="small">{seoulTime(start)}–{seoulTime(end, false)}</T>)}
    <T type="small">함께 가능한 시간이에요. 장소와 비용을 확인하고 각자 동의하면 확정돼요.</T>
  </Card>;
}

