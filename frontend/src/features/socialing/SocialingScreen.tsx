import { useLocalSearchParams } from 'expo-router';
import { useState } from 'react';
import { Platform, Share } from 'react-native';
import { Button, Busy, Card, Choice, Empty, ErrorText, Field, Heading, NavRow, Row, Screen, T } from '@/components/ui';
import { useApp, useData } from '@/lib/api';
import { useTeamOnboarding } from '@/features/social-profile/api';
import type { Self } from '@/lib/types';
import { pilotOrigin } from '@/lib/config';
import { AssignedGroup } from './AssignedGroup';
import { ActivityConditions, MatchForm } from './MatchForm';
import { hasOpenSocialing, useSocialingDistricts, useSocialingPeers, useSocialingRound, useSocialingStatus, useSocialingWrite } from './api';
import { PartnerChat } from './PartnerChat';
import { RoundReview } from './RoundReview';
import { SavedMatchConditions } from './SavedMatchConditions';
import { activities, seoulTime, type Conditions, type SocialingRound, type SocialingUnit } from './contract';

type Mode = 'friend' | 'solo' | 'known';

const statusCopy: Record<SocialingUnit['state'], string> = {
  PENDING: '파트너의 응답을 기다려요',
  ACCEPTED: '파트너와 조건을 확인해 주세요',
  WAITING: '조건이 맞는 친구를 찾고 있어요',
  MATCHED: '매칭 결과를 확인해 주세요',
  DECLINED: '파트너가 이번 초대를 거절했어요',
  CANCELLED: '이번 소셜링이 종료됐어요',
  EXPIRED: '초대 또는 대기 기간이 끝났어요',
};

export function SocialingScreen() {
  const uid = useApp((state) => state.uid);
  return <SocialingContent key={uid} />;
}

function SocialingContent() {
  const { mode } = useLocalSearchParams<{ mode?: Mode }>();
  const self = useData('self').data;
  const uid = useApp((state) => state.uid);
  const status = useSocialingStatus(Boolean(self?.active));
  const team = useTeamOnboarding(self?.active ? uid : null);
  const round = useSocialingRound(Boolean(status.data?.v15), status.data?.state);
  const districts = useSocialingDistricts(Boolean(self?.active));
  const [startOver, setStartOver] = useState(false);
  const [invite, setInvite] = useState<{ id: string; token: string }>();
  const unit = status.data;
  const showStatus = unit && (!startOver || hasOpenSocialing(unit.state));
  const requests = showStatus ? [status] : [status, districts, team];
  if (!self || requests.some((query) => query.isPending)) return <Screen back><Busy /></Screen>;
  const failed = requests.find((query) => query.error);
  if (failed && !showStatus) return <Screen back><ErrorText error={failed.error} retry={() => void failed.refetch()} /></Screen>;
  const availableDistricts = districts.data ?? [];
  const currentRound = round.data?.unit === unit?.id ? round.data : undefined;
  const currentFriend = team.data?.friends.find((friend) => friend.id === unit?.teamFriend);
  return <Screen pageWidth={565} back>
    {showStatus ? <>
      <ErrorText error={status.error} retry={() => void status.refetch()} />
      {currentFriend && unit.state !== 'MATCHED' && <T type="small">함께할 친구 · {currentFriend.name}</T>}
      <PartnerStatus key={unit.id} unit={unit} round={currentRound} now={Date.parse(self.now)} districts={availableDistricts} token={invite?.id === unit.id ? invite.token : undefined}
        saveInvite={setInvite} roundFallback={round.error ? <ErrorText error={round.error} retry={() => void round.refetch()} /> : <Busy />}
        needsLocation={self.hasMatchingLocation === false}
        startOver={() => { setStartOver(true); setInvite(undefined); }} />
    </> : <NewSocialing mode={mode} self={self} team={team.data} districts={availableDistricts} saveInvite={setInvite} />}
  </Screen>;
}

