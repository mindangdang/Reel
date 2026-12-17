import { useState } from 'react';
import { ErrorText, Heading, NavRow, Screen, Skeleton } from '@/components/ui';
import { useApp } from '@/lib/api';
import { ActiveGroup, IdleHome, InviteOffer, useGroupHomeData, useIntroCards } from './group-home-sections';

export default function FriendGroupHome({ manage = false, member, section }: { manage?: boolean; member?: string; section?: string }) {
  const uid = useApp((state) => state.uid);
  return <GroupScreen key={uid} manage={manage} member={member} section={section} />;
}

function GroupScreen({ manage, member, section }: { manage: boolean; member?: string; section?: string }) {
  const { self, status, socialing, team, round, group, active, invite, closed, matching, write, leaveGroup } =
    useGroupHomeData();
  const [reviewRoom, setReviewRoom] = useState<string>();
  const { unseen, studyingCards, closeIntro } = useIntroCards({ group, selfId: self?.id, active,
    reviewRoom, clearReview: () => setReviewRoom(undefined) });
  return <Screen pageWidth={720} location={self?.region} back={manage} homeHeader={!manage}>
    {manage && <Heading title={section === 'activity' ? '그룹 활동' : '그룹 관리'} />}
    {status.isPending && <Skeleton count={2} />}
    <ErrorText error={status.error} retry={() => void status.refetch()} />
    {group && !active && <>
      <IdleHome group={group} team={team} matching={matching} closed={closed}
        socialingState={socialing.data?.state}
        retryMatching={() => void (socialing.error ? socialing.refetch() : round.refetch())} />
      {invite && group.offer ? <InviteOffer group={group} write={write} /> : null}
      <ErrorText error={write.error} />
    </>}
    {active && group ? <ActiveGroup group={group} room={active} manage={manage} member={member}
      section={section} self={self} studyingCards={studyingCards} unseen={unseen} closeIntro={closeIntro}
      leaveGroup={leaveGroup} reviewRoom={() => setReviewRoom(active)} /> : null}
    {!manage && <NavRow href="/activities" title="공개 활동 둘러보기" icon="compass" />}
  </Screen>;
}
