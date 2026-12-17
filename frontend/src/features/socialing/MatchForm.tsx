import { useState } from 'react';
import { Button, Card, Choice, Field, Row, T } from '@/components/ui';
import { activities, formats, relationshipIntentLabels, seoulDays, seoulTime, seoulWindow,
  type Conditions, type MatchConsent, type RelationshipIntent, type SocialingUnit } from './contract';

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
  const weeks = [
    days.filter((date) => date < monday),
    days.filter((date) => date >= monday && date < nextMonday),
    days.filter((date) => date >= nextMonday),
  ];
  const weekLabels = ['이번 주', '다음 주', '다다음 주'];
  const [week, setWeek] = useState(weeks[0].length ? 0 : 1);
  const visibleDays = weeks[week];
  const [day, setDay] = useState(visibleDays[0] ?? '');
  const [customTime, setCustomTime] = useState(false);
  const atLimit = windows.length >= 8;
  const remove = (slot: MatchConsent['windows'][number]) => setWindows(windows.filter(({ start, end }) => start !== slot.start || end !== slot.end));
  return <Card>
    <T type="h3">실제로 가능한 일정</T>
    <T type="small">날짜를 고른 다음 가능한 시간대를 골라 주세요. 서울 시각 기준이에요.</T>
    <T type="small" accessibilityLiveRegion="polite">선택한 시간 {windows.length}/8개</T>
    {atLimit && <T type="small">시간을 더 고르려면 아래에서 선택한 시간 하나를 삭제해 주세요.</T>}
    <T type="small">{weekLabels[week]}</T>
    <Row style={{ flexWrap: 'wrap' }}>
      {visibleDays.map((date) => <Choice key={date} active={date === day}
        label={new Intl.DateTimeFormat('ko-KR', { timeZone: 'Asia/Seoul', month: 'numeric', day: 'numeric', weekday: 'short' })
          .format(new Date(date + 'T12:00:00+09:00'))} onPress={() => setDay(date)} compact />)}
    </Row>
    <Row style={{ flexWrap: 'wrap' }}>
      {weeks.map((dates, index) => index !== week && dates.length > 0 && <Button key={weekLabels[index]}
        label={weekLabels[index] + ' 일정 보기'} variant="ghost" compact onPress={() => {
          setWeek(index);
          setDay(dates[0]);
        }} />)}
    </Row>
    {visibleDays.length === 0 && <T type="small">이번 주에 선택할 수 있는 날짜가 없어요.</T>}
    <Row style={{ flexWrap: 'wrap' }}>
      {day !== '' && [9, 12, 15, 18, 20].map((hour) => {
        const slot = seoulWindow(day, hour);
        const checked = windows.some(({ start, end }) => start === slot.start && end === slot.end);
        if (Date.parse(slot.start) < now + 12 * 3_600_000) return null;
        return <Choice key={hour} label={seoulTime(slot.start, false) + '–' + seoulTime(slot.end, false)}
          active={checked} disabled={atLimit && !checked} onPress={() => checked ? remove(slot) : setWindows([...windows, slot])} />;
      })}
    </Row>
    {windows.map((slot) => <Button key={slot.start + slot.end}
      label={seoulTime(slot.start) + '–' + seoulTime(slot.end, false) + ' 삭제'}
      variant="ghost" compact onPress={() => remove(slot)} />)}
    {day !== '' && <Button label={customTime ? '직접 입력 접기' : '시간 직접 입력'} compact variant="ghost"
      onPress={() => setCustomTime(!customTime)} />}
    {day !== '' && customTime && <CustomTime key={day} day={day} now={now} windows={windows} setWindows={setWindows} />}
  </Card>;
}

function CustomTime({ day, now, windows, setWindows }: {
  day: string; now: number; windows: MatchConsent['windows']; setWindows: (windows: MatchConsent['windows']) => void;
}) {
  const [startHour, setStartHour] = useState<number>();
  const tooSoon = (hour: number) => Date.parse(seoulWindow(day, hour).start) < now + 12 * 3_600_000;
  return <>
    <T type="small">지금부터 12시간이 지난 뒤의 시간만 선택할 수 있어요.</T>
    <Row style={{ flexWrap: 'wrap' }}>
      {[9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22].map((hour) =>
        <Choice key={hour} label={hour + '시 시작'} active={startHour === hour} compact disabled={tooSoon(hour)}
          onPress={() => setStartHour(hour)} />)}
    </Row>
    {startHour !== undefined && <Row style={{ flexWrap: 'wrap' }}>
      {Array.from({ length: Math.min(8, 24 - startHour) }, (_, index) => startHour + index + 1).map((end) => {
        const slot = seoulWindow(day, startHour, end);
        const checked = windows.some((item) => item.start === slot.start && item.end === slot.end);
        return <Choice key={end} label={end + '시 종료'} active={checked} compact disabled={tooSoon(startHour) || (!checked && windows.length >= 8)}
          onPress={() => setWindows(checked ? windows.filter((item) => item.start !== slot.start || item.end !== slot.end)
            : [...windows, slot])} />;
      })}
    </Row>}
  </>;
}

