import { useState, type ReactNode } from 'react';
import { Platform, Share } from 'react-native';
import { Button, Card, ErrorText, Heading, NavRow, T } from '@/components/ui';
import { pilotOrigin } from '@/lib/config';
import { AssignedGroup } from './AssignedGroup';
import { ActivityConditions, MatchForm } from './MatchForm';
import { hasOpenSocialing, useSocialingWrite } from './api';
import { PartnerChat } from './PartnerChat';
import { RoundReview } from './RoundReview';
import { SavedMatchConditions } from './SavedMatchConditions';
import { activities, seoulTime, type Conditions, type SocialingRound, type SocialingUnit } from './contract';

export type SaveInvite = (value: { id: string; token: string }) => void;

const statusCopy: Record<SocialingUnit['state'], string> = {
  PENDING: '파트너의 응답을 기다려요',
  ACCEPTED: '파트너와 조건을 확인해 주세요',
  WAITING: '조건이 맞는 친구를 찾고 있어요',
  MATCHED: '매칭 결과를 확인해 주세요',
  DECLINED: '파트너가 이번 초대를 거절했어요',
  CANCELLED: '이번 소셜링이 종료됐어요',
  EXPIRED: '초대 또는 대기 기간이 끝났어요',
};

export function MatchingLocation() {
  return <Card>
    <Heading title="매칭 전에 현재 위치를 확인해 주세요"
      subtitle="활동지역만 저장되어 있어요. 가까운 팀을 찾으려면 현재 위치를 확인하고 저장해 주세요." />
    <NavRow title="활동지역 설정" href="/activity-region" icon="map-pin" push />
  </Card>;
}
export function PartnerStatus({ unit, now, districts, startOver, saveInvite, token, round, roundFallback, needsLocation }: {
  unit: SocialingUnit; now: number; districts: Conditions['district'][]; startOver: () => void; saveInvite: SaveInvite;
  token?: string; round?: SocialingRound; roundFallback: ReactNode; needsLocation: boolean;
}) {
  const { editing, setEditing, conditions, setConditions, write, origin, link, shared, showLink, share, update } =
    usePartnerStatusState(unit, token);
  if (unit.v15 && unit.state === 'MATCHED') return round
    ? <AssignedGroup assignment={round.assignment} />
    : roundFallback;
  const { unavailable, showRoundHeading } = partnerState(unit, needsLocation, round);
  const heading = partnerHeading(unit, unavailable, showRoundHeading);
  return <>
    {heading && <Heading title={heading} subtitle={activities[unit.activity] + ' · 서울 ' + unit.district} />}
    {!unit.v15 && unit.paired && ['ACCEPTED', 'WAITING', 'MATCHED'].includes(unit.state) && <PartnerChat unit={unit.id} />}
    {unit.state === 'PENDING' && <PendingCard unit={unit} link={link} hasOrigin={Boolean(origin)}
      shared={shared} showLink={showLink} share={share} write={write} saveInvite={saveInvite} update={update} />}
    {needsLocation && hasOpenSocialing(unit.state) && <MatchingLocation />}
    {unavailable && !needsLocation && <UnavailableCard />}
    {unit.state === 'ACCEPTED' && !editing && !unavailable &&
      <AcceptedSection unit={unit} now={now} write={write} />}
    <WaitingSections unit={unit} round={round} roundFallback={roundFallback} now={now}
      unavailable={unavailable} showRoundHeading={showRoundHeading} />
    {unit.v15 && ['ACCEPTED', 'WAITING'].includes(unit.state) && <PartnerChat unit={unit.id} />}
    <EditConditions unit={unit} round={round} districts={districts} editing={editing}
      conditions={conditions} setConditions={setConditions} busy={write.isPending}
      onEdit={() => { setConditions(unit); setEditing(true); }}
      onRevise={() => update('revise')} onBack={() => setEditing(false)} />
    <PartnerActions unit={unit} busy={write.isPending} error={write.error}
      onCancel={() => update('cancel')} startOver={startOver} />
  </>;
}

function usePartnerStatusState(unit: SocialingUnit, token?: string) {
  const [editing, setEditing] = useState(false);
  const [conditions, setConditions] = useState<Conditions>(unit);
  const write = useSocialingWrite();
  const origin = Platform.OS === 'web' ? pilotOrigin ?? globalThis.location?.origin : pilotOrigin;
  const link = token && origin ? new URL('/socialing-invite/' + token, origin).href : undefined;
  const { shared, showLink, share } = useInviteShare(unit, link);
  const update = (action: 'accept_peer' | 'decline' | 'cancel' | 'revise') => write.mutate({
    action, body: action === 'revise' ? { ...conditions, id: unit.id, version: unit.version } : { id: unit.id },
  }, { onSuccess: () => {
    setEditing(false);
  } });
  return { editing, setEditing, conditions, setConditions, write, origin, link, shared, showLink, share, update };
}

function partnerState(unit: SocialingUnit, needsLocation: boolean, round?: SocialingRound) {
  const unavailable = (needsLocation || unit.teamCanMatch === false)
    && ['ACCEPTED', 'WAITING'].includes(unit.state);
  const showRoundHeading = unit.v15 && (unit.state === 'WAITING' && Boolean(round?.outcome || round?.candidates.length)
    || unit.state === 'EXPIRED' && round?.outcome === 'NO_RESPONSE');
  return { unavailable, showRoundHeading };
}

