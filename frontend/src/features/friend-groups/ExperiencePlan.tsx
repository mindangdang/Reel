import { useMutation } from '@tanstack/react-query';
import { router } from 'expo-router';
import { useState } from 'react';
import { View } from 'react-native';
import { z } from 'zod';
import { Badge, Button, Card, Choice, Empty, ErrorText, Field, Heading, Row, Skeleton, T } from '@/components/ui';
import { money } from '@/features/experience-programs/contract';
import { activities, seoulTime, type MatchConsent } from '@/features/socialing/contract';
import { AvailableTimes } from '@/features/socialing/MatchForm';
import { idSchema } from '@/infrastructure/supabase/contracts';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { queryClient, useApp, useData } from '@/lib/api';

import { useExperiencePlan, type PlanOption } from './experience-plan-api';

type DirectTerms = { title: string; minutes: number; estimate: number };

export function ExperiencePlan({ match, preview = false, appointment }: {
  match: string; preview?: boolean; appointment?: string;
}) {
  const uid = useApp((state) => state.uid);
  const [expanded, setExpanded] = useState(false);
  const [activity, setActivity] = useState<keyof typeof activities>();
  const [direct, setDirect] = useState<string>();
  const read = useExperiencePlan(match, activity);
  const write = usePlanWrite({ uid, match, appointment, version: read.data?.version,
    reset: () => { setExpanded(false); setActivity(undefined); setDirect(undefined); } });
  if (read.isPending && !activity) return <Skeleton />;
  if (read.error) return <ErrorText error={read.error} retry={() => void read.refetch()} />;
  if (!read.data || (appointment && read.data.appointment !== appointment)) return null;
  const current = read.data.appointment;
  if (current && !appointment && !preview) return null;
  const canChoose = !preview && read.data.canChoose;
  const canPropose = canChoose && read.data.directEnabled;
  const options = read.isPlaceholderData ? [] : read.data.options;
  const visible = (!appointment || expanded) ? (expanded ? options : options.slice(0, 1)) : [];
  const showToggle = Boolean(appointment) || expanded || (!preview && canChoose) || options.length > 1;
  return <PlanBody match={match} preview={preview} appointment={appointment} read={read}
    current={current} canChoose={canChoose} canPropose={canPropose} options={options}
    visible={visible} showToggle={showToggle} expanded={expanded} setExpanded={setExpanded}
    activity={activity} setActivity={setActivity} direct={direct} setDirect={setDirect} write={write} />;
}

type PlanRead = ReturnType<typeof useExperiencePlan>;

function PlanBody({ match, preview, appointment, read, current, canChoose, canPropose, options,
  visible, showToggle, expanded, setExpanded, activity, setActivity, direct, setDirect, write }: {
  match: string; preview: boolean; appointment?: string; read: PlanRead;
  current: NonNullable<PlanRead['data']>['appointment']; canChoose: boolean; canPropose: boolean;
  options: PlanOption[]; visible: PlanOption[]; showToggle: boolean; expanded: boolean;
  setExpanded: (expanded: boolean) => void;
  activity?: keyof typeof activities;
  setActivity: (activity: keyof typeof activities | undefined) => void;
  direct?: string; setDirect: (direct: string | undefined) => void;
  write: ReturnType<typeof usePlanWrite>;
}) {
  if (!read.data) return null;
return <>
  {!preview && !appointment && read.data.canAddAvailability &&
    <FollowupAvailability match={match} count={read.data.availabilityCount} />}
  {read.isPlaceholderData && <Skeleton count={1} />}
  {!read.isPlaceholderData && !options.length && !appointment && !current &&
    <Empty icon="calendar" title="현재 조건에 맞는 공개 장소와 시간이 없어요">
      <T>{canChoose ? '다른 활동과 시간을 찾아보거나 그룹 채팅에서 가능한 일정을 이야기해 보세요.'
        : '그룹에서 약속을 제안할 수 있게 되면 여기에서 시간과 장소를 확인할 수 있어요.'}</T>
    </Empty>}
  {(options.length > 0 || !preview) && <OptionsView preview={preview} appointment={appointment}
    read={read} current={current} canChoose={canChoose} canPropose={canPropose} visible={visible}
    showToggle={showToggle} expanded={expanded} setExpanded={setExpanded} activity={activity}
    setActivity={setActivity} direct={direct} setDirect={setDirect} write={write} />}
</>;
}

