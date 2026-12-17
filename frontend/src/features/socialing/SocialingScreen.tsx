import { useLocalSearchParams } from 'expo-router';
import { useState } from 'react';
import { Button, Busy, Card, Choice, Empty, ErrorText, Field, Heading, NavRow, Row, Screen, T } from '@/components/ui';
import { useApp, useData } from '@/lib/api';
import { useTeamOnboarding } from '@/features/social-profile/api';
import type { Self } from '@/lib/types';
import { ActivityConditions, MatchForm } from './MatchForm';
import { hasOpenSocialing, useSocialingDistricts, useSocialingPeers, useSocialingRound, useSocialingStatus, useSocialingWrite } from './api';
import type { Conditions } from './contract';
import { MatchingLocation, PartnerStatus, type SaveInvite } from './PartnerStatus';

type Mode = 'friend' | 'solo' | 'known';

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

type Friend = { id: string; name: string };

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

