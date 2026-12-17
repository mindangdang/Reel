import { useLocalSearchParams } from 'expo-router';
import { useState } from 'react';
import { StyleSheet, View } from 'react-native';
import { Avatar } from '@/components/photos';
import { Badge, Button, Card, Choice, Empty, ErrorText, Field, Heading, NavRow, Row, Screen, Skeleton, T, useColors } from '@/components/ui';
import { useDiscoveryPreferences, useSaveDiscoveryPreferences } from '@/features/discovery/api';
import { InterpretDraft } from '@/features/meeting-intents/InterpretDraft';
import { useIntentCatalog } from '@/features/meeting-intents/api';
import { emptySearch } from '@/features/meeting-intents/contract';
import { lifestyleLabel } from '@/features/social-profile/lifestyle';
import { idSchema, type RpcBody } from '@/infrastructure/supabase/contracts';
import { useApp, useCommand } from '@/lib/api';
import { observeDiscoverySearch } from '@/lib/product-observation';
import { directLabel, directPurpose, peopleScope, usePeople, usePeopleSettings, usePeopleWrite, type Person, type Scope } from './api';

const labels: Record<Scope, string> = {
  friends: '실제로 만난 친구', program: '프로그램 참가자',
  attended: '함께 참석한 사람', community: '모임 구성원',
};

export default function People() {
  const params = useLocalSearchParams<{ scope?: string; scopeId?: string; personId?: string; query?: string; region?: string }>();
  const scope = peopleScope.safeParse(params.scope).data ?? 'friends';
  const scopeId = idSchema.safeParse(params.scopeId).data;
  const personId = idSchema.safeParse(params.personId).data;
  const query = typeof params.query === 'string' ? params.query.slice(0, 120) : '';
  const region = typeof params.region === 'string' ? params.region.slice(0, 60) : '';
  return <PeopleResults key={[scope, scopeId, personId, query, region].join(':')} scope={scope} scopeId={scopeId} personId={personId}
    initialQuery={query} initialRegion={region} />;
}

function PeopleResults({ scope, scopeId, personId, initialQuery, initialRegion }: {
  scope: Scope; scopeId?: string; personId?: string; initialQuery: string; initialRegion: string;
}) {
  const uid = useApp((state) => state.uid);
  const catalog = useIntentCatalog(uid ?? undefined);
  const [draft, setDraft] = useState(emptySearch);
  const [activeOnly, setActiveOnly] = useState(false);
  const [query, setQuery] = useState(initialQuery);
  const [region, setRegion] = useState(initialRegion);
  const [from, setFrom] = useState('');
  const [to, setTo] = useState('');
  const [purpose, setPurpose] = useState<keyof typeof directLabel>();
  const [filters, setFilters] = useState(Boolean(initialRegion));
  const [criteria, setCriteria] = useState<RpcBody>({ query: initialQuery, region: initialRegion });
  const [offset, setOffset] = useState(0);
  const fixedScope = scope === 'program' || scope === 'attended' || scope === 'community';
  const search = usePeople({ scope, scopeId, person: personId, ...criteria, offset }, !fixedScope || Boolean(scopeId));
  const validAge = (value: string) => !value || /^\d{2,3}$/.test(value) && Number(value) >= 19 && Number(value) <= 120;
  const valid = validAge(from) && validAge(to) && (!from || !to || Number(from) <= Number(to));
  const submit = () => {
    if (!valid) return;
    observeDiscoverySearch();
    setOffset(0);
    setCriteria({ query: query.trim(), region: region.trim(), minAge: from ? Number(from) : undefined,
      maxAge: to ? Number(to) : undefined, purpose, activeOnly });
  };
  const applyDraft = (next: typeof draft) => {
    setDraft(next);
    const words = next.activities.map((activity) =>
      'label' in activity ? activity.label : catalog.data?.activities.find((item) => item.id === activity.id)?.label).filter(Boolean);
    if (words.length > 0) setQuery(words.join(' ').slice(0, 120));
    if (next.region) setRegion(next.region);
    if (next.purpose) setPurpose(next.purpose);
    if (next.region || next.purpose) setFilters(true);
  };
  const showEmpty = (fixedScope && !scopeId) || search.data?.length === 0;
  return <Screen back pageWidth={710}>
    <Heading title={labels[scope]} />
    {!personId && <NavRow href="/people-settings" title="친구 탐색 설정" icon="sliders" />}
    {!personId && <SearchCard scope={scope} query={query} setQuery={setQuery} region={region}
      setRegion={setRegion} from={from} setFrom={setFrom} to={to} setTo={setTo}
      purpose={purpose} setPurpose={setPurpose} filters={filters} setFilters={setFilters}
      activeOnly={activeOnly} setActiveOnly={setActiveOnly} valid={valid} submit={submit} />}
    {!personId && <InterpretDraft value={draft} onChange={applyDraft} />}
    {search.isFetching && !search.data && <Skeleton count={2} />}
    <ErrorText error={search.error} retry={() => void search.refetch()} />
    {showEmpty && <Empty title="공개된 사람이 없어요" icon="users">
      <T>검색 조건을 바꿔 보세요.</T>
    </Empty>}
    {search.data?.map((person) => <PersonCard key={person.id} person={person} scope={scope} scopeId={scopeId} />)}
    <Pagination offset={offset} setOffset={setOffset} count={search.data?.length} />
  </Screen>;
}

