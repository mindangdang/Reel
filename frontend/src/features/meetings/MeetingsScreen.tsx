import { Card, Empty, ErrorText, Heading, NavRow, Screen, Skeleton, T } from '@/components/ui';
import { useMyPrograms } from '@/features/experience-programs/api';
import { sessionTime } from '@/features/experience-programs/contract';
import { useFriendGroup, useGroupActivities } from '@/features/friend-groups/api';
import { useJointRequests } from '@/features/joint-experiences/api';
import { useLightningList } from '@/features/lightning-meetings/api';
import { useProposals } from '@/features/meeting-proposals/api';
import { useApp, useData } from '@/lib/api';
import { buildMeetingEntries, jointHref, sections, type Entry } from './meeting-entries';
import { useMyActivityFacts } from './my-activities-api';

export function MeetingsScreen({ history = false }: { history?: boolean }) {
  const uid = useApp((state) => state.uid);
  const self = useData('self');
  const regular = useData('meetings', {}, true, 15000);
  const lightning = useLightningList(uid ?? undefined);
  const proposals = useProposals();
  const programs = useMyPrograms();
  const joint = useJointRequests();
  const facts = useMyActivityFacts();
  const group = useFriendGroup();
  const room = group.data?.state === 'ACTIVE' && !group.data.introRequired ? group.data.room ?? '' : '';
  const activities = useGroupActivities(room);
  const now = self.data?.now ?? '';
  const queries = [self, regular, lightning, proposals, programs, joint, facts, group, activities];
  const error = queries.find((query) => query.error)?.error;
  const pending = queries.some((query) => query.isLoading);
  const entries = buildMeetingEntries({ uid, room, now, regular: regular.data, facts: facts.data,
    activities: activities.data, proposals: proposals.data, lightning: lightning.data,
    programs: programs.data, joint: joint.data });
  const selected = entries.filter((entry) => (entry.section === 'history') === history);
  const ordered = selected.sort((a, b) => {
    const left = a.time ? Date.parse(a.time) : Infinity;
    const right = b.time ? Date.parse(b.time) : Infinity;
    return (history ? right - left : left - right) || a.key.localeCompare(b.key);
  });
  return <Screen back pageWidth={720}>
    <Heading title={history ? '활동 이력' : '신청 상황'} />
    {pending && !ordered.length && <Skeleton count={2} />}
    {error && <ErrorText error={error} retry={() => { for (const query of queries) if (query.error) void query.refetch(); }} />}
    {sections.map(([section, title]) => {
      const rows = ordered.filter((item) => item.section === section);
      return rows.length > 0 && <Card key={section}>
        <Heading title={title} />
        {rows.map((item) => <EntryRow key={item.key} item={item} />)}
      </Card>;
    })}
    {!pending && !error && !ordered.length && <Empty icon="calendar" title={history ? '아직 지난 활동이 없어요' : '진행 중인 신청이 없어요'}>
      <NavRow href="/activities" title="활동 둘러보기" icon="compass" push />
    </Empty>}
  </Screen>;
}

function EntryRow({ item }: { item: Entry }) {
  const subtitle = [item.category, item.label, item.time ? sessionTime(item.time) : '일정 미정', item.payment].filter(Boolean).join(' · ');
  return <>
    {item.href ? <NavRow href={item.href} title={item.title} subtitle={subtitle} icon="calendar" push />
      : <><T type="h3">{item.title}</T><T type="small">{subtitle}</T></>}
    {item.joint && <NavRow href={jointHref} title="연결된 공동 참여 요청" icon="users" push />}
  </>;
}
