import * as Linking from 'expo-linking';
import { router, useLocalSearchParams } from 'expo-router';
import { useEffect, useRef, useState } from 'react';
import { Share, useWindowDimensions } from 'react-native';
import { distanceLabel, useActivityFacts, useActivityListContext } from '@/features/activity-connections/api';
import { SocialPod } from '@/features/activity-connections/SocialPod';
import { Button, Empty, ErrorText, NavRow, Screen, Skeleton, T, type IconName } from '@/components/ui';
import { useApp, useData } from '@/lib/api';
import { observeProgramDetail } from '@/lib/product-observation';
import { useProgramCommand, useProgramDetails, useProgramSummary, useSavedPrograms, useSaveProgram, type ProgramCommand } from './api';
import { memberLabel, money, programId, sessionTime, type ProgramDetail as Detail } from './contract';
import { nextSessionMinutes } from './availability';
import { programStatus } from './ProgramCard';
import { ProgramExchange } from './ProgramExchange';
import { BeforeParticipation, GuideSections, MembershipPanel, ParticipationSummary, ProgramHero, ProgramSchedule, Section, TodaySection, sessionHref } from './ProgramDetailSections';
import { GroupParticipation } from './ProgramGroupParticipation';

export default function ProgramDetail() {
  const { id = '', source, friendRoom } = useLocalSearchParams<{ id?: string; source?: string; friendRoom?: string }>();
  const self = useData('self');
  const uid = useApp((state) => state.uid);
  const query = useProgramDetails(id);
  if (!query.data) return <Screen back pageWidth={700}>
    {programId.safeParse(id).success && query.isPending ? <Skeleton count={3} /> : query.error
      ? <ErrorText error={query.error} retry={() => void query.refetch()} />
      : <Empty title="공개되지 않은 프로그램이에요" icon="calendar"><NavRow href="/experiences" title="다른 체험 보기" icon="compass" /></Empty>}
  </Screen>;
  return <Details key={uid + ':' + id} program={query.data} active={self.data?.active === true} shared={source === 'share'} friendRoom={friendRoom} />;
}

function Details({ program, active, shared, friendRoom }: { program: Detail; active: boolean; shared: boolean; friendRoom?: string }) {
  const change = useProgramCommand();
  const mobile = useWindowDimensions().width < 700;
  const [podOpen, setPodOpen] = useState(false);
  const [notice, setNotice] = useState('');
  const m = program.membership;
  const summary = useProgramSummary(program.id, true);
  const activity = useActivityFacts([program.id]).data?.[0];
  const local = useActivityListContext([program.id], []).data?.[0];
  const observed = useRef(false);
  const publicLink = !program.source && program.admission !== 'INVITE';
  const savedList = useSavedPrograms(active && publicLink);
  const save = useSaveProgram();
  const saved = savedList.data?.find(({ id }) => id === program.id);
  useEffect(() => {
    if (!publicLink || observed.current) return;
    observed.current = true;
    observeProgramDetail(program.id, shared);
  }, [program.id, publicLink, shared]);
  const action = (name: ProgramCommand, extra = {}) => {
    setNotice('');
    change.mutate({ action: name, body: { id: program.id, version: program.version, ...extra } }, {
      onSuccess: () => setNotice(name === 'before_choice' ? '내 선택을 저장했어요.' : '변경 내용을 저장했어요.'),
    });
  };
  const { refundPending, mayApply, mayAccept } = programEligibility(program, m);
  const enrollment = enrollmentButton({ program, active, shared, membership: m, mayApply, mayAccept,
    busy: change.isPending, action });

  const { current, dayPlan, latest, mayCheckIn, live } = programSessions(program, m);
  const main = enrollment ?? mainButton({ mayCheckIn, dayPlan, live, latest, active, membership: m,
    podOpen, onTogglePod: () => setPodOpen(!podOpen), change });

  const facts = programFacts(program, m, local);

  const dockAction = mobile && Boolean(enrollment || mayCheckIn || live || latest);
  return <Screen back pageWidth={750} dock={dockAction ? main : undefined}>
    <ProgramHero program={program} facts={facts} main={main} dockAction={dockAction}
      hasEnrollment={Boolean(enrollment)} hasMembership={Boolean(m)} active={active} publicLink={publicLink}
      saved={saved} savedReady={Boolean(savedList.data)} save={save}
      onShare={() => void shareProgram(program, setNotice)} />
    <ProgramBody program={program} active={active} publicLink={publicLink} friendRoom={friendRoom}
      mayApply={mayApply} notice={notice} error={change.error ?? save.error ?? (active && publicLink ? savedList.error : undefined)}
      membership={m} refundPending={refundPending} change={change} action={action}
      summary={summary.data} activity={activity} current={current} dayPlan={dayPlan} latest={latest}
      podOpen={podOpen} onTogglePod={() => setPodOpen(!podOpen)} onNotice={setNotice} />
  </Screen>;
}


