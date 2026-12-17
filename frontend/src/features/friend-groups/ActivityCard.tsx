import { useState } from 'react';
import { Badge, Button, Card, Choice, ErrorText, Heading, Row, T } from '@/components/ui';
import { money, sessionTime } from '@/features/experience-programs/contract';
import { ActivityCommitment, ActivityVenueSelection } from './ActivityCommitment';
import { useFriendAction, type FriendActivity } from './api';
import { useFriendCommitment } from './commitment-api';

const stateLabels = { VOTING: '투표 중', CONFIRMED: '일정 확정', CANCELLED: '취소됨' };
const attendanceLabels = {
  NONE: '참석을 기록할 수 있어요.', SELF: '내 참석 기록', PEER: '상호 참석 확인',
  RECEIVED: '다른 참가자가 함께했다고 기록했어요.', ABSENT: '미참석 기록', DISPUTED: '참석 기록이 서로 달라요.',
};

type ActivityRequest = (action: 'vote' | 'confirm' | 'attend' | 'attest' | 'withdraw' | 'cancel',
  extras?: { choices?: number[]; option?: number; present?: boolean; peers?: string[] }) => void;

export function ActivityCard({ activity, room, now }: { activity: FriendActivity; room: string; now?: string }) {
  const write = useFriendAction();
  const receipt = useFriendCommitment(activity.id, activity.commitmentStarted);
  const [choices, setChoices] = useState(activity.choices);
  const [peers, setPeers] = useState(() => activity.attendancePeers.filter((peer) => peer.selected).map((peer) => peer.id));
  const [cancel, setCancel] = useState(false);
  const [withdraw, setWithdraw] = useState(false);
  const [loadedAt] = useState(Date.now);
  const time = now ? Date.parse(now) : loadedAt;
  const timing = activityTiming(activity, time, receipt);
  const { isVoting, isConfirmed, canCancel } = timing;
  const request: ActivityRequest = (action, extras = {}) =>
    write.mutate({ rpc: 'friend_activity', action, body: { room, id: activity.id, ...extras } });
  const kind = activity.system ? '첫 그룹 활동' : activity.private ? '2인' : '그룹 활동';
  const cost = [activity.budget ? '1인 예상 ' + money(activity.budget) : activity.costNote ? '' : '무료',
    activity.costNote].filter(Boolean).join(' · ');
  return <Card>
    {!activity.commitmentStarted && <Badge tone={isConfirmed ? 'success' : 'neutral'}>{stateLabels[activity.state]} · {kind}</Badge>}
    <Heading title={activity.title} subtitle={(activity.commitmentStarted ? '' : activity.venue + ' · ') + activity.minutes + '분'} />
    <T type="small">{cost}</T>
    {isVoting && <VotingSection activity={activity} room={room} time={time} quorum={timing.quorum}
      busy={write.isPending} request={request} choices={choices} setChoices={setChoices} />}
    {activity.commitmentStarted && <ActivityCommitment id={activity.id} />}
    <ConfirmedActions activity={activity} timing={timing} busy={write.isPending} request={request}
      withdraw={withdraw} setWithdraw={setWithdraw} peers={peers} setPeers={setPeers} />
    {canCancel && <Button label={cancel ? '활동 취소 확인' : '활동 취소'} variant={cancel ? 'danger' : 'ghost'} busy={write.isPending}
      onPress={() => cancel ? request('cancel') : setCancel(true)} />}
    <ErrorText error={write.error} />
  </Card>;
}

function ConfirmedActions({ activity, timing, busy, request, withdraw, setWithdraw, peers, setPeers }: {
  activity: FriendActivity; timing: ReturnType<typeof activityTiming>; busy: boolean;
  request: ActivityRequest; withdraw: boolean; setWithdraw: (withdraw: boolean) => void;
  peers: string[]; setPeers: (peers: string[]) => void;
}) {
  const { start, isConfirmed, showManualAttendance, canRecord, future } = timing;
  return <>
    {isConfirmed && !activity.commitmentStarted && start ? <T>{sessionTime(start)} · {activity.confirmedCount}명 확정{activity.confirmed ? ' · 나 포함' : ''}</T> : null}
    {future && !activity.commitmentStarted && activity.confirmed && <Button label={withdraw ? '내 참여 철회 확인' : '내 참여 철회'}
      variant="secondary" busy={busy} onPress={() => withdraw ? request('withdraw') : setWithdraw(true)} />}
    {showManualAttendance && (activity.attendance !== 'NONE' || canRecord) && <T type="small">{attendanceLabels[activity.attendance]}</T>}
    {canRecord && <AttendanceSection activity={activity} busy={busy} request={request} peers={peers} setPeers={setPeers} />}
  </>;
}

