import { useLocalSearchParams } from 'expo-router';
import { useState } from 'react';
import { Brand, Empty, ErrorText, Heading, NavRow, Row, Screen, Skeleton, T } from '@/components/ui';
import { useActivityFacts, useActivityListContext } from '@/features/activity-connections/api';
import { useFriendGroup, useGroupActivities } from '@/features/friend-groups/api';
import { useIntentCatalog } from '@/features/meeting-intents/api';
import { useApp, useData } from '@/lib/api';
import { useProgramCatalog, useSavedPrograms } from './api';
import { ActivityList } from './ActivityList';
import { ActivitySearchFilters } from './ActivitySearchFilters';
import { initialFilters, activityMatcher, orderActivity, validSearchDates, type ActivitySearchFields } from './activity-search';
import { money, sessionTime, type Program } from './contract';
import type { FriendActivity } from '@/features/friend-groups/api';
import { WishForm } from './ActivityDemand';

type ActivitySearchItem = ActivitySearchFields & (
  { source: 'group'; activity: FriendActivity } |
  { source: 'program'; activity: Program }
);

export default function ProgramCatalog({ mode = 'public' }: { mode?: 'public' | 'activities' }) {
  const params = useLocalSearchParams();
  const uid = useApp((state) => state.uid);
  const initial = initialFilters(params);
  const self = useData('self');
  const publicView = mode === 'public';
  return <Screen header={!publicView} tabbed={!publicView} location={self.data?.region} pageWidth={860}>
    {publicView ? <>
      <Brand />
      <Heading title="참여할 수 있는 체험" />
      <NavRow href={self.data?.active ? '/activities' : '/onboarding'}
        title={self.data?.active ? '활동 탭 열기' : '로그인 또는 가입'} icon="arrow-right" />
    </> : <Row style={{ justifyContent: 'space-between', flexWrap: 'wrap' }}>
      <Heading title="활동" />
      <NavRow href="/experience-partners" title="공급자 신청" icon="plus" push />
    </Row>}
    <SearchResults key={JSON.stringify([uid, initial.q, initial.region, initial.max])}
      initial={initial} active={!publicView && self.data?.active === true} />
  </Screen>;
}

function SearchResults({ initial, active }: { initial: ReturnType<typeof initialFilters>; active: boolean }) {
  const [filters, setFilters] = useState(initial);
  const uid = useApp((state) => state.uid);
  const self = useData('self').data;
  const search = useSearchData({ filters, active, uid, selfNow: self?.now });
  const { visible, programs, byId, pending, error, cards } = search;
  return <>
    <ActivitySearchFilters value={filters} onChange={setFilters} canSave={active} distance={search.hasDistance} />
    {pending && <Skeleton count={2} />}
    <ErrorText error={error} retry={search.retry} />
    {!pending && <T type="small" accessibilityLiveRegion="polite">검색 결과 {visible.length}개</T>}
    {search.showEmpty && <Empty title="이 조건에 맞는 활동이 없어요" icon="search" />}
    <ActivityList programs={programs} facts={byId} active={active} detailFirst
      order={visible.map((item) => item.source + ':' + item.id)}
      groupActivities={cards.map((item) => ({
        id: item.id, title: item.title, time: item.starts[0] ? sessionTime(item.starts[0]) : undefined,
        price: item.price === undefined ? undefined : money(item.price),
        status: item.activity.state === 'CONFIRMED' ? '일정 확정' : '친구 그룹 활동',
      }))} />
    {active && Boolean(uid) && <WishForm key={uid} region={self?.region ?? ''} />}
  </>;
}