function NewSocialing({ mode, self, team, districts, saveInvite }: {
  mode?: Mode; self: Self;
  team: ReturnType<typeof useTeamOnboarding>['data']; districts: Conditions['district'][]; saveInvite: SaveInvite;
}) {
  if (self.hasMatchingLocation === false) return <MatchingLocation />;
  if (team?.enabled && !team.complete) return <Card>
    <Heading title="친구와 함께 팀을 만들어요" subtitle="서로 인증을 마친 뒤 함께할 활동과 일정을 고를 수 있어요." />
    <NavRow title="친구 초대와 연결 확인" href={team.setupFinished ? '/settings?section=team' : '/onboarding'} icon="users" push />
  </Card>;
  return districts.length ? <StartSocialing initial={mode} v15={team?.enabled} friends={team?.friends}
    now={Date.parse(self.now)} region={self.region} districts={districts} saveInvite={saveInvite} />
    : <Empty title="소셜링 장소를 준비하고 있어요"><T>다른 동네 활동은 홈에서 볼 수 있어요.</T></Empty>;
}

function MatchingLocation() {
  return <Card>
    <Heading title="매칭 전에 현재 위치를 확인해 주세요"
      subtitle="활동지역만 저장되어 있어요. 가까운 팀을 찾으려면 현재 위치를 확인하고 저장해 주세요." />
    <NavRow title="활동지역 설정" href="/activity-region" icon="map-pin" push />
  </Card>;
}

type Friend = { id: string; name: string };

type SaveInvite = (value: { id: string; token: string }) => void;

function StartSocialing({ initial, now, region, districts, saveInvite, v15, friends }: {
  initial?: Mode; v15?: boolean; friends?: Friend[]; now: number; region?: string | null; districts: Conditions['district'][]; saveInvite: SaveInvite;
}) {
  const [mode, setMode] = useState<Mode>(initial === 'solo' || initial === 'known' ? initial : 'friend');
  const [peer, setPeer] = useState(friends?.length === 1 ? friends[0].id : '');
  const [description, setDescription] = useState('');
  const [conditions, setConditions] = useState<Conditions>({
    activity: 'boardgame', purpose: 'friend', district: districts.find((district) => region?.includes(district)) ?? districts[0],
  });
  const peers = useSocialingPeers(!v15 && mode === 'known');
  const write = useSocialingWrite();
  if (v15) return <>
    <Heading title="친구와 시작하는 팀 소셜링" subtitle="각자 희망 활동과 가능한 일정을 고르면 팀으로 신청돼요." />
    <Card>
      <T type="h3">함께 갈 친구</T>
      <Row style={{ flexWrap: 'wrap' }}>
        {friends?.map(({ id, name }) => <Choice key={id} label={name} active={id === peer} onPress={() => setPeer(id)} />)}
      </Row>
      <Field label="팀 소개 (선택)" value={description} onChangeText={setDescription} maxLength={180} />
    </Card>
    <ActivityConditions value={conditions} change={setConditions} districts={districts} />
    <Button label="우리 팀 조건 시작" busy={write.isPending} disabled={!peer}
      onPress={() => write.mutate({ action: 'start_team', body: { ...conditions, peer, description } })} />
    <ErrorText error={write.error} />
  </>;
  // The response is kept by the screen that manages the draft, even after status changes.
  function invite() {
    write.mutate({ action: mode === 'known' ? 'invite_peer' : 'invite',
      body: { ...conditions, ...(mode === 'known' ? { peer } : {}) } }, {
      onSuccess: (result) => {
        if (result.token) saveInvite({ id: result.id, token: result.token });
      },
    });
  }
  return <>
    <Heading title="어떤 방식으로 만날까요?" subtitle="함께할 활동을 골라요. 매칭과 첫 대화는 무료예요." />
    <Row style={{ flexWrap: 'wrap' }}>
      <Choice label="친구와 2:2" active={mode === 'friend'} onPress={() => setMode('friend')} />
      <Choice label="혼자 참여" active={mode === 'solo'} onPress={() => setMode('solo')} />
      <Choice label="아는 사람 초대" active={mode === 'known'} onPress={() => setMode('known')} />
    </Row>
    <ActivityConditions value={conditions} change={setConditions} districts={districts} />
    {mode === 'known' && <Card>
      <T type="h3">함께 갈 사람</T>
      {peers.isPending ? <Busy /> : peers.data?.length ? <Row style={{ flexWrap: 'wrap' }}>
        {peers.data.map(({ id, name }) => <Choice key={id} label={name} active={id === peer} onPress={() => setPeer(id)} />)}
      </Row> : <Empty title="지금 초대할 수 있는 친구가 없어요"><T>친구와 2:2에서 링크를 보낼 수 있어요.</T></Empty>}
      <ErrorText error={peers.error} retry={() => void peers.refetch()} />
    </Card>}
    {mode === 'solo' ? <MatchForm key={conditions.activity} paired={false} now={now} busy={write.isPending} label="매칭 신청"
      submit={(consent) => write.mutate({ action: 'solo', body: { ...conditions, ...consent, version: 1 } })} />
      : <Button label={mode === 'known' ? '파트너 요청 보내기' : '초대 링크 만들기'}
        busy={write.isPending} disabled={mode === 'known' && !peer} onPress={invite} />}
    <ErrorText error={write.error} />
  </>;
}

