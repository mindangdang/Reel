import { useState } from 'react';
import { StyleSheet, View } from 'react-native';
import { Button, Choice, ErrorText, Field, NavRow, Row, Skeleton, T } from '@/components/ui';
import { useProgramSummary } from '@/features/experience-programs/api';
import { CompositionSummary, useCommunityActivity } from '@/features/people-discovery/DiscoveryPreview';
import { peopleHref } from '@/features/people-discovery/api';
import { conversationHref, useParticipantBoard, type ActivityScope } from './api';

import { CandidateActions, CandidateGrid } from './ParticipantCandidates';

const filters = [
  ['all', '전체'], ['peers', '비슷한 나이'], ['common', '공통 관심사'], ['new', '첫 참여'],
  ['met', '만났던 사람'], ['confirmed', '이번 회차 확정'], ['saved', '저장'],
] as const;
const pageSize = 8;

type AgeRange = { minAge?: number; maxAge?: number };
const ageOptions = [
  { label: '나이 제한 없음' }, { label: '19–24세', minAge: 19, maxAge: 24 },
  { label: '25–29세', minAge: 25, maxAge: 29 }, { label: '30–39세', minAge: 30, maxAge: 39 },
  { label: '40세 이상', minAge: 40 },
];

function ageLabel(range?: AgeRange) {
  if (range?.minAge && range.maxAge) return range.minAge + '–' + range.maxAge + '세';
  if (range?.minAge) return range.minAge + '세 이상';
  if (range?.maxAge) return range.maxAge + '세 이하';
  return '전체';
}

export function ParticipantBoard({ scope, id, active = true, available = true, inline = false }: {
  scope: ActivityScope; id: string; active?: boolean; available?: boolean; inline?: boolean;
}) {
  const board = useBoardState({ scope, id, active, inline });
  const { full, filtered, people } = board;
  return <View style={styles.board}>
    <T type="h3" accessibilityRole="header">{full ? '공개 참가자 둘러보기' : '참가자 정보판'}</T>
    {!active && <T type="small">로그인하면 공개에 동의한 참가자를 볼 수 있어요.</T>}
    <BoardSummary board={board} scope={scope} />
    {active && board.query.isPending && <Skeleton count={1} />}
    <ErrorText error={board.query.error} retry={() => void board.query.refetch()} />
    {board.data?.open === false && <T type="small">가입 전 참가자 공개가 열려 있지 않아요.</T>}
    {board.data?.open && <>
      <Row style={styles.wrap}>
        <T type="small">공개 동의 {board.data.publicCount}명</T>
        {full && <Button label="참가자 요약" compact variant="ghost" onPress={board.switchMode} />}
      </Row>
      {!full && people.length > 0 && <T type="small" style={styles.strong}>{filtered ? '조건에 맞는 참가자' : '추천 참가자'}</T>}
      {full && <BoardFilters board={board} scope={scope} />}
      <BoardPeople board={board} scope={scope} id={id} available={available} inline={inline} />
    </>}
    {active && !inline && scope === 'program' && <NavRow href={peopleHref(scope, id)} title="이 프로그램에서 사람 찾기" icon="users" />}
  </View>;
}

function BoardPeople({ board, scope, id, available, inline }: {
  board: BoardState; scope: ActivityScope; id: string; available: boolean; inline: boolean;
}) {
  const { full, filter, ages, filtered, people, person, selected, select, offset, more } = board;
  const emptyText = filter === 'saved' ? '이 활동에서 저장한 참가자가 없어요.'
    : full || filtered ? '이 조건에서 볼 수 있는 참가자가 없어요.' : '추천할 공개 참가자가 아직 없어요.';
  return <>
    {(full || filtered) && <T type="small" accessibilityLiveRegion="polite">
      {filters.find(([value]) => value === filter)?.[1]} · 나이 {ageLabel(ages)} · {people.length}명 표시
    </T>}
    {people.length > 0 ? <CandidateGrid people={people} select={select} selected={selected} /> :
      <T type="small">{emptyText}</T>}
    {person && <CandidateActions key={person.id} person={person} id={id} scope={scope} available={available} />}
    {full && (offset > 0 || more) && <Row style={styles.wrap}>
      {offset > 0 && <Button label="이전 참가자" variant="secondary" compact onPress={() => board.page(-pageSize)} />}
      {more && <Button label="다음 참가자" variant="secondary" compact onPress={() => board.page(pageSize)} />}
    </Row>}
    {!full && <Button label="전체 참가자" variant="secondary" compact icon="users" onPress={board.switchMode} />}
    {!inline && <NavRow href={conversationHref(scope, id)} title="참여 전 활동 대화" icon="message-circle" />}
  </>;
}