function useSearchData({ filters, active, uid, selfNow }: {
  filters: ReturnType<typeof initialFilters>; active: boolean;
  uid: string | null; selfNow?: string;
}) {
  const [openedAt] = useState(Date.now);
  const now = selfNow ? Date.parse(selfNow) : openedAt;
  const catalog = useProgramCatalog();
  const saved = useSavedPrograms(active && filters.saved);
  const taxonomy = useIntentCatalog(active ? uid ?? undefined : undefined);
  const group = useFriendGroup(active);
  const room = activeRoom(active, group.data);
  const groupActivities = useGroupActivities(room);
  const publicPrograms = filters.saved && active ? saved.data ?? [] : catalog.data ?? [];
  const local = useActivityListContext(active ? publicPrograms.map((item) => item.id) : [], []);
  const items = buildSearchItems({ publicPrograms, groupActivities: room ? groupActivities.data ?? [] : [],
    local: local.data, taxonomy: taxonomy.data, now, savedView: filters.saved && active });
  const visible = validSearchDates(filters) ? orderActivity(items.filter(activityMatcher(filters, now)), filters.sort) : [];
  const programs = visible.flatMap((item) => item.source === 'program' ? [item.activity] : []);
  const facts = useActivityFacts(programs.map(({ id }) => id));
  const byId = new Map(facts.data?.map((item) => [item.id, item]));
  const { pending, error } = searchStatus({ filters, active, saved, catalog, group, groupActivities, local });
  const retry = () => {
    void Promise.all([filters.saved ? saved.refetch() : catalog.refetch(),
      active ? group.refetch() : null, room ? groupActivities.refetch() : null, filters.nearby ? local.refetch() : null]);
  };
  return {
    visible, programs, byId, pending, error, retry,
    showEmpty: !pending && !error && !visible.length,
    cards: visible.filter((item) => item.source === 'group'),
    hasDistance: local.data?.some((item) => item.km != null) === true,
  };
}

type SearchSources = {
  publicPrograms: Program[]; groupActivities: FriendActivity[];
  local: ReturnType<typeof useActivityListContext>['data'];
  taxonomy: ReturnType<typeof useIntentCatalog>['data'];
  now: number; savedView: boolean;
};

function buildSearchItems({ publicPrograms, groupActivities, local, taxonomy, now, savedView }: SearchSources): ActivitySearchItem[] {
  const distances = new Map(local?.map((item) => [item.scope + ':' + item.id, item.km]));
  const topics = new Map(taxonomy?.activities.map((item) => [item.id, [item.label, ...item.aliases]]));
  const groupSlots = (item: FriendActivity) => item.chosen ? [item.options[item.chosen - 1]] : item.options;
  return [
    ...publicPrograms.map((activity): ActivitySearchItem => ({
      source: 'program', id: activity.id, title: activity.title, activity, size: 'large',
      topic: topics.get(activity.activity) ?? [activity.activity], region: activity.region,
      starts: [activity.nextStartsAt ?? activity.startsAt ?? ''].filter(Boolean), available: activity.available,
      price: activity.price, km: distances.get('program:' + activity.id), saved: savedView, beginner: activity.beginner,
    })),
    ...groupActivities.filter((item) =>
      item.state !== 'CANCELLED' && groupSlots(item).some((slot) => Date.parse(slot) >= now)).map((activity): ActivitySearchItem => ({
      source: 'group', id: activity.id, title: activity.title, activity, size: 'small', topic: [],
      starts: groupSlots(activity).filter((slot) => Date.parse(slot) >= now), available: activity.state === 'VOTING' && !activity.commitmentStarted,
      price: activity.budget || (activity.costNote ? undefined : 0),
    })),
  ];
}

function activeRoom(active: boolean, group: ReturnType<typeof useFriendGroup>['data']) {
  return active && group?.state === 'ACTIVE' && !group.introRequired ? group.room ?? '' : '';
}

function searchStatus({ filters, active, saved, catalog, group, groupActivities, local }: {
  filters: ReturnType<typeof initialFilters>; active: boolean;
  saved: ReturnType<typeof useSavedPrograms>; catalog: ReturnType<typeof useProgramCatalog>;
  group: ReturnType<typeof useFriendGroup>; groupActivities: ReturnType<typeof useGroupActivities>;
  local: ReturnType<typeof useActivityListContext>;
}) {
  const pending = (filters.saved ? saved.isLoading : catalog.isLoading) || active && (group.isLoading || groupActivities.isLoading
    || Boolean(filters.nearby) && local.isLoading);
  const error = catalog.error ?? saved.error ?? group.error ?? groupActivities.error ?? (filters.nearby ? local.error : null);
  return { pending, error };
}