function OptionsView({ preview, appointment, read, current, canChoose, canPropose, visible,
  showToggle, expanded, setExpanded, activity, setActivity, direct, setDirect, write }: {
  preview: boolean; appointment?: string; read: PlanRead;
  current: NonNullable<PlanRead['data']>['appointment']; canChoose: boolean; canPropose: boolean;
  visible: PlanOption[]; showToggle: boolean; expanded: boolean;
  setExpanded: (expanded: boolean) => void;
  activity?: keyof typeof activities;
  setActivity: (activity: keyof typeof activities | undefined) => void;
  direct?: string; setDirect: (direct: string | undefined) => void;
  write: ReturnType<typeof usePlanWrite>;
}) {
  if (!read.data) return null;
  return <View style={{ gap: 12 }}>
  <Heading title={appointment ? '다른 시간·장소·활동' : read.data.followup ? '이 멤버와 다음 활동' : '함께할 추천 활동'}
    subtitle={preview ? '양쪽 팀 수락 후 그룹에서 시간과 장소를 정할 수 있어요.' : undefined} />
  {preview && read.data.commonInterests.length > 0 && <T type="small">
    네 사람의 공통 관심사 · {read.data.commonInterests.join(', ')}
  </T>}
  {expanded && !preview && <ActivityFilterRow activity={activity}
    select={(id) => { setActivity(id); setDirect(undefined); }} />}
  {visible.map((item) => <PlanOptionCard key={[item.activity, item.venue, item.startsAt].join(':')}
    item={item} current={current} canChoose={canChoose} canPropose={canPropose}
    expanded={expanded} direct={direct} setDirect={setDirect} busy={write.isPending}
    budget={read.data?.directBudget ?? undefined}
    choose={(terms) => write.mutate({ item, terms })} />)}
  {showToggle && <Button label={expanded ? '다른 후보 접기' : '다른 활동과 시간 보기'}
    variant="secondary" onPress={() => {
      setExpanded(!expanded);
      if (expanded) { setActivity(undefined); setDirect(undefined); }
    }} />}
  {Boolean(appointment) && expanded && <T type="small">조건을 바꾸면 네 명이 새 약속에 다시 동의해야 해요.</T>}
  <ErrorText error={write.error} />
  </View>;
}

function usePlanWrite({ uid, match, appointment, version, reset }: {
  uid: string | null; match: string; appointment?: string; version?: number | null; reset: () => void;
}) {
  const key = [uid, 'socialing_plan', match];
  return useMutation({
    mutationFn: ({ item, terms }: { item: PlanOption; terms?: DirectTerms }) => rpcOutput('socialing_plan', 'choose', {
      match, version, activity: item.activity, venue: item.venue, startsAt: item.startsAt, direct: terms,
    }, idSchema),
    onSuccess: async (id) => {
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: key }),
        queryClient.invalidateQueries({ queryKey: [uid, 'friend_group'] }),
        queryClient.invalidateQueries({ queryKey: [uid, 'friend_activity'] }),
        queryClient.invalidateQueries({ queryKey: [uid, 'friend_commitment'] }),
        queryClient.invalidateQueries({ queryKey: [uid, 'socialing_activity_credit'] }),
        queryClient.invalidateQueries({ queryKey: [uid, 'socialing_feedback'] }),
      ]);
      reset();
      if (!appointment) router.push({ pathname: '/group-activity/[id]', params: { id } });
    },
  });
}

function ActivityFilterRow({ activity, select }: {
  activity?: keyof typeof activities;
  select: (activity: keyof typeof activities | undefined) => void;
}) {
  return <Row style={{ flexWrap: 'wrap' }}>
    <Choice label="추천순" active={activity === undefined} onPress={() => select(undefined)} />
    {(Object.keys(activities) as (keyof typeof activities)[]).map((id) =>
      <Choice key={id} label={activities[id]} active={activity === id} onPress={() => select(id)} />)}
  </Row>;
}

