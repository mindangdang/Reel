import { router } from 'expo-router';
import { useEffect, useState } from 'react';
import { Button, Card, Choice, Empty, ErrorText, Heading, NavRow, Row, Screen, Skeleton, T } from '@/components/ui';
import { EligiblePeerPicker } from '@/features/activity-connections/EligiblePeerPicker';
import { useActivityListContext, useMatchedFriends } from '@/features/activity-connections/api';
import { useSavedPrograms } from '@/features/experience-programs/api';
import { ActivitySearchFilters } from '@/features/experience-programs/ActivitySearchFilters';
import { activityMatcher, dayBoundary, initialFilters, orderActivity, validSearchDates } from '@/features/experience-programs/activity-search';
import { experienceHref, money, sessionTime } from '@/features/experience-programs/contract';
import { useFriendGroup, useFriendWallet, useGroupProgramCost } from '@/features/friend-groups/api';
import { useMutualPeer } from '@/features/experience-programs/connections-api';
import { peopleScope, usePeople } from '@/features/people-discovery/api';
import { useData } from '@/lib/api';
import { observeSocialEngagement, type SocialSource } from '@/lib/product-observation';
import { jointModes, useJointRecommendations, useJointWrite } from './api';

const modeLabel = { PREFERRED: '각자 참가 가능', REQUIRED: '둘이 함께할 때만 참가' };
type JointContext = { peer?: string; scope?: string; scopeId?: string; cohort?: string; source?: SocialSource };

export function JointExperience(context: JointContext) {
  const { peer, cohort, source = cohort ? 'activity_detail' : 'home' } = context;
  if (!peer && cohort) return <Screen back tabbed pageWidth={860}>
    <EligiblePeerPicker intent="joint" cohort={cohort} choose={(partner) => router.setParams({
      peer: partner.id, scope: partner.scope, scopeId: partner.scopeId, source,
    })} />
  </Screen>;
  return <JointExperienceContent {...context} source={source} />;
}

function JointExperienceContent({ peer, scope: scopeName, scopeId, cohort, source }: JointContext & { source: SocialSource }) {
  const peerState = useJointPeer({ peer, scopeName, scopeId });
  const { selected, wallet, cost, scope, groupScope, context } = peerState;
  const [filters, setFilters] = useState(() => initialFilters());
  const [preferNew, setPreferNew] = useState(false);
  const [openedAt] = useState(Date.now);
  const clock = useData('self').data?.now;
  const now = clock ? Date.parse(clock) : openedAt;
  const [proposal, setProposal] = useState(cohort);
  const canCompose = Boolean(selected);
  useEffect(() => {
    if (proposal && canCompose) observeSocialEngagement('joint_composer_opened', source, undefined, cohort ? 'activity' : 'person');
  }, [proposal, source, cohort, canCompose]);
  const [mode, setMode] = useState<typeof jointModes[number]>('PREFERRED');
  const { candidates, local, saved, visible, pending } = useJointCandidates({
    context, cohort, scope, filters, preferNew, selected: canCompose, now, peerState });
  const write = useJointWrite();
  const error = firstJointError({ peerState, candidates, write, saved, local, nearby: filters.nearby });
  return <Screen back tabbed pageWidth={860}>
    <Heading title={cohort ? "함께 신청하기" : "함께할 활동 고르기"}
      subtitle={selected ? selected.nickname + (cohort ? '님과 공동 참여 조건을 확인해요.' : '님과 함께할 활동을 골라요.') : undefined} />
    <ErrorText error={error} />
    <JointSearchControls selected={canCompose} cohort={cohort} scope={scope} preferNew={preferNew}
      onTogglePreferNew={() => setPreferNew(!preferNew)} filters={filters} setFilters={setFilters}
      distance={local.data?.some((item) => item.km != null) === true}
      pending={pending} visibleCount={visible.length} />
    {selected && !write.isSuccess && <JointCandidateList visible={visible} proposal={proposal}
      mode={mode} setMode={setMode} groupScope={groupScope} cost={cost} balance={wallet.data?.balance}
      busy={write.isPending}
      onOpen={(result) => { setProposal(result.program.id); write.reset(); }}
      onSend={(result) => write.mutate({ action: 'request', body: { ...context, cohort: result.program.id,
        version: result.version, mode: result.recipientRegistered ? 'PREFERRED' : mode, source,
        entry: cohort ? 'activity' : 'person' } }, { onSuccess: () => setProposal(undefined) })} />}
    {write.isSuccess && <T accessibilityLiveRegion="polite">공동 참여 제안을 보냈어요.</T>}
    <NavRow href={{ pathname: '/social', params: { section: 'requests', request: 'joint' } }} title="보내고 받은 공동 참여" icon="mail" />
    {!selected && peerState.peerMissing &&
      <Empty title="함께할 상대를 다시 골라 주세요" icon="users" />}
  </Screen>;
}