type Membership = Detail['membership'];
type Session = Detail['sessions'][number];
type ProgramAction = (name: ProgramCommand, extra?: Record<string, unknown>) => void;

function programSessions(program: Detail, m: Membership) {
  const current = program.sessions.find((slot) => !slot.ended && slot.checkInOpen);
  const dayPlan = m?.state === 'CONFIRMED' ? current : undefined;
  const latest = program.sessions.filter((slot) => slot.ended && slot.attendance === 'HOST').at(-1);
  const mayCheckIn = Boolean(dayPlan && !dayPlan.attendance);
  const live = dayPlan?.started && dayPlan.attendance === 'HOST' ? dayPlan : undefined;
  return { current, dayPlan, latest, mayCheckIn, live };
}

function programEligibility(program: Detail, m: Membership) {
  const refundPending = m?.payment === 'REFUND_PENDING';
  const mayApply = program.available && !refundPending
    && (!m || ['CANCELLED', 'EXPIRED', 'WAITING_TERMS', 'REJECTED'].includes(m.state));
  const mayAccept = ['AFTER_TRIAL', 'INVITE'].includes(program.admission) && program.status === 'RECRUITING'
    && !refundPending && Boolean(m && (m.state === 'OFFERED' || m.state === 'WAITING_TERMS'));
  return { refundPending, mayApply, mayAccept };
}

async function shareProgram(program: Detail, setNotice: (notice: string) => void) {
  const path = '/experiences/' + program.id + '?source=share';
  const url = globalThis.location?.origin ? new URL(path, globalThis.location.origin).href : undefined;
  try {
    if (url && globalThis.navigator?.clipboard) {
      await globalThis.navigator.clipboard.writeText(url);
      setNotice('프로그램 링크를 복사했어요.');
    } else if (url) setNotice(url);
    else {
      const origin = process.env.EXPO_PUBLIC_EXPERIENCE_WEB_ORIGIN;
      const link = origin?.startsWith('https://') ? new URL(path, origin).href : Linking.createURL(path);
      await Share.share({ message: program.title + '\n' + link });
    }
  } catch {
    setNotice(url ?? '프로그램 주소를 복사하지 못했어요.');
  }
}

function ProgramBody({ program, active, publicLink, friendRoom, mayApply, notice, error, membership: m,
  refundPending, change, action, summary, activity, current, dayPlan, latest, podOpen, onTogglePod, onNotice }: {
  program: Detail; active: boolean; publicLink: boolean; friendRoom?: string; mayApply: boolean;
  notice: string; error: unknown; membership: Membership; refundPending: boolean;
  change: ReturnType<typeof useProgramCommand>; action: ProgramAction;
  summary: ReturnType<typeof useProgramSummary>['data'];
  activity: NonNullable<ReturnType<typeof useActivityFacts>['data']>[number] | undefined;
  current?: Session; dayPlan?: Session; latest?: Session;
  podOpen: boolean; onTogglePod: () => void; onNotice: (notice: string) => void;
}) {
  const confirmed = active && m?.state === 'CONFIRMED';
  return <>
    {active && publicLink && <GroupParticipation program={program} room={friendRoom} mayApply={mayApply} />}
    <ProgramExchange id={program.id} />
    {Boolean(notice) && <T selectable accessibilityLiveRegion="polite">{notice}</T>}
    <ErrorText error={error} />
    <PodSection program={program} active={active} confirmed={confirmed} current={current} dayPlan={dayPlan}
      latest={latest} podOpen={podOpen} onTogglePod={onTogglePod} onNotice={onNotice} />
    {m && <MembershipPanel program={program} membership={m} refundPending={refundPending} busy={change.isPending} action={action} />}
    <ParticipationSummary id={program.id} active={active} mayApply={mayApply} summary={summary} />
    <ProgramSchedule program={program} active={active} dayPlan={dayPlan} current={current} activity={activity} change={change} />
    <GuideSections program={program} active={active} hasDayPlan={Boolean(dayPlan)} />
    {confirmed && m?.preview && program.people.length > 0 &&
      <BeforeParticipation program={program} busy={change.isPending} action={action} />}
  </>;
}

