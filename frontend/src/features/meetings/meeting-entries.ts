import type { Href } from 'expo-router';
import type { useMyPrograms } from '@/features/experience-programs/api';
import { experienceHref, memberLabel, paymentLabel } from '@/features/experience-programs/contract';
import type { useGroupActivities } from '@/features/friend-groups/api';
import type { useJointRequests } from '@/features/joint-experiences/api';
import { invitationLabels, lightningLabels, type useLightningList } from '@/features/lightning-meetings/api';
import { activityLabels } from '@/features/meeting-intents/api';
import { statusLabels, type useProposals } from '@/features/meeting-proposals/api';
import type { useData } from '@/lib/api';
import { mockMode } from '@/lib/config';
import { depositLabels, meetingLabels } from '@/lib/format';
import { paymentStateLabel } from '@/lib/pilot-payment';
import type { useMyActivityFacts } from './my-activities-api';
import { meetingActions } from './state';

export const sections = [
  ['action', '응답 필요'], ['pending', '진행 중'], ['upcoming', '참가 예정'], ['history', '지난 활동'],
] as const;
export type Section = (typeof sections)[number][0];
export type Entry = {
  key: string; title: string; category: string; label: string; time?: string | null;
  section: Section; href?: Href; payment?: string; joint?: boolean;
};

const groupHref = (id: string) => ({ pathname: '/group-activity/[id]' as const, params: { id } });
const proposalHref = (id: string) => ({ pathname: '/meeting-proposal/[id]' as const, params: { id } });
export const jointHref = { pathname: '/social', params: { section: 'requests', request: 'joint' } } as const;
const jointStatus = {
  PENDING: '공동 참여 응답 대기', ACCEPTED: '개별 참가 조건 확인 중', CONFIRMED: '공동 참여 확정',
  DECLINED: '공동 참여 거절', WITHDRAWN: '공동 참여 철회', UNAVAILABLE: '공동 참여 종료',
} as const;
const attendance = (attended: boolean) => attended ? '참가 완료' : '종료 · 참석 기록 없음';
const legacyAttendance = (state?: string) => state === 'NO_SHOW' ? '미참석'
  : state === 'REVIEW' ? '참석 검토 중' : attendance(state === 'CHECKED_IN');
const ownPayment = (state: string | null) => state && Object.hasOwn(paymentStateLabel, state)
  ? (mockMode ? '모의 ' : '') + paymentStateLabel[state as keyof typeof paymentStateLabel] : undefined;


// One builder per data source normalizes rows into Entry; the screen only
// wires queries, ordering, and section rendering. Builder order matters:
// later sources skip keys already claimed by earlier ones.
type RegularMeeting = NonNullable<ReturnType<typeof useData<'meetings'>>['data']>[number];
type ActivityFacts = NonNullable<ReturnType<typeof useMyActivityFacts>['data']>;
type LegacyFact = ActivityFacts['legacy'][number];
type AppointmentFact = ActivityFacts['appointments'][number];
type ProgramFact = ActivityFacts['programs'][number];
type GroupActivity = NonNullable<ReturnType<typeof useGroupActivities>['data']>[number];
type Proposal = NonNullable<ReturnType<typeof useProposals>['data']>[number];
type Lightning = NonNullable<ReturnType<typeof useLightningList>['data']>[number];
type MyProgram = NonNullable<ReturnType<typeof useMyPrograms>['data']>[number];
type JointRequest = NonNullable<ReturnType<typeof useJointRequests>['data']>[number];

type MeetingEntrySources = {
  uid: string | null; room: string; now: string;
  regular?: RegularMeeting[]; facts?: ActivityFacts; activities?: GroupActivity[];
  proposals?: Proposal[]; lightning?: Lightning[]; programs?: MyProgram[]; joint?: JointRequest[];
};