function firstJointError({ peerState, candidates, write, saved, local, nearby }: {
  peerState: JointPeer; candidates: ReturnType<typeof useJointRecommendations>;
  write: ReturnType<typeof useJointWrite>; saved: ReturnType<typeof useSavedPrograms>;
  local: ReturnType<typeof useActivityListContext>; nearby?: string;
}) {
  const { person, mutual, group, wallet, friends, estimateError } = peerState;
  return person.error ?? mutual.error ?? candidates.error ?? write.error ?? group.error ??
    estimateError ?? wallet.error ?? friends.error ?? saved.error ?? (nearby ? local.error : null);
}

function JointSearchControls({ selected, cohort, scope, preferNew, onTogglePreferNew, filters, setFilters,
  distance, pending, visibleCount }: {
  selected: boolean; cohort?: string; scope: string; preferNew: boolean; onTogglePreferNew: () => void;
  filters: ReturnType<typeof initialFilters>; setFilters: (filters: ReturnType<typeof initialFilters>) => void;
  distance: boolean; pending: boolean; visibleCount: number;
}) {
  const searching = selected && !cohort;
  return <>
    {searching && scope === 'friends' && <Choice label="친구와 새로운 활동 먼저" icon="compass"
      active={preferNew} onPress={onTogglePreferNew} />}
    {searching && <ActivitySearchFilters value={filters} onChange={setFilters} canSave distance={distance} />}
    {pending && <Skeleton />}
    {searching && !pending && <T type="small" accessibilityLiveRegion="polite">검색 결과 {visibleCount}개</T>}
    {selected && !pending && visibleCount === 0 && <Empty title="조건에 맞는 모집이 없어요" icon="calendar">
      <NavRow href="/activities" title="전체 활동 보기" icon="compass" />
    </Empty>}
  </>;
}

function JointCandidateList({ visible, proposal, mode, setMode, groupScope, cost, balance, busy, onOpen, onSend }: {
  visible: { result: JointResult }[]; proposal?: string; mode: typeof jointModes[number];
  setMode: (mode: typeof jointModes[number]) => void; groupScope: boolean;
  cost: number | null | undefined; balance?: number; busy: boolean;
  onOpen: (result: JointResult) => void; onSend: (result: JointResult) => void;
}) {
  return <>{visible.map(({ result }) => <JointCandidateCard key={result.program.id}
    result={result} open={proposal === result.program.id} mode={mode} setMode={setMode}
    groupScope={groupScope} cost={cost} balance={balance} busy={busy}
    onOpen={() => onOpen(result)} onSend={() => onSend(result)} />)}</>;
}