function selectActivity(wanted: string[], activity: string) {
  return wanted.includes(activity) || wanted.length < 7 ? toggle(wanted, activity) : wanted;
}

export function MatchForm({ paired, v15, now, busy, label, submit, initial, teamActivity }: {
  initial?: SocialingUnit['myConditions']; teamActivity?: Conditions['activity'];
  paired: boolean; v15?: boolean; now: number; busy: boolean; label: string; submit: (value: MatchConsent) => void;
}) {
  const [wanted, setWanted] = useState(() => initial?.activities.filter((item) => Object.hasOwn(activities, item))
    ?? (teamActivity ? [teamActivity] : []));
  const [other, setOther] = useState(() => initial?.activities.filter((item) => !Object.hasOwn(activities, item)) ?? []);
  const [custom, setCustom] = useState('');
  const [openToNew, setOpenToNew] = useState(initial?.openToNew ?? false);
  const [intent, setIntent] = useState<RelationshipIntent | undefined>(initial?.relationshipIntent ?? undefined);
  const [windows, setWindows] = useState<MatchConsent['windows']>(() => initial?.windows.map(({ start, end }) => ({
    start: new Date(start).toISOString(), end: new Date(end).toISOString(),
  })) ?? []);
  const [selected, setSelected] = useState<MatchConsent['formats']>(initial?.formats ?? [paired ? '2+2' : '1+1+1+1']);
  const [genders, setGenders] = useState(initial?.genders ?? ['여성', '남성', '기타']);
  const [budget, setBudget] = useState(String(initial?.budget ?? 20000));
  const [consent, setConsent] = useState(initial?.consent ?? false);
  const [advanced, setAdvanced] = useState(false);
  const availableFormats: MatchConsent['formats'] = paired ? ['2+2', '2+1+1'] : ['1+1+1+1', '2+1+1'];
  const amount = Number(budget);
  const complete = [intent, consent, windows.length, selected.length, genders.length].every(Boolean);
  const activitiesSelected = [...new Set([...wanted, ...other, ...[custom.trim()].filter(Boolean)])];
  const hasElapsed = windows.some(({ start, end }) => Date.parse(start) < now + 12 * 3_600_000
    || Date.parse(end) - Date.parse(start) > 8 * 3_600_000);
  const canSubmit = validConditions(complete, budget, v15, activitiesSelected.length) && !hasElapsed;
  return <>
    {v15 && <Card>
      <T type="h3">이번에 함께하고 싶은 활동</T>
      <T type="small">하나 이상 골라 주세요. 서로 고른 활동은 팀의 희망 활동이 돼요.</T>
      <Row style={{ flexWrap: 'wrap' }}>
        {Object.entries(activities).map(([key, name]) => <Choice key={key} label={name}
          active={wanted.includes(key)} onPress={() => setWanted(selectActivity(wanted, key))} />)}
      </Row>
      {other.map((item) => <Button key={item} label={item + ' 삭제'} variant="ghost" compact
        onPress={() => setOther(other.filter((value) => value !== item))} />)}
      <Field label="다른 활동 직접 입력 (선택)" value={custom} onChangeText={setCustom} maxLength={40} />
    </Card>}
    <AvailableTimes now={now} windows={windows} setWindows={setWindows} />
    <Card>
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
    <Button label={advanced ? '상대 선호 설정 접기' : '상대 선호 설정 보기'}
      variant="ghost" onPress={() => setAdvanced(!advanced)} />
    {advanced && <Card>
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
      {v15 && <Choice label="새로운 활동도 해 보고 싶어요" active={openToNew} onPress={() => setOpenToNew(!openToNew)} />}
    </Card>}
    {hasElapsed && <T type="small">이미 지났거나 지금 제출할 수 없는 저장 시간을 삭제하고 가능한 시간을 골라 주세요.</T>}
    <Button label={label} busy={busy} disabled={!canSubmit}
      onPress={() => intent && submit({ windows, formats: selected, genders, budget: amount, consent, relationshipIntent: intent,
        ...(v15 ? { activities: activitiesSelected, openToNew } : {}),
      })} />
  </>;
}

function validConditions(complete: boolean, budget: string, v15: boolean | undefined, activities: number) {
  return complete && /^\d+$/.test(budget) && Number(budget) <= 200_000 && (!v15 || (activities >= 1 && activities <= 8));
}