function Pagination({ offset, setOffset, count }: {
  offset: number; setOffset: (offset: number) => void; count?: number;
}) {
  const hasNext = count === 30 && offset < 990;
  if (!(offset > 0 || hasNext)) return null;
  return <Row style={styles.wrap}>
    {offset > 0 && <Button label="이전 결과" variant="secondary" onPress={() => setOffset(offset - 30)} />}
    {hasNext && <Button label="다음 결과" variant="secondary" onPress={() => setOffset(offset + 30)} />}
  </Row>;
}

type Purpose = keyof typeof directLabel;

function SearchCard({ scope, query, setQuery, region, setRegion, from, setFrom, to, setTo,
  purpose, setPurpose, filters, setFilters, activeOnly, setActiveOnly, valid, submit }: {
  scope: Scope; query: string; setQuery: (query: string) => void;
  region: string; setRegion: (region: string) => void;
  from: string; setFrom: (from: string) => void; to: string; setTo: (to: string) => void;
  purpose?: Purpose; setPurpose: (purpose: Purpose | undefined) => void;
  filters: boolean; setFilters: (filters: boolean) => void;
  activeOnly: boolean; setActiveOnly: (activeOnly: boolean) => void;
  valid: boolean; submit: () => void;
}) {
  return <Card>
    <Field label="이름, 관심사 또는 소개" value={query} onChangeText={setQuery} maxLength={120}
      placeholder="러닝, 주말 전시, 독서" onSubmitEditing={submit} />
    <Button label={filters ? '검색 조건 닫기' : '생활권·나이·만남 목적'} icon="sliders" variant="ghost"
      onPress={() => setFilters(!filters)} />
    {filters && <>
      <Field label="생활권" value={region} onChangeText={setRegion} maxLength={60} placeholder="마포구" />
      <Row style={styles.wrap}>
        <View style={styles.input}><Field label="최소 나이" value={from} onChangeText={setFrom} keyboardType="number-pad" maxLength={3} /></View>
        <View style={styles.input}><Field label="최대 나이" value={to} onChangeText={setTo} keyboardType="number-pad" maxLength={3} /></View>
      </Row>
      <Row style={styles.wrap}>{directPurpose.options.map((entry) => <Choice key={entry} label={directLabel[entry]}
        active={purpose === entry} onPress={() => setPurpose(purpose === entry ? undefined : entry)} />)}</Row>
      {!valid && <T type="small">나이는 19~120세로 입력해 주세요.</T>}
    </>}
    {(scope === 'program' || scope === 'community') && <Choice label="최근 30일 참석자만" active={activeOnly} onPress={() => setActiveOnly(!activeOnly)} />}
    <Button label="사람 검색" icon="search" disabled={!valid} onPress={submit} />
  </Card>;
}