function useBoardState({ scope, id, active, inline }: {
  scope: ActivityScope; id: string; active: boolean; inline: boolean;
}) {
  const [full, setFull] = useState(false);
  const [filter, setFilter] = useState('all');
  const [offset, setOffset] = useState(0);
  const [selected, select] = useState<string>();
  const [extra, setExtra] = useState(false);
  const [ageMenu, setAgeMenu] = useState(false);
  const [customAge, setCustomAge] = useState(false);
  const [min, setMin] = useState('');
  const [max, setMax] = useState('');
  const [ages, setAges] = useState<AgeRange>();
  const program = useProgramSummary(id, scope === 'program' && !full && (active || !inline));
  const community = useCommunityActivity(id, scope === 'community' && active && !full);
  const summary = scope === 'program' ? program : community;
  const invalidAges = [min, max].some((age) => age !== '' && (!/^\d+$/.test(age) || +age < 19 || +age > 120))
    || Boolean(min && max && +min > +max);
  const filtered = filter !== 'all' || ages !== undefined;
  const query = useParticipantBoard(scope, id, filter === 'saved' ? 'all' : filter, full ? offset : 0, active, ages);
  const data = query.error ? undefined : query.data;
  const total = program.data?.currentMembers ?? data?.facts?.confirmed;
  const demoComposition = data?.demoComposition;
  const { people, more } = visiblePeople({ data, filter, full, filtered, offset });
  const person = people.find((candidate) => candidate.id === selected);
  function chooseFilter(value: string) {
    setFilter(value);
    setOffset(0);
    select(undefined);
    if (value === 'saved') {
      setAges(undefined);
      setAgeMenu(false);
      setCustomAge(false);
      setMin('');
      setMax('');
    }
  }
  function applyAge(value?: AgeRange) {
    setAges(value?.minAge || value?.maxAge ? value : undefined);
    setOffset(0);
    select(undefined);
    setAgeMenu(false);
    setCustomAge(false);
    setMin(value?.minAge?.toString() ?? '');
    setMax(value?.maxAge?.toString() ?? '');
  }
  function switchMode() {
    setFull(!full);
    setOffset(0);
    select(undefined);
    setExtra(false);
    setAgeMenu(false);
    setCustomAge(false);
    setMin(ages?.minAge?.toString() ?? '');
    setMax(ages?.maxAge?.toString() ?? '');
  }

  function page(delta: number) {
    setOffset(offset + delta);
    select(undefined);
  }
  return { full, filter, offset, selected, select, extra, setExtra, ageMenu, setAgeMenu,
    customAge, setCustomAge, min, setMin, max, setMax, ages, summary, invalidAges, filtered,
    query, data, total, demoComposition, people, more, person, chooseFilter, applyAge, switchMode, page };
}

function visiblePeople({ data, filter, full, filtered, offset }: {
  data: ReturnType<typeof useParticipantBoard>['data'] | undefined;
  filter: string; full: boolean; filtered: boolean; offset: number;
}) {
  const matching = filter === 'saved' ? data?.saved.slice(full ? offset : 0, (full ? offset : 0) + pageSize) : data?.people;
  const source = full ? matching : filtered ? matching?.slice(0, 4) : data?.recommended;
  const people = Array.from(new Map(source?.map((candidate) => [candidate.id, candidate])).values());
  const more = filter === 'saved' ? (data?.saved.length ?? 0) > offset + pageSize
    : data?.more && offset + pageSize <= 300;
  return { people, more };
}