export function buildMeetingEntries(sources: MeetingEntrySources): Entry[] {
  const entries: Entry[] = [];
  addRegularMeetings(entries, sources.regular, sources.uid);
  addLegacyFacts(entries, sources.facts?.legacy);
  addAppointments(entries, sources.facts?.appointments, sources.room);
  addGroupActivities(entries, sources.activities, sources.now);
  addProposals(entries, sources.proposals, sources.facts?.appointments);
  addLightning(entries, sources.lightning);
  addPrograms(entries, sources.programs, sources.facts?.programs, sources.joint);
  addJointRequests(entries, sources.joint, sources.now);
  return entries;
}

function addRegularMeetings(entries: Entry[], items: RegularMeeting[] | undefined, uid: string | null) {
  for (const item of items ?? []) {
    const { me, checkin, canDeposit } = meetingActions(item, uid);
    const ended = Boolean(item.closedAt) || ['CLOSED', 'CANCELLED'].includes(item.status);
    const voted = item.candidates.some((candidate) => candidate.voted);
    if (!me && item.proposer !== uid && !voted && (ended || item.status !== 'VOTING' && !canDeposit)) continue;
    const cancelled = item.status === 'CANCELLED' || me?.state === 'CANCELLED';
    const checkinReady = checkin && item.canCheckIn;
    const actionable = checkinReady || canDeposit || item.status === 'VOTING' && !voted;
    entries.push({ key: 'legacy:' + item.id, title: item.title, category: '그룹 약속',
      section: regularSection(item, ended || cancelled, actionable),
      label: regularLabel(item, cancelled, ended, checkinReady, me?.state),
      time: item.startsAt, payment: item.myDeposit ? depositLabels[item.myDeposit] : undefined,
      href: checkinReady ? { pathname: '/checkin', params: { id: item.id, from: 'meetings' } }
        : { pathname: '/meeting/[id]', params: { id: item.id } } });
  }
}

function regularSection(item: RegularMeeting, history: boolean, actionable: boolean): Section {
  if (history) return 'history';
  if (actionable) return 'action';
  return item.status === 'VOTING' || item.status === 'FUNDING' ? 'pending' : 'upcoming';
}

function regularLabel(item: RegularMeeting, cancelled: boolean, ended: boolean, checkinReady: boolean, state?: string) {
  if (cancelled) return '취소';
  if (ended) return legacyAttendance(state);
  return checkinReady ? 'GPS 체크인 가능' : meetingLabels[item.status];
}

function addLegacyFacts(entries: Entry[], items: LegacyFact[] | undefined) {
  for (const item of items ?? []) {
    if (entries.some((entry) => entry.key === 'legacy:' + item.id)) continue;
    const cancelled = item.status === 'CANCELLED' || item.state === 'CANCELLED';
    entries.push({ key: 'legacy:' + item.id, title: item.title, category: '그룹 약속',
      section: item.ended || cancelled ? 'history' : 'pending', time: item.startsAt,
      label: cancelled ? '취소' : item.ended ? legacyAttendance(item.state) : meetingLabels[item.status],
      payment: item.deposit ? depositLabels[item.deposit] : undefined, href: item.deposit ? '/settings?section=deposits' : undefined });
  }
}

function addAppointments(entries: Entry[], items: AppointmentFact[] | undefined, room: string) {
  for (const item of items ?? []) {
    const ended = ['COMPLETED', 'CANCELLED', 'EXPIRED', 'INVALIDATED'].includes(item.status) || item.state === 'WITHDRAWN';
    const direct = item.kind === 'direct';
    const actionable = item.canCheckIn || item.canDeposit || (direct && item.status === 'PROPOSED' && item.state === 'INVITED');
    const label = appointmentLabel(item);
    entries.push({ key: (direct ? 'proposal:' : 'group:') + item.id,
      title: item.title, category: direct ? '만남 제안' : '그룹 약속', time: item.startsAt, label,
      section: appointmentSection(item, ended, actionable),
      payment: ownPayment(item.deposit), href: appointmentHref(item, direct, room) });
  }
}