function PersonCard({ person, scope, scopeId }: { person: Person; scope: Scope; scopeId?: string }) {
  const colors = useColors();
  const safety = useCommand();
  const [actions, setActions] = useState(false);
  const [confirmBlock, setConfirmBlock] = useState(false);
  const [blocked, setBlocked] = useState(false);
  if (blocked) return null;
  const context = [person.age == null ? null : person.age + '세', person.region,
    person.minutes == null ? null : '대중교통 약 ' + person.minutes + '분'].filter(Boolean).join(' · ');
  return <Card style={styles.person}>
    <Row style={{ alignItems: 'center' }}>
      <Avatar name={person.nickname} path={person.photo} size={56} />
      <View style={{ flex: 1, gap: 3 }}>
        <T type="h3">{person.nickname}</T>
        {Boolean(context) && <T type="small" color={colors.textSecondary}>{context}</T>}
      </View>
      {scope === 'program' && <Badge tone="success">참가 확정</Badge>}
      {scope === 'attended' && <Badge tone="success">참석 확인</Badge>}
    </Row>
    {Boolean(person.bio) && <T>{person.bio}</T>}
    {person.interests.length > 0 && <Row style={styles.wrap}>
      {person.interests.slice(0, actions ? 12 : 4).map((label) => <Badge key={label}
        tone={person.common.includes(label) ? 'strong' : undefined}>{label}</Badge>)}
    </Row>}
    {!actions && <Button label={person.nickname + '님과 알아가기'} variant="secondary" icon="arrow-right" onPress={() => setActions(true)} />}
    {actions && <>
      {person.common.length > 0 && <T type="small">공통 관심사 {person.common.join(', ')}</T>}
      {person.lifestyle.length > 0 && <Row style={styles.wrap}>{person.lifestyle.map((entry) =>
        <Badge key={entry.key} tone={entry.common ? 'strong' : undefined}>{lifestyleLabel(entry.key, entry.value)}</Badge>)}</Row>}
      {person.direct.length > 0 && <NavRow title="둘이서 활동 제안" icon="calendar"
        subtitle={person.direct.map((item) => directLabel[item]).join(', ')}
        href={{ pathname: '/direct-proposal', params: { personId: person.id, scope, scopeId } }} />}
      <NavRow title="함께할 프로그램 추천" icon="compass" href={{ pathname: '/activities',
        params: { peer: person.id, scope, scopeId } }} />
      <Row style={styles.wrap}>
        <NavRow title="신고" icon="flag" href={{ pathname: '/report', params: { userId: person.id } }} />
        <Button label={confirmBlock ? '차단 확인' : '차단'} variant="ghost" compact busy={safety.isPending}
          onPress={() => confirmBlock ? safety.mutate({ action: 'block', body: { userId: person.id } }, {
            onSuccess: () => setBlocked(true),
          }) : setConfirmBlock(true)} />
        <Button label="닫기" variant="ghost" compact onPress={() => { setActions(false); setConfirmBlock(false); }} />
      </Row>
      <ErrorText error={safety.error} />
    </>}
  </Card>;
}

export function PeopleSettings() {
  const uid = useApp((state) => state.uid);
  const query = usePeopleSettings();
  const write = usePeopleWrite();
  const current = query.data;
  return <Screen back pageWidth={630}>
    <Heading title="1:1 제안과 프로필 공개" />
    {query.isPending && <Skeleton />}
    <ErrorText error={query.error ?? write.error} retry={() => void query.refetch()} />
    <DiscoveryPreferenceSettings key={uid} />
    {current && <Card>
      <T type="h3">받고 싶은 1:1 제안</T>
      <T>발견에 내 프로필을 공개한 경우, 선택한 목적으로만 제안을 받아요. 약속은 내가 조건을 수락하면 확정돼요.</T>
      <Row style={styles.wrap}>{directPurpose.options.map((entry) => <Choice key={entry} label={directLabel[entry]}
        active={current.direct.includes(entry)} onPress={() => {
          if (!write.isPending) write.mutate({ action: 'save_settings', body: { ...current, direct: current.direct.includes(entry)
            ? current.direct.filter((item) => item !== entry) : [...current.direct, entry] } });
        }} />)}</Row>
      <NavRow href="/settings?section=privacy" title="개인정보 및 안전" icon="shield" />
      <T type="h3">공개와 구성 집계</T>
      {([['showAge', '검색 결과에 내 나이 표시'], ['aggregateAge', '프로그램 구성에 내 연령대 집계 허용'],
        ['aggregateGender', '프로그램 구성에 내 성별 집계 허용']] as const).map(([key, label]) =>
        <Choice key={key} label={label} active={current[key]} onPress={() => {
          if (!write.isPending) write.mutate({ action: 'save_settings', body: { ...current, [key]: !current[key] } });
        }} />)}
    </Card>}
    {write.isSuccess && <T accessibilityLiveRegion="polite">공개 설정을 저장했어요.</T>}
  </Screen>;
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
  return <Card>
    <T type="h3">친구 탐색 범위</T>
    <T type="small">새 친구 탐색과 초대에서 적용하는 범위예요.</T>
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
  </Card>;
}

const styles = StyleSheet.create({
  wrap: { flexWrap: 'wrap', gap: 8 },
  input: { minWidth: 122, flexGrow: 1, flexBasis: 122 },
  person: { gap: 12 },
});
