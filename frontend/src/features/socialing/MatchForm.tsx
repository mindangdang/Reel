import { useState } from 'react';
import { Button, Card, Choice, ErrorText, Field, Row, T } from '@/components/ui';
import { useDiscoveryPreferences, useSaveDiscoveryPreferences } from '@/features/discovery/api';
import { activities, formats, relationshipIntentLabels, seoulDays, seoulTime, seoulWindow,
  type Conditions, type MatchConsent, type RelationshipIntent } from './contract';

export function ActivityConditions({ value, change, districts }: {
  value: Conditions; change: (value: Conditions) => void; districts: readonly Conditions['district'][];
}) {
  const [allDistricts, setAllDistricts] = useState(false);
  return <Card>
    <T type="h3">무엇을 하고 싶어요?</T>
    <Row style={{ flexWrap: 'wrap' }}>
      {(Object.keys(activities) as (keyof typeof activities)[]).map((id) =>
        <Choice key={id} label={activities[id]} active={value.activity === id}
          onPress={() => change({ ...value, activity: id })} />)}
    </Row>
    <T type="h3">어느 지역에서 만날까요?</T>
    <T type="small">공개 약속 장소가 준비된 지역을 선택할 수 있어요.</T>
    <Button label={'서울 ' + value.district + (allDistricts ? ' · 닫기' : ' · 변경')} variant="secondary"
      onPress={() => setAllDistricts(!allDistricts)} />
    {allDistricts && <Row style={{ flexWrap: 'wrap' }}>
      {districts.map((district) => <Choice key={district} label={district} active={value.district === district} onPress={() => {
        change({ ...value, district }); setAllDistricts(false);
      }} />)}
    </Row>}
  </Card>;
}

function toggle<Value>(values: Value[], value: Value) {
  return values.includes(value) ? values.filter((item) => item !== value) : [...values, value];
}

export function AvailableTimes({ now, windows, setWindows }: {
  now: number; windows: MatchConsent['windows']; setWindows: (windows: MatchConsent['windows']) => void;
}) {
  const days = seoulDays(now);
  const today = new Date(now + 9 * 3_600_000).toISOString().slice(0, 10);
  const weekday = new Date(today + 'T00:00:00Z').getUTCDay() || 7;
  const monday = new Date(Date.parse(today + 'T00:00:00Z') + (8 - weekday) * 86_400_000).toISOString().slice(0, 10);
  const nextMonday = new Date(Date.parse(monday + 'T00:00:00Z') + 7 * 86_400_000).toISOString().slice(0, 10);
  const weeks = { current: days.filter((date) => date < monday), next: days.filter((date) => date >= monday && date < nextMonday) };
  const [nextWeek, setNextWeek] = useState(weeks.current.length === 0);
  const visibleDays = nextWeek ? weeks.next : weeks.current;
  const [day, setDay] = useState(visibleDays[0] ?? '');
  const [startHour, setStartHour] = useState<number>();
  return <>
    <Card>
      <T type="h3">실제로 가능한 일정</T>
      <T type="small">서울 시각 기준으로 최대 여덟 개까지 선택할 수 있어요.</T>
      <T type="small">{nextWeek ? '다음 주' : '이번 주'}</T>
      <Row style={{ flexWrap: 'wrap' }}>
        {visibleDays.map((date) => <Choice key={date} active={date === day}
          label={new Intl.DateTimeFormat('ko-KR', { timeZone: 'Asia/Seoul', month: 'numeric', day: 'numeric', weekday: 'short' })
            .format(new Date(date + 'T12:00:00+09:00'))} onPress={() => setDay(date)} compact />)}
      </Row>
      <Button label={nextWeek ? '이번 주 일정 보기' : '다음 주 일정 보기'} variant="ghost" compact
        onPress={() => {
          setNextWeek(!nextWeek);
          setDay((nextWeek ? weeks.current : weeks.next)[0] ?? '');
        }} />
      {visibleDays.length === 0 && <T type="small">이번 주에 선택할 수 있는 날짜가 없어요.</T>}
      <Row style={{ flexWrap: 'wrap' }}>
        {day !== '' && [9, 12, 15, 18, 20].map((hour) => {
          const slot = seoulWindow(day, hour);
          const checked = windows.some(({ start, end }) => start === slot.start && end === slot.end);
          if (Date.parse(slot.start) < now + 12 * 3_600_000) return null;
          return <Choice key={hour} label={seoulTime(slot.start, false) + '–' + seoulTime(slot.end, false)}
            active={checked} onPress={() => setWindows(checked ? windows.filter(({ start, end }) => start !== slot.start || end !== slot.end)
              : windows.length < 8 ? [...windows, slot] : windows)} />;
        })}
      </Row>
      {windows.length > 0 && <T type="small">{windows.map(({ start, end }) => seoulTime(start) + '–' + seoulTime(end, false)).join(' · ')}</T>}
    </Card>
    {day !== '' && <Card>
      <T type="small">시간 범위를 직접 추가할 수 있어요.</T>
      <Row style={{ flexWrap: 'wrap' }}>
        {[9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22].map((hour) =>
          <Choice key={hour} label={hour + '시 시작'} active={startHour === hour} compact
            onPress={() => setStartHour(hour)} />)}
      </Row>
      {startHour !== undefined && <Row style={{ flexWrap: 'wrap' }}>
        {Array.from({ length: Math.min(8, 24 - startHour) }, (_, index) => startHour + index + 1).map((end) => {
          const slot = seoulWindow(day, startHour, end);
          const checked = windows.some((item) => item.start === slot.start && item.end === slot.end);
          return <Choice key={end} label={end + '시 종료'} active={checked} compact
            onPress={() => setWindows(checked ? windows.filter((item) => item.start !== slot.start || item.end !== slot.end)
              : windows.length < 8 && Date.parse(slot.start) >= now + 12 * 3_600_000 ? [...windows, slot] : windows)} />;
        })}
      </Row>}
    </Card>}
  </>;
}