function PartnerStatus({ unit, now, districts, startOver, saveInvite, token, round, roundFallback, needsLocation }: {
  unit: SocialingUnit; now: number; districts: Conditions['district'][]; startOver: () => void; saveInvite: SaveInvite;
  token?: string; round?: SocialingRound; roundFallback: React.ReactNode; needsLocation: boolean;
}) {
  const [editing, setEditing] = useState(false);
  const [conditions, setConditions] = useState<Conditions>(unit);
  const [shared, setShared] = useState(false);
  const [showLink, setShowLink] = useState(false);
  const write = useSocialingWrite();
  const origin = Platform.OS === 'web' ? pilotOrigin ?? globalThis.location?.origin : pilotOrigin;
  const link = token && origin ? new URL('/socialing-invite/' + token, origin).href : undefined;
  const update = (action: 'accept_peer' | 'decline' | 'cancel' | 'revise') => write.mutate({
    action, body: action === 'revise' ? { ...conditions, id: unit.id, version: unit.version } : { id: unit.id },
  }, { onSuccess: () => {
    setEditing(false);
  } });
  async function share() {
    if (!link) return;
    const message = activities[unit.activity] + ' 같이 할 팀을 찾아볼래요?';
    try {
      if (Platform.OS !== 'web') await Share.share({ message: message + '\n' + link });
      else if (globalThis.navigator?.share) await globalThis.navigator.share({ title: message, url: link });
      else if (globalThis.navigator?.clipboard) await globalThis.navigator.clipboard.writeText(link);
      else { setShowLink(true); return; }
      setShared(true);
    } catch { setShowLink(true); }
  }
  if (unit.v15 && unit.state === 'MATCHED') return round
    ? <AssignedGroup assignment={round.assignment} />
    : roundFallback;
  const unavailable = (needsLocation || unit.teamCanMatch === false) && ['ACCEPTED', 'WAITING'].includes(unit.state);
  const showRoundHeading = unit.v15 && (unit.state === 'WAITING' && Boolean(round?.outcome || round?.candidates.length)
    || unit.state === 'EXPIRED' && round?.outcome === 'NO_RESPONSE');
  return <>
    {(unavailable || !showRoundHeading) && <Heading title={unavailable && unit.state === 'WAITING' ? '팀 신청 대기 중 · 조건 확인 필요'
        : unit.state === 'WAITING' && unit.rematching ? '새 상대 팀을 찾고 있어요' : statusCopy[unit.state]}
      subtitle={activities[unit.activity] + ' · 서울 ' + unit.district} />}
    {!unit.v15 && unit.paired && ['ACCEPTED', 'WAITING', 'MATCHED'].includes(unit.state) && <PartnerChat unit={unit.id} />}
    {unit.state === 'PENDING' && <Card>
      {unit.owner ? <>
        {link ? <Button label="초대 링크 공유" onPress={() => void share()} /> : <T>친구가 초대에 응답하면 알려드려요.</T>}
        {!link && unit.linkInvite && Boolean(origin) && <Button label="새 링크 만들기" variant="secondary" busy={write.isPending}
          onPress={() => write.mutate({ action: 'rotate_link', body: { id: unit.id } }, { onSuccess: (result) => {
            if (result.token) saveInvite({ id: result.id, token: result.token });
          } })} />}
        {shared && <T accessibilityLiveRegion="polite">초대 링크를 공유할 수 있어요.</T>}
        {showLink && link ? <T selectable>{link}</T> : null}
      </> : <>
        <Button label="파트너 요청 수락" busy={write.isPending} onPress={() => update('accept_peer')} />
        <Button label="이번 초대 거절" variant="ghost" disabled={write.isPending} onPress={() => update('decline')} />
      </>}
      <T type="small">{seoulTime(unit.expiresAt)}까지 응답할 수 있어요.</T>
    </Card>}
    {needsLocation && hasOpenSocialing(unit.state) && <MatchingLocation />}
    {unavailable && !needsLocation && <Card>
      <Heading title="현재 팀 조건으로 매칭할 수 없어요"
        subtitle="두 사람의 활동지역, 가입 인증과 다른 매칭 신청 상태를 확인해 주세요." />
      <NavRow title="내 활동지역 확인" href="/activity-region" icon="map-pin" push />
      <NavRow title="내 프로필 확인" href="/profile-edit" icon="user" push />
    </Card>}
    {unit.state === 'ACCEPTED' && !editing && !unavailable && <>
      {unit.confirmed && <T>{unit.peerConfirmed
        ? '현재 선택에 공통 시간 또는 그룹 구성이 없어요. 조건을 다시 확인해 주세요.'
        : '파트너가 조건을 확인하면 매칭을 시작해요.'}</T>}
      {unit.confirmed && <T type="small">아래는 저장한 내 조건이에요. 수정한 사항은 다시 저장해야 적용돼요.</T>}
      <MatchForm key={unit.version + ':' + JSON.stringify(unit.myConditions)} initial={unit.myConditions}
        teamActivity={unit.v15 ? unit.activity : undefined} paired v15={unit.v15} now={now} busy={write.isPending}
        label={unit.confirmed ? '수정한 내 조건 저장' : '내 일정과 조건에 동의'}
        submit={(consent) => write.mutate({ action: 'confirm', body: { ...consent, id: unit.id, version: unit.version } })} />
    </>}
    {unit.v15 && unit.state === 'WAITING' && !unavailable && <>
      {!showRoundHeading && round?.activities.length ? <T>공통 희망 활동 · {round.activities.join(', ')}</T> : null}
      {round ? <RoundReview key={round.round ?? unit.id} data={round} now={now} /> : roundFallback}
    </>}
    {unit.myConditions && (unit.state === 'WAITING' || unavailable) && <SavedMatchConditions conditions={unit.myConditions} />}
    {unit.v15 && unit.state === 'EXPIRED' && round?.outcome === 'NO_RESPONSE' &&
      <RoundReview key={round.round ?? unit.id} data={round} now={now} />}
    {!unit.v15 && unit.state === 'WAITING' && <T>그룹이 준비되면 수락 여부를 확인할 수 있어요.</T>}
    {unit.v15 && ['ACCEPTED', 'WAITING'].includes(unit.state) && <PartnerChat unit={unit.id} />}
    {unit.paired && ['ACCEPTED', 'WAITING'].includes(unit.state) && !editing && districts.length > 0 && !round?.candidates.length &&
      round?.outcome !== 'REVIEW_REQUIRED' &&
      <Button label="함께할 활동 조건 변경" variant="secondary" onPress={() => { setConditions(unit); setEditing(true); }} />}
    {editing && <>
      <ActivityConditions value={conditions} change={setConditions} districts={districts} />
      <Button label="새 조건을 함께 확인" busy={write.isPending} disabled={!districts.includes(conditions.district)} onPress={() => update('revise')} />
      <Button label="돌아가기" variant="ghost" onPress={() => setEditing(false)} />
    </>}
    {hasOpenSocialing(unit.state) && (unit.state !== 'PENDING' || unit.owner) &&
      <Button label={unit.state === 'PENDING' ? '초대 철회' : unit.v15 ? '이번 참여 종료' : '소셜링 취소'} variant="ghost"
        disabled={write.isPending} onPress={() => update('cancel')} />}
    {unit.state === 'MATCHED' && <NavRow title="내 그룹에서 결과 보기" href="/my-group" icon="users" push />}
    {!hasOpenSocialing(unit.state) && <Button label="새 소셜링 시작" variant="secondary" onPress={startOver} />}
    <NavRow title="홈으로" href="/" icon="home" />
    <ErrorText error={write.error} />
  </>;
}