function useJointPeer({ peer, scopeName, scopeId }: { peer?: string; scopeName?: string; scopeId?: string }) {
  const recall = scopeName === 'recall';
  const groupScope = scopeName === 'friend_group';
  const matchedScope = scopeName === 'matched';
  const group = useFriendGroup(groupScope);
  const wallet = useFriendWallet(groupScope);
  const scope = peopleScope.safeParse(scopeName).data ?? 'friends';
  const estimate = useGroupProgramCost(groupScope ? scopeId ?? '' : '', peer ?? '');
  const cost = estimate.data;
  const person = usePeople({ person: peer, scope, scopeId }, Boolean(peer) && !recall && !groupScope && !matchedScope);
  const mutual = useMutualPeer(recall ? scopeId : undefined, peer);
  const friends = useMatchedFriends(matchedScope);
  const selected = selectJointPeer({ peer, scopeId, recall, groupScope, matchedScope, group, person, mutual, friends });
  const context = { peer, scope: groupScope ? 'friend_group' : recall ? 'recall' : matchedScope ? 'matched' : scope, scopeId };
  const peerMissing = jointPeerMissing({ groupScope, matchedScope, group, person, mutual, friends });
  return { selected, group, wallet, cost, person, mutual, friends, scope, groupScope, matchedScope,
    context, peerMissing, estimateError: estimate.error };
}

function jointPeerMissing({ groupScope, matchedScope, group, person, mutual, friends }: {
  groupScope: boolean; matchedScope: boolean; group: ReturnType<typeof useFriendGroup>;
  person: ReturnType<typeof usePeople>; mutual: ReturnType<typeof useMutualPeer>;
  friends: ReturnType<typeof useMatchedFriends>;
}) {
  return person.data?.length === 0 || mutual.data === null
    || groupScope && group.isFetched || matchedScope && friends.isFetched;
}

function selectJointPeer({ peer, scopeId, recall, groupScope, matchedScope, group, person, mutual, friends }: {
  peer?: string; scopeId?: string; recall: boolean; groupScope: boolean; matchedScope: boolean;
  group: ReturnType<typeof useFriendGroup>; person: ReturnType<typeof usePeople>;
  mutual: ReturnType<typeof useMutualPeer>; friends: ReturnType<typeof useMatchedFriends>;
}) {
  if (groupScope) {
    const groupPeer = !group.isError && group.data?.state === 'ACTIVE' && !group.data.introRequired
      && group.data.room === scopeId ? group.data.members.find((m) => m.id === peer && m.receive) : undefined;
    return groupPeer ? { nickname: groupPeer.name } : undefined;
  }
  if (recall) return mutual.isError ? undefined : mutual.data;
  if (matchedScope) {
    return !friends.isError && friends.data?.find((friend) => friend.id === peer
      && friend.introductionId === scopeId && friend.jointAllowed) || undefined;
  }
  return person.isError ? undefined : person.data?.[0];
}

type JointPeer = ReturnType<typeof useJointPeer>;

function useJointCandidates({ context, cohort, scope, filters, preferNew, selected, now, peerState }: {
  context: JointPeer['context']; cohort?: string; scope: string;
  filters: ReturnType<typeof initialFilters>; preferNew: boolean; selected: boolean; now: number;
  peerState: JointPeer;
}) {
  const validDates = validSearchDates(filters);
  const region = filters.region.trim();
  const budget = filters.max ? Number(filters.max) : undefined;
  const dateReady = validDates && [filters.from, filters.to].every((field) => !field || field.length === 10);
  const candidates = useJointRecommendations({ ...context, cohort, region: region || undefined,
    budget: budget !== undefined && budget <= 10_000_000 ? budget : undefined,
    from: dateReady ? dayBoundary(filters.from) : undefined, to: dateReady ? dayBoundary(filters.to, true) : undefined,
    preferNew: scope === 'friends' && preferNew,
  }, selected);
  const local = useActivityListContext(candidates.data?.map(({ program }) => program.id) ?? [], []);
  const saved = useSavedPrograms(filters.saved);
  const distanceById = new Map(local.data?.map((item) => [item.id, item.km]));
  const savedIds = new Set(saved.data?.map(({ id }) => id));
  const visible = visibleJointCandidates({ results: candidates.data, filters, now, distanceById, savedIds, validDates });
  const pending = jointCandidatesPending({ peerState, candidates, filters, saved, local });
  return { candidates, local, saved, visible, pending };
}