export function MatchForm({ paired, v15, now, busy, label, submit }: {
  paired: boolean; v15?: boolean; now: number; busy: boolean; label: string; submit: (value: MatchConsent) => void;
}) {
  const [wanted, setWanted] = useState<string[]>([]);
  const [custom, setCustom] = useState('');
  const [openToNew, setOpenToNew] = useState(false);
  const [intent, setIntent] = useState<RelationshipIntent>();
  const [windows, setWindows] = useState<MatchConsent['windows']>([]);
  const [selected, setSelected] = useState<MatchConsent['formats']>([paired ? '2+2' : '1+1+1+1']);
  const [genders, setGenders] = useState(['여성', '남성', '기타']);
  const [budget, setBudget] = useState('20000');
  const [consent, setConsent] = useState(false);
  const [advanced, setAdvanced] = useState(false);
  const availableFormats: MatchConsent['formats'] = paired ? ['2+2', '2+1+1'] : ['1+1+1+1', '2+1+1'];
  return <>
    {v15 && <Card>
      <T type="h3">이번에 함께하고 싶은 활동</T>
      <T type="small">하나 이상 골라 주세요. 서로 고른 활동은 팀의 희망 활동이 돼요.</T>
      <Row style={{ flexWrap: 'wrap' }}>
        {Object.entries(activities).map(([key, name]) => <Choice key={key} label={name}
          active={wanted.includes(key)} onPress={() => {
            if (wanted.includes(key) || wanted.length < 7) setWanted(toggle(wanted, key));
          }} />)}
      </Row>
      <Field label="다른 활동 직접 입력 (선택)" value={custom} onChangeText={setCustom} maxLength={40} />
    </Card>}
    <AvailableTimes now={now} windows={windows} setWindows={setWindows} />
    <Card>
        <T type="h3">예산과 만남 목적</T>
        <Field label="1인 최대 활동비 (원)" value={budget} onChangeText={setBudget} keyboardType="number-pad" maxLength={6} />
        <T type="h3">어떤 관계를 기대하나요?</T>
        <T type="small">필수 매칭 조건이에요. 연애나 호감을 표시하는 동의와는 별개예요.</T>
      <Row style={{ flexWrap: 'wrap' }}>
        {([1, 2, 3, 4, 5] as const).map((level) => <Choice key={level} label={relationshipIntentLabels[level]}
          active={intent === level} onPress={() => setIntent(level)} />)}
      </Row>
      <Choice label="제안이 열리면 기본 정보와 인증 사진 공개에 동의해요" active={consent}
        onPress={() => setConsent(!consent)} />
    </Card>
    <Card>
        <Button label={advanced ? '상대 선호 설정 접기' : '상대 선호 설정 보기'}
          variant="ghost" onPress={() => setAdvanced(!advanced)} />
        {advanced && <>
          <T type="h3">고급 설정</T>
          {!v15 && <>
            <T type="small">함께 만날 구성은 선택하지 않아도 돼요.</T>
            <Row style={{ flexWrap: 'wrap' }}>
              {availableFormats.map((value) => <Choice key={value} label={formats[value]} active={selected.includes(value)}
                onPress={() => setSelected(toggle(selected, value))} />)}
            </Row>
          </>}
          <T type="h3">새로 만날 구성원</T>
          <Row style={{ flexWrap: 'wrap' }}>
            {(['여성', '남성', '기타']).map((value) => <Choice key={value} label={value} active={genders.includes(value)}
              onPress={() => setGenders(toggle(genders, value))} />)}
          </Row>
          {v15 && <>
            <Choice label="새로운 활동도 해 보고 싶어요" active={openToNew} onPress={() => setOpenToNew(!openToNew)} />
            <DiscoveryPreferenceSettings />
          </>}
        </>}
    </Card>
    <Card>
      <Button label={label} busy={busy} disabled={!intent || !consent || !windows.length || !selected.length || !genders.length ||
        !/^\d+$/.test(budget) || Number(budget) > 200_000 || (v15 && !wanted.length && !custom.trim())}
        onPress={() => intent && submit({ windows, formats: selected, genders, budget: Number(budget), consent, relationshipIntent: intent,
          ...(v15 ? { activities: [...wanted, ...(custom.trim() ? [custom.trim()] : [])], openToNew } : {}),
        })} />
    </Card>
  </>;
}