function PlanOptionCard({ item, current, canChoose, canPropose, expanded, direct, setDirect,
  busy, budget, choose }: {
  item: PlanOption; current?: string | null; canChoose: boolean; canPropose: boolean;
  expanded: boolean; direct?: string; setDirect: (direct: string | undefined) => void;
  busy: boolean; budget?: number; choose: (terms?: DirectTerms) => void;
}) {
  const optionKey = [item.activity, item.venue, item.startsAt].join(':');
  return <Card>
    {item.fixture && <Badge>합성 체험 장소</Badge>}
    <T type="h3">{item.label} · {item.place}</T>
    <T>{seoulTime(item.startsAt)} · {item.minutes}분</T>
    <T type="small">{item.address}</T>
    <T>1인 예상 {money(item.finalPrice)}{item.benefitTitle ? ' · 정상가 ' + money(item.normalPrice) : ''}</T>
    {Boolean(item.benefitTitle) && <T type="small">{item.benefitTitle} · {item.benefitTerms} · 최소 {item.benefitMinimum}명
      {item.benefitExpiresAt ? ' · ' + seoulTime(item.benefitExpiresAt) + ' 만료' : ''}</T>}
    <T type="small">{item.bookingRequired ? '사전 예약 필요 · 장소에 직접 예약을 확인해 주세요.' : '일정과 이용 가능 여부는 장소에 확인해 주세요.'}</T>
    {canChoose && <Button label={current ? '이 조건으로 약속 변경' : '이 추천으로 약속 제안'} busy={busy}
      onPress={() => choose()} />}
    {canPropose && expanded && <Button label={direct === optionKey ? '직접 제안 닫기' : '이 장소와 시간으로 직접 제안'} variant="ghost"
      onPress={() => setDirect(direct === optionKey ? undefined : optionKey)} />}
    {canPropose && direct === optionKey && <DirectPlanForm item={item} busy={busy}
      budget={budget} submit={(terms) => choose(terms)} />}
  </Card>;
}

function DirectPlanForm({ item, budget, busy, submit }: {
  item: PlanOption; budget?: number; busy: boolean; submit: (terms: DirectTerms) => void;
}) {
  const [title, setTitle] = useState('');
  const [minutes, setMinutes] = useState(String(item.minutes));
  const [estimate, setEstimate] = useState(String(item.finalPrice));
  const duration = Number(minutes);
  const price = Number(estimate);
  const valid = title.trim().length >= 2 && /^\d{2,3}$/.test(minutes) && duration%15 === 0
    && duration >= 30 && duration <= item.minutes && /^\d{1,6}$/.test(estimate)
    && price >= item.finalPrice && price <= (budget ?? item.finalPrice);
  return <>
    <Field label="직접 제안할 활동" value={title} onChangeText={setTitle} maxLength={60} />
    <Field label="활동 시간 (분)" value={minutes} onChangeText={setMinutes} keyboardType="number-pad" maxLength={3} />
    <Field label="1인 예상 비용 (원)" value={estimate} onChangeText={setEstimate} keyboardType="number-pad" maxLength={6} />
    <T type="small">최대 {item.minutes}분 · 예상 비용 {money(item.finalPrice)}~{money(budget ?? item.finalPrice)}</T>
    <Button label="직접 조건으로 약속 제안" busy={busy} disabled={!valid}
      onPress={() => submit({ title: title.trim(), minutes: duration, estimate: price })} />
  </>;
}

function FollowupAvailability({ match, count }: { match: string; count: number }) {
  const uid = useApp((state) => state.uid);
  const clock = useData('self').data?.now;
  const [editing, setEditing] = useState(false);
  const [now, setNow] = useState(Date.now);
  const [windows, setWindows] = useState<MatchConsent['windows']>([]);
  const [preferredActivity, setPreferredActivity] = useState<keyof typeof activities>();
  const save = useMutation({
    mutationFn: () => rpcOutput('socialing_plan', 'availability', { match, windows, preferredActivity }, z.boolean()),
    onSuccess: async () => {
      setEditing(false);
      await queryClient.invalidateQueries({ queryKey: [uid, 'socialing_plan', match] });
    },
  });
  return <Card>
    <Heading title="다음에 가능한 일정" subtitle={count + '/4명 일정 등록'} />
    <Button label={editing ? '일정 입력 닫기' : '가능한 일정 추가'} variant="secondary" onPress={() => {
      setEditing(!editing);
      if (!editing) setNow(clock ? Date.parse(clock) : Date.now());
    }} />
    {editing && <>
      <AvailableTimes now={now} windows={windows} setWindows={setWindows} />
      <T type="small">다음에 해 보고 싶은 활동 · 선택</T>
      <Row style={{ flexWrap: 'wrap' }}>
        {(Object.keys(activities) as (keyof typeof activities)[]).map((id) =>
          <Choice key={id} label={activities[id]} active={preferredActivity === id}
            onPress={() => setPreferredActivity((previous) => previous === id ? undefined : id)} />)}
      </Row>
      <Button label="다음 일정 저장" disabled={!windows.length} busy={save.isPending} onPress={() => save.mutate()} />
    </>}
    {save.isSuccess && <T type="small">일정을 저장했어요. 가능한 시간대는 다른 그룹원에게 공개되지 않아요.</T>}
    <ErrorText error={save.error} />
  </Card>;
}