function jointCandidatesPending({ peerState, candidates, filters, saved, local }: {
  peerState: JointPeer; candidates: ReturnType<typeof useJointRecommendations>;
  filters: ReturnType<typeof initialFilters>; saved: ReturnType<typeof useSavedPrograms>;
  local: ReturnType<typeof useActivityListContext>;
}) {
  const { person, mutual, group, friends, groupScope, matchedScope } = peerState;
  return person.isLoading || mutual.isLoading || candidates.isFetching || groupScope && group.isPending ||
    matchedScope && friends.isLoading || filters.saved && saved.isLoading || Boolean(filters.nearby) && local.isLoading;
}

function visibleJointCandidates({ results, filters, now, distanceById, savedIds, validDates }: {
  results: JointResult[] | undefined; filters: ReturnType<typeof initialFilters>; now: number;
  distanceById: Map<string, number | null>; savedIds: Set<string>; validDates: boolean;
}) {
  if (!validDates) return [];
  const matches = activityMatcher(filters, now);
  return orderActivity((results ?? []).map((result) => ({
    result, id: result.program.id, title: result.program.title, size: 'large' as const, topic: [result.program.activity],
    region: result.program.region, price: result.program.price, km: distanceById.get(result.program.id), saved: savedIds.has(result.program.id),
    starts: [result.program.nextStartsAt ?? result.program.startsAt ?? ''].filter(Boolean), available: result.program.available,
    beginner: result.program.beginner,
  })).filter(matches), filters.sort);
}

type JointResult = NonNullable<ReturnType<typeof useJointRecommendations>['data']>[number];

function JointCandidateCard({ result, open, mode, setMode, groupScope, cost, balance, busy, onOpen, onSend }: {
  result: JointResult; open: boolean; mode: typeof jointModes[number];
  setMode: (mode: typeof jointModes[number]) => void; groupScope: boolean;
  cost: number | null | undefined; balance?: number; busy: boolean;
  onOpen: () => void; onSend: () => void;
}) {
  const { program, venue, reason, recipientRegistered } = result;
  return <Card>
      <NavRow href={experienceHref(program.id)} title={program.title} icon="calendar"
        subtitle={(program.startsAt ? sessionTime(program.startsAt) + ' · ' : '') + venue + ' · 1인 ' + money(program.price)} />
      <T>{reason} 두 사람의 일정, 이동과 비용은 응답 전에 확인해 주세요.</T>
      {open ? <JointProposalForm recipientRegistered={recipientRegistered} mode={mode} setMode={setMode}
          groupScope={groupScope} cost={cost} balance={balance} busy={busy} onSend={onSend} />
        : <Button label="활동 같이할래요?" variant="secondary" onPress={onOpen} />}
  </Card>;
}

function JointProposalForm({ recipientRegistered, mode, setMode, groupScope, cost, balance, busy, onSend }: {
  recipientRegistered: boolean; mode: typeof jointModes[number];
  setMode: (mode: typeof jointModes[number]) => void; groupScope: boolean;
  cost: number | null | undefined; balance?: number; busy: boolean; onSend: () => void;
}) {
  const note = recipientRegistered ? '내 신청 조건을 확인하고, 상대는 확정된 자리를 유지해요.'
    : mode === 'REQUIRED' ? '두 사람의 참가 조건이 모두 충족돼야 확정돼요.' : '승인과 수납은 각자 진행해요.';
  return <>
    {!recipientRegistered && <Row style={{ flexWrap: 'wrap' }}>{jointModes.map((option) => <Choice key={option} label={modeLabel[option]}
      active={mode === option} onPress={() => setMode(option)} />)}</Row>}
    <T type="small">{note}</T>
    {groupScope && cost != null && cost > 0 && <T type="small">보유 {balance ?? 0}C · 제안 비용 {cost}C</T>}
    {(!groupScope || cost === 0) && <T type="small">공동 참여 제안 무료</T>}
    <T type="small">요청을 수락한 뒤 각자가 참가 조건을 확인하고 결제해요.</T>
    <Button label={'같이하자고 제안 보내기' + (groupScope && cost ? ' · ' + cost + 'C' : '')}
      disabled={groupScope && (cost == null || (balance ?? 0) < cost)} busy={busy} onPress={onSend} />
  </>;
}