function DiscoveryPreferenceSettings() {
  const discovery = useDiscoveryPreferences(true);
  const save = useSaveDiscoveryPreferences();
  const [age, setAge] = useState<string>();
  const [travel, setTravel] = useState<string>();
  const ageInput = age ?? String(discovery.data?.ageTolerance ?? '');
  const travelInput = travel ?? String(discovery.data?.maxTravelMinutes ?? '');
  const ageValue = Number(ageInput);
  const travelValue = Number(travelInput);
  const valid = /^\d+$/.test(ageInput) && ageValue <= 10 && /^\d+$/.test(travelInput)
    && travelValue >= 1 && travelValue <= 180;
  return <>
    <T type="h3">친구 탐색 범위</T>
    <T type="small">이 설정은 기존 친구 탐색과 초대에 적용돼요. 현재 2:2 후보는 서로 동의한 활동과 일정으로 정해져요.</T>
    {discovery.isPending && <T>친구 탐색 설정을 불러오고 있어요.</T>}
    <ErrorText error={discovery.error} retry={() => void discovery.refetch()} />
    {discovery.data && <>
      <Field label="허용할 나이 차이 (최대, 세)" value={ageInput} onChangeText={setAge} keyboardType="number-pad" maxLength={2} />
      <Field label="최대 이동 시간 (분)" value={travelInput} onChangeText={setTravel} keyboardType="number-pad" maxLength={3} />
      <Button label="친구 탐색 범위 저장" busy={save.isPending}
        disabled={!valid || save.isPending}
        onPress={() => save.mutate({ ageTolerance: ageValue, maxTravelMinutes: travelValue })} />
      <ErrorText error={save.error} />
      {save.data?.ageTolerance === ageValue && save.data.maxTravelMinutes === travelValue
        && <T accessibilityLiveRegion="polite">친구 탐색 범위를 저장했어요.</T>}
    </>}
  </>;
}