function appointmentLabel(item: AppointmentFact) {
  if (item.state === 'WITHDRAWN') return '참가 철회';
  if (item.status === 'COMPLETED') return attendance(item.attended);
  if (item.canCheckIn) return 'GPS 체크인 가능';
  return item.canDeposit ? '보증금 예치 필요' : statusLabels[item.status];
}

function addGroupActivities(entries: Entry[], items: GroupActivity[] | undefined, now: string) {
  for (const item of items ?? []) {
    if (item.commitmentStarted || entries.some((entry) => entry.key === 'group:' + item.id)) continue;
    const { time, expired, ended } = groupActivityTiming(item, now);
    if (ended && !item.mine && !item.confirmed && !item.choices.length) continue;
    entries.push({ key: 'group:' + item.id, title: item.title, category: '그룹 활동', time, href: groupHref(item.id),
      section: groupActivitySection(item, ended), label: groupActivityLabel(item, ended, expired) });
  }
}

function appointmentSection(item: AppointmentFact, ended: boolean, actionable: boolean): Section {
  if (ended) return 'history';
  if (actionable) return 'action';
  return item.status === 'CONFIRMED' && item.state === 'JOINED' ? 'upcoming' : 'pending';
}

function appointmentHref(item: AppointmentFact, direct: boolean, room: string) {
  if (direct) return proposalHref(item.id);
  return room || item.deposit ? groupHref(item.id) : undefined;
}

function groupActivityTiming(item: GroupActivity, now: string) {
  const time = item.chosen === null ? item.options[0] : item.options[item.chosen - 1];
  const expired = Boolean(item.state === 'VOTING' && now
    && item.options.every((option) => Date.parse(option) <= Date.parse(now)));
  const elapsed = item.state === 'CONFIRMED'
    && Boolean(now && time && Date.parse(now) >= Date.parse(time) + item.minutes * 60_000);
  return { time, expired, ended: item.state === 'CANCELLED' || expired || elapsed };
}

function groupActivitySection(item: GroupActivity, ended: boolean): Section {
  if (ended) return 'history';
  if (item.state === 'VOTING') return item.choices.length ? 'pending' : 'action';
  return item.confirmed ? 'upcoming' : 'action';
}

const attendanceLabels = { SELF: '참석 확인 중', ABSENT: '미참석', DISPUTED: '참석 검토 중' } as const;

function groupActivityLabel(item: GroupActivity, ended: boolean, expired: boolean) {
  if (item.state === 'CANCELLED') return '취소';
  if (expired) return '투표 만료';
  if (ended) {
    return item.attendance && item.attendance in attendanceLabels
      ? attendanceLabels[item.attendance as keyof typeof attendanceLabels]
      : attendance(item.attendance === 'PEER');
  }
  if (item.state === 'VOTING') return '일정 투표';
  return item.confirmed ? '참가 확정' : '참가 확인 필요';
}

function addProposals(entries: Entry[], items: Proposal[] | undefined, appointments: AppointmentFact[] | undefined) {
  for (const item of items ?? []) {
    if (appointments?.some((entry) => entry.proposal === item.id)) continue;
    const ended = ['COMPLETED', 'CANCELLED', 'EXPIRED', 'INVALIDATED'].includes(item.status) || item.myStatus === 'WITHDRAWN';
    entries.push({ key: 'proposal:' + item.id, title: item.activityLabel, category: '만남 제안', time: item.startsAt,
      section: ended ? 'history' : item.canCheckIn || item.myStatus === 'INVITED' || item.status === 'CONSENT_PENDING' && !item.myConsent
        ? 'action' : item.status === 'CONFIRMED' ? 'upcoming' : 'pending',
      label: item.myStatus === 'WITHDRAWN' ? '참가 철회' : item.status === 'COMPLETED' ? attendance(item.checkedIn) : statusLabels[item.status],
      payment: ownPayment(item.myDeposit), href: proposalHref(item.id) });
  }
}