function PartnerActions({ unit, busy, error, onCancel, startOver }: {
  unit: SocialingUnit; busy: boolean; error: unknown; onCancel: () => void; startOver: () => void;
}) {
  const open = hasOpenSocialing(unit.state);
  const cancelLabel = unit.state === 'PENDING' ? '초대 철회' : unit.v15 ? '이번 참여 종료' : '소셜링 취소';
  return <>
    {open && (unit.state !== 'PENDING' || unit.owner) &&
      <Button label={cancelLabel} variant="ghost" disabled={busy} onPress={onCancel} />}
    {unit.state === 'MATCHED' && <NavRow title="내 그룹에서 결과 보기" href="/my-group" icon="users" push />}
    {!open && <Button label="새 소셜링 시작" variant="secondary" onPress={startOver} />}
    <NavRow title="홈으로" href="/" icon="home" />
    <ErrorText error={error} />
  </>;
}

type SocialingWrite = ReturnType<typeof useSocialingWrite>;
type PartnerUpdate = (action: 'accept_peer' | 'decline' | 'cancel' | 'revise') => void;

function partnerHeading(unit: SocialingUnit, unavailable: boolean, showRoundHeading: boolean) {
  if (!unavailable && showRoundHeading) return undefined;
  if (unavailable && unit.state === 'WAITING') return '팀 신청 대기 중 · 조건 확인 필요';
  if (unit.state === 'WAITING' && unit.rematching) return '새 상대 팀을 찾고 있어요';
  return statusCopy[unit.state];
}

function useInviteShare(unit: SocialingUnit, link?: string) {
  const [shared, setShared] = useState(false);
  const [showLink, setShowLink] = useState(false);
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
  return { shared, showLink, share };
}

function PendingCard({ unit, link, hasOrigin, shared, showLink, share, write, saveInvite, update }: {
  unit: SocialingUnit; link?: string; hasOrigin: boolean; shared: boolean; showLink: boolean;
  share: () => Promise<void>; write: SocialingWrite; saveInvite: SaveInvite; update: PartnerUpdate;
}) {
  return <Card>
    {unit.owner ? <>
      {link ? <Button label="초대 링크 공유" onPress={() => void share()} /> : <T>친구가 초대에 응답하면 알려드려요.</T>}
      {!link && unit.linkInvite && hasOrigin && <Button label="새 링크 만들기" variant="secondary" busy={write.isPending}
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
  </Card>;
}

function UnavailableCard() {
  return <Card>
    <Heading title="현재 팀 조건으로 매칭할 수 없어요"
      subtitle="두 사람의 활동지역, 가입 인증과 다른 매칭 신청 상태를 확인해 주세요." />
    <NavRow title="내 활동지역 확인" href="/activity-region" icon="map-pin" push />
    <NavRow title="내 프로필 확인" href="/profile-edit" icon="user" push />
  </Card>;
}

function AcceptedSection({ unit, now, write }: { unit: SocialingUnit; now: number; write: SocialingWrite }) {
  return <>
    {unit.confirmed && <T>{unit.peerConfirmed
      ? '현재 선택에 공통 시간 또는 그룹 구성이 없어요. 조건을 다시 확인해 주세요.'
      : '파트너가 조건을 확인하면 매칭을 시작해요.'}</T>}
    {unit.confirmed && <T type="small">아래는 저장한 내 조건이에요. 수정한 사항은 다시 저장해야 적용돼요.</T>}
    <MatchForm key={unit.version + ':' + JSON.stringify(unit.myConditions)} initial={unit.myConditions}
      teamActivity={unit.v15 ? unit.activity : undefined} paired v15={unit.v15} now={now} busy={write.isPending}
      label={unit.confirmed ? '수정한 내 조건 저장' : '내 일정과 조건에 동의'}
      submit={(consent) => write.mutate({ action: 'confirm', body: { ...consent, id: unit.id, version: unit.version } })} />
  </>;
}

function WaitingSections({ unit, round, roundFallback, now, unavailable, showRoundHeading }: {
  unit: SocialingUnit; round?: SocialingRound; roundFallback: ReactNode; now: number;
  unavailable: boolean; showRoundHeading: boolean;
}) {
  const waitingRound = unit.v15 && unit.state === 'WAITING' && !unavailable;
  const expiredReview = unit.v15 && unit.state === 'EXPIRED' && round?.outcome === 'NO_RESPONSE';
  return <>
    {waitingRound && <>
      {!showRoundHeading && round?.activities.length ? <T>공통 희망 활동 · {round.activities.join(', ')}</T> : null}
      {round ? <RoundReview key={round.round ?? unit.id} data={round} now={now} /> : roundFallback}
    </>}
    {unit.myConditions && (unit.state === 'WAITING' || unavailable) && <SavedMatchConditions conditions={unit.myConditions} />}
    {expiredReview && round && <RoundReview key={round.round ?? unit.id} data={round} now={now} />}
    {!unit.v15 && unit.state === 'WAITING' && <T>그룹이 준비되면 수락 여부를 확인할 수 있어요.</T>}
  </>;
}

function EditConditions({ unit, round, districts, editing, conditions, setConditions, busy, onEdit, onRevise, onBack }: {
  unit: SocialingUnit; round?: SocialingRound; districts: Conditions['district'][]; editing: boolean;
  conditions: Conditions; setConditions: (conditions: Conditions) => void; busy: boolean;
  onEdit: () => void; onRevise: () => void; onBack: () => void;
}) {
  const canEdit = unit.paired && ['ACCEPTED', 'WAITING'].includes(unit.state) && !editing
    && districts.length > 0 && !round?.candidates.length && round?.outcome !== 'REVIEW_REQUIRED';
  return <>
    {canEdit && <Button label="함께할 활동 조건 변경" variant="secondary" onPress={onEdit} />}
    {editing && <>
      <ActivityConditions value={conditions} change={setConditions} districts={districts} />
      <Button label="새 조건을 함께 확인" busy={busy} disabled={!districts.includes(conditions.district)} onPress={onRevise} />
      <Button label="돌아가기" variant="ghost" onPress={onBack} />
    </>}
  </>;
}