type BoardState = ReturnType<typeof useBoardState>;

function BoardSummary({ board, scope }: { board: BoardState; scope: ActivityScope }) {
  const { full, total, demoComposition, summary } = board;
  return <>
    {!full && scope === 'program' && total !== undefined && <T type="small">전체 참가자 {total}명</T>}
    {!full && demoComposition && total ? <>
      <T type="small">성별 · {demoComposition.genders.map(({ label, count }) => label + ' ' + count + '명 (' + Math.round(count / total * 100) + '%)').join(' · ')}</T>
      <T type="small">연령대 · {demoComposition.ages.map(({ label, count }) => label + ' ' + count + '명 (' + Math.round(count / total * 100) + '%)').join(' · ')}</T>
    </> : !full && summary.data && <CompositionSummary ageDistribution={summary.data.ageDistribution} genderDistribution={summary.data.genderDistribution} />}
    {!full && <ErrorText error={summary.error} retry={() => void summary.refetch()} />}
  </>;
}

function BoardFilters({ board, scope }: { board: BoardState; scope: ActivityScope }) {
  const { filter, ages, extra, setExtra, ageMenu, setAgeMenu, chooseFilter } = board;
  return <>
    <Row style={styles.wrap}>{filters.slice(0, 3).map(([value, label]) =>
      <Choice compact key={value} label={label} active={filter === value} onPress={() => chooseFilter(value)} />)}</Row>
    <Row style={styles.wrap}>
      {filter !== 'saved' && <Choice compact label={'나이: ' + ageLabel(ages)} active={ageMenu} icon={ageMenu ? 'chevron-up' : 'chevron-down'}
        onPress={() => setAgeMenu(!ageMenu)} />}
      <Choice compact label={extra ? '추가 필터 접기' : '추가 필터'} active={extra} icon="sliders" onPress={() => setExtra(!extra)} />
    </Row>
    {extra && <Row style={styles.wrap}>{filters.slice(3).filter(([value]) => value !== 'confirmed' || scope === 'program')
      .map(([value, label]) => <Choice compact key={value} label={label} active={filter === value} onPress={() => chooseFilter(value)} />)}</Row>}
    {ageMenu && <AgeMenu board={board} />}
  </>;
}

function AgeMenu({ board }: { board: BoardState }) {
  const { ages, customAge, setCustomAge, min, setMin, max, setMax, invalidAges, applyAge } = board;
  return <View style={styles.board}>
    <Row style={styles.wrap}>{ageOptions.map(({ label, ...range }) =>
      <Choice compact key={label} label={label} active={ages?.minAge === range.minAge && ages?.maxAge === range.maxAge}
        onPress={() => applyAge(range)} />)}
      <Choice compact label="직접 설정" active={customAge} onPress={() => setCustomAge(!customAge)} />
    </Row>
    {customAge && <View style={styles.ageFields}>
      <Row style={styles.wrap}>
        <Field label="최소 공개 나이" value={min} onChangeText={setMin} maxLength={3} keyboardType="number-pad" style={styles.ageField} />
        <Field label="최대 공개 나이" value={max} onChangeText={setMax} maxLength={3} keyboardType="number-pad" style={styles.ageField} />
      </Row>
      <Button label="나이 범위 적용" compact variant="secondary" disabled={invalidAges} onPress={() =>
        applyAge({ minAge: min ? +min : undefined, maxAge: max ? +max : undefined })} />
      {invalidAges && <T type="small">19세부터 120세 사이의 범위를 입력해 주세요.</T>}
    </View>}
  </View>;
}

const styles = StyleSheet.create({
  board: { gap: 10 },
  strong: { fontWeight: '700' },
  wrap: { flexWrap: 'wrap', gap: 7 },
  ageFields: { gap: 8, alignItems: 'flex-start' },
  ageField: { width: 100, minHeight: 44, paddingVertical: 8 },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  tile: { borderRadius: 12, borderWidth: 1, minWidth: 0, maxWidth: 146, padding: 6, gap: 3, alignItems: 'flex-start' },
});