function addLightning(entries: Entry[], items: Lightning[] | undefined) {
  for (const item of items ?? []) {
    const responseEnded = item.myStatus === 'EXPIRED' || item.myStatus === 'DECLINED' || item.myStatus === 'WITHDRAWN';
    const elapsed = item.status === 'CONFIRMED' && Date.parse(item.startsAt) + 7 * 86_400_000 <= Date.parse(item.now);
    const ended = responseEnded || elapsed || ['COMPLETED', 'CANCELLED', 'EXPIRED'].includes(item.status);
    entries.push({ key: 'lightning:' + item.id, title: activityLabels[item.activity], category: '번개약속', time: item.startsAt,
      section: ended ? 'history' : item.status === 'CONFIRMED' ? 'upcoming' : item.myStatus === 'INVITED' ? 'action' : 'pending',
      label: responseEnded ? invitationLabels[item.myStatus!] : item.status === 'COMPLETED' || elapsed
        ? attendance(item.status === 'COMPLETED' && item.affirmed) : lightningLabels[item.status],
      href: { pathname: '/lightning/[id]', params: { id: item.id } } });
  }
}

function addPrograms(entries: Entry[], items: MyProgram[] | undefined, programFacts: ProgramFact[] | undefined, joint: JointRequest[] | undefined) {
  for (const item of items ?? []) {
    const fact = programFacts?.find((entry) => entry.id === item.id);
    const ended = Boolean(fact?.ended) || item.status === 'COMPLETED';
    const appClosed = ['CANCELLED', 'EXPIRED', 'REJECTED'].includes(item.membershipState);
    const requests = joint?.filter((request) => request.cohort === item.id);
    const link = requests?.find((request) => ['PENDING', 'ACCEPTED', 'CONFIRMED'].includes(request.state)) ?? requests?.[0];
    const action = item.membershipState === 'OFFERED' || item.membershipState === 'WAITING_TERMS' || link?.incoming && link.state === 'PENDING';
    entries.push({ key: 'program:' + item.id, title: item.title, category: '프로그램', time: item.nextStartsAt ?? item.startsAt,
      section: programSection(item, ended || item.status === 'CANCELLED' || appClosed, Boolean(action)),
      label: programLabel(item, ended, appClosed, fact),
      href: experienceHref(item.id), joint: Boolean(link),
      payment: fact && fact.payment !== 'NONE' ? paymentLabel[fact.payment] : undefined });
  }
}

function programSection(item: MyProgram, history: boolean, action: boolean): Section {
  if (history) return 'history';
  if (action) return 'action';
  return item.membershipState === 'CONFIRMED' ? 'upcoming' : 'pending';
}

function programLabel(item: MyProgram, ended: boolean, appClosed: boolean, fact: ProgramFact | undefined) {
  if (item.status === 'CANCELLED') return '운영 취소';
  if (appClosed) return memberLabel[item.membershipState];
  if (ended) return fact ? attendance(fact.attended) : '종료';
  return memberLabel[item.membershipState];
}

function addJointRequests(entries: Entry[], items: JointRequest[] | undefined, now: string) {
  for (const item of items ?? []) {
    const active = ['PENDING', 'ACCEPTED', 'CONFIRMED'].includes(item.state);
    if (entries.some((entry) => entry.key === 'program:' + item.cohort)) continue;
    const ended = !active || item.state === 'CONFIRMED' && Boolean(item.startsAt && now && Date.parse(item.startsAt) < Date.parse(now));
    entries.push({ key: 'joint:' + item.id, title: item.title, category: '공동 참여', time: item.startsAt,
      section: ended ? 'history' : item.state === 'CONFIRMED' ? 'upcoming' : item.incoming && item.state === 'PENDING' ? 'action' : 'pending',
      label: ended && item.state === 'CONFIRMED' ? '공동 참여 일정 경과' : jointStatus[item.state], href: jointHref });
  }
}