function activityTiming(activity: FriendActivity, time: number,
  receipt: ReturnType<typeof useFriendCommitment>) {
  const start = activity.chosen != null ? activity.options[activity.chosen - 1] : undefined;
  const end = start ? Date.parse(start) + activity.minutes * 60_000 : Infinity;
  const isVoting = activity.state === 'VOTING' && !activity.commitmentStarted;
  const isConfirmed = activity.state === 'CONFIRMED';
  const available = (slot: string) => Date.parse(slot) > time;
  const showManualAttendance = isConfirmed
    && (!activity.commitmentStarted || (receipt.isSuccess && !receipt.data?.attendance));
  const canRecord = showManualAttendance && activity.confirmed && time >= end && time <= end + 7 * 86_400_000;
  const future = isConfirmed && Boolean(start && available(start));
  const quorum = activity.options.some((slot, index) => available(slot) && activity.votes[index] >= activity.minimum
    && (!activity.mine || activity.choices.includes(index + 1)));
  const canCancel = activity.mine && !activity.commitmentStarted
    && (isVoting || (isConfirmed && Boolean(start && available(start))));
  return { start, isVoting, isConfirmed, available, showManualAttendance, canRecord, future, quorum, canCancel };
}

function VotingSection({ activity, room, time, quorum, busy, request, choices, setChoices }: {
  activity: FriendActivity; room: string; time: number; quorum: boolean; busy: boolean;
  request: ActivityRequest; choices: number[]; setChoices: (choices: number[]) => void;
}) {
  const available = (slot: string) => Date.parse(slot) > time;
  const toggle = (index: number) => setChoices(choices.includes(index + 1)
    ? choices.filter((choice) => choice !== index + 1) : [...choices, index + 1]);
  const hint = !activity.options.some(available) ? '가능 시간을 고르는 기간이 지났어요.'
    : quorum && activity.mine ? '확정할 수 있는 시간이 있어요.'
      : activity.choices.length ? '내 가능 시간을 저장했어요.' : '가능한 시간을 모두 골라 주세요.';
  return <>
    <T type="small">{hint} · 최소 {activity.minimum}명</T>
    {activity.options.map((slot, index) => <Row key={slot} style={{ flexWrap: 'wrap' }}>
      {available(slot) ? <Choice label={sessionTime(slot) + ' · ' + activity.votes[index] + '명'}
        active={choices.includes(index + 1)} onPress={() => toggle(index)} />
        : <T type="small">{sessionTime(slot)} · 마감</T>}
      {!activity.depositRequired && activity.mine && available(slot) && activity.votes[index] >= activity.minimum && activity.choices.includes(index + 1)
        && <Button label={sessionTime(slot) + '로 확정'} compact variant="secondary" busy={busy}
          onPress={() => request('confirm', { option: index + 1 })} />}
    </Row>)}
    <Button label="가능 시간 저장" busy={busy} disabled={!activity.options.some(available)}
      onPress={() => request('vote', { choices: choices.filter((choice) => available(activity.options[choice - 1])) })} />
    {activity.depositRequired && <ActivityVenueSelection activity={activity} room={room} time={time} />}
  </>;
}

function AttendanceSection({ activity, busy, request, peers, setPeers }: {
  activity: FriendActivity; busy: boolean; request: ActivityRequest;
  peers: string[]; setPeers: (peers: string[]) => void;
}) {
  const togglePeer = (id: string) => setPeers(peers.includes(id) ? peers.filter((peer) => peer !== id) : [...peers, id]);
  return <>
    <Row style={{ flexWrap: 'wrap' }}>
      {!activity.attended && <Button label="내 참석 기록하기" variant="secondary" busy={busy}
        onPress={() => request('attend', { present: true })} />}
      {activity.attendance !== 'ABSENT' && <Button label="참석하지 않았어요" variant="ghost" busy={busy}
        onPress={() => request('attend', { present: false })} />}
    </Row>
    {activity.attended && activity.attendancePeers.length > 0 && <>
      <T type="small">함께한 사람을 확인해 주세요. 서로 선택하면 상호 확인으로 기록돼요.</T>
      <Row style={{ flexWrap: 'wrap' }}>
        {activity.attendancePeers.map((peer) => <Choice key={peer.id} label={peer.name} active={peers.includes(peer.id)}
          onPress={() => togglePeer(peer.id)} />)}
      </Row>
      <Button label="함께한 사람 저장" variant="secondary" busy={busy} onPress={() => request('attest', { peers })} />
    </>}
  </>;
}