function PodSection({ program, active, confirmed, current, dayPlan, latest, podOpen, onTogglePod, onNotice }: {
  program: Detail; active: boolean; confirmed: boolean; current?: Session; dayPlan?: Session; latest?: Session;
  podOpen: boolean; onTogglePod: () => void; onNotice: (notice: string) => void;
}) {
  return <>
    {confirmed && latest && !current && <Button label={podOpen ? '조 안내 접기' : '다음 일정 조 확인'}
      variant="secondary" compact onPress={onTogglePod} />}
    {dayPlan && <TodaySection program={program} dayPlan={dayPlan} active={active} onNotice={onNotice} />}
    {confirmed && (podOpen || current) && <Section><SocialPod cohort={program.id} /></Section>}
  </>;
}

function programFacts(program: Detail, m: Membership, local: { km: number | null; mock: boolean } | undefined) {
  const nextStart = program.nextStartsAt ?? program.startsAt;
  const duration = nextSessionMinutes(program);
  const place = local?.km == null ? program.venue : program.venue + ' · ' + distanceLabel(local.km, local.mock);
  const facts: { label: string; text: string; icon: IconName }[] = [
    { label: '일정', text: nextStart ? sessionTime(nextStart) + (duration ? ' · ' + Math.round(duration) + '분' : '') : '일정 미정', icon: 'calendar' },
    { label: '장소', text: place, icon: 'map-pin' },
    { label: '참가비', text: [program.fixture ? '모의' : '', money(program.price), program.sessions.length > 1 ? '· ' + program.sessions.length + '회 일정' : ''].filter(Boolean).join(' '), icon: 'credit-card' },
    { label: '상태', text: m ? memberLabel[m.state] : programStatus(program), icon: 'info' },
  ];
  return facts;
}

function enrollmentButton({ program, active, shared, membership: m, mayApply, mayAccept, busy, action }: {
  program: Detail; active: boolean; shared: boolean; membership: Membership;
  mayApply: boolean; mayAccept: boolean; busy: boolean; action: ProgramAction;
}) {
  if (!active && program.available) {
    return <Button label="로그인하고 신청하기" icon="arrow-right" onPress={() => router.push({ pathname: '/onboarding',
      params: { experience: program.id, source: shared ? 'share' : undefined } })} />;
  }
  if (active && !program.source && program.admission !== 'INVITE' && mayApply) {
    return <Button label={m?.state === 'WAITING_TERMS' ? '변경된 조건에 동의하고 신청' : '혼자 신청하기'} icon="arrow-right"
      busy={busy} onPress={() => action('apply')} />;
  }
  if (mayAccept) {
    return <Button label={program.admission === 'INVITE' ? '조건에 동의하고 초대 수락' : '조건에 동의하고 후속 반 참여'} icon="check-circle"
      busy={busy} onPress={() => action('accept')} />;
  }
  return undefined;
}

function mainButton({ mayCheckIn, dayPlan, live, latest, active, membership: m, podOpen, onTogglePod, change }: {
  mayCheckIn: boolean; dayPlan?: Session; live?: Session; latest?: Session; active: boolean;
  membership: Membership; podOpen: boolean; onTogglePod: () => void;
  change: ReturnType<typeof useProgramCommand>;
}) {
  if (mayCheckIn && dayPlan) {
    return <Button label="도착했어요" icon="map-pin" busy={change.isPending}
      onPress={() => change.mutate({ action: 'self_attendance', body: { id: dayPlan.id } })} />;
  }
  if (live) return <Button label="지금 함께하는 사람 찾기" icon="search" onPress={() => router.push(sessionHref(live.id, 'live'))} />;
  if (latest) return <Button label="그때 만났던 사람 찾기" icon="search" onPress={() => router.push(sessionHref(latest.id, 'recall'))} />;
  if (active && m?.state === 'CONFIRMED') {
    return <Button label={podOpen ? '조 안내 접기' : '미리 인사 나누기'} icon="message-circle" onPress={onTogglePod} />;
  }
  return undefined;
}

