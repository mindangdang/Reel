import { useState, type ReactNode } from 'react';
import * as Linking from 'expo-linking';
import { StyleSheet, View } from 'react-native';
import { Avatar } from '@/components/photos';
import { Badge, Button, Choice, Heading, Icon, NavRow, Row, T, useColors, type IconName } from '@/components/ui';
import type { useActivityFacts } from '@/features/activity-connections/api';
import { ProgramReport } from '@/features/activity-connections/ProgramReport';
import { ParticipantBoard } from '@/features/activity-connections/ParticipantBoard';
import { DiscoveryPreview } from '@/features/people-discovery/DiscoveryPreview';
import { peopleHref } from '@/features/people-discovery/api';
import type { useProgramCommand, useProgramSummary, useSavedPrograms, useSaveProgram, ProgramCommand } from './api';
import { admissionLabel, formatLabel, memberLabel, paymentLabel, sessionTime, type ProgramDetail as Detail } from './contract';
import { ProgramPhoto } from './ProgramCard';
import { CommunityPreview } from './ExperienceConnections';

type ProgramAction = (name: ProgramCommand, extra?: Record<string, unknown>) => void;
type SavedProgram = ReturnType<typeof useSavedPrograms>['data'] extends (infer T)[] | undefined ? T | undefined : never;
type Session = Detail['sessions'][number];

export function MembershipPanel({ program, busy, action, membership: m, refundPending }: {
  program: Detail; busy: boolean; action: ProgramAction; membership: NonNullable<Detail['membership']>; refundPending: boolean;
}) {
  const [profileSettings, setProfileSettings] = useState(false);
  const [cancel, setCancel] = useState(false);
  return <Section>
    <Heading title={memberLabel[m.state]} />
    {m.payment !== 'NONE' && <T>{program.fixture ? '모의 ' : ''}{paymentLabel[m.payment]}</T>}
    {refundPending && <T>환불 확인이 끝나면 다시 신청할 수 있어요.</T>}
    {m.state === 'APPROVAL_PENDING' && <T>운영자가 신청을 검토하고 있어요. 승인되면 다음 단계를 알려드려요.</T>}
    {['REJECTED', 'CANCELLED', 'EXPIRED'].includes(m.state) &&
      <NavRow href="/experiences" title="다른 프로그램 둘러보기" icon="compass" />}
    {m.state === 'PAYMENT_PENDING' && m.payment !== 'COLLECTED' &&
      <T>{program.paymentNotice} {m.holdUntil && '예약 기한 ' + sessionTime(m.holdUntil)}</T>}
    {m.dependency === false && <T>공동 참여 조건을 확인하고 있어요. 참여가 어려우면 다른 체험을 둘러볼 수 있어요.</T>}
    {m.state === 'CANCELLED' && m.payment !== 'REFUND_PENDING' && m.dependency !== null && program.kind === 'SEASON' &&
      <Button label="상대와 별개로 이 반에 신청" variant="secondary" busy={busy} onPress={() => action('independent')} />}
    {m.state === 'CONFIRMED' && <>
      <Button label={profileSettings ? '프로필 공개 설정 접기' : '프로필 공개 설정'} variant="ghost" compact
        onPress={() => setProfileSettings(!profileSettings)} />
      {profileSettings && <>
        <T type="small">이 프로그램에서 닉네임, 사진과 소개를 다른 가입자에게 공개할 수 있어요.</T>
        <Button label={m.preview ? '내 프로필 공개 철회' : '이 프로그램에 내 프로필 공개'} variant="secondary"
          busy={busy} onPress={() => action('preview', { enabled: !m.preview })} />
        {m.preview && <DiscoveryPreview id={program.id} scope="program" open={program.available} />}
      </>}
    </>}
    {!['CANCELLED', 'EXPIRED', 'REJECTED'].includes(m.state) && (cancel ? <>
      <T>취소하면 자리를 반납합니다. 결제 확인된 금액은 환불 확인 대기로 바뀝니다.</T>
      <Button label="참가 취소 확정" variant="danger" busy={busy}
        onPress={() => { action('cancel'); setCancel(false); }} />
      <Button label="신청 유지" variant="ghost" onPress={() => setCancel(false)} />
    </> : <Button label="참가 취소" variant="ghost" onPress={() => setCancel(true)} />)}
  </Section>;
}

export function ParticipationSummary({ id, active, mayApply, summary }: {
  id: string; active: boolean; mayApply: boolean; summary: ReturnType<typeof useProgramSummary>['data'];
}) {
  const colors = useColors();
  return <Section>
    <ParticipantBoard scope="program" id={id} active={active} available={mayApply} />
    {summary && <>
      <T type="h3" accessibilityRole="header">참가 현황</T>
      <T type="h3">최근 30일 실제 활동 {summary.active30}명</T>
      <T>이번 기수 참가 확정 {summary.confirmed}명</T>
      <T type="caption" color={colors.textSecondary}>활동 회원은 최근 30일간 운영자가 참석을 확인한 현재 등록 회원이에요.</T>
      <T type="small" color={colors.textSecondary}>현재 등록 {summary.currentMembers}명 · 미확정 신청 {summary.applicants}명</T>
      <T type="small" color={colors.textSecondary}>진행자가 참석을 확인한 사람 {summary.attended}명 · 실제 참석 {summary.attendedBookings}건 / 유효 확정 예약 {summary.endedBookings}건</T>
    </>}
  </Section>;
}

export function ProgramSchedule({ program, active, dayPlan, current, activity, change }: {
  program: Detail; active: boolean; dayPlan?: Detail['sessions'][number]; current?: Detail['sessions'][number];
  activity?: NonNullable<ReturnType<typeof useActivityFacts>['data']>[number]; change: ReturnType<typeof useProgramCommand>;
}) {
  const colors = useColors();
  const m = program.membership;
  return <Section>
    <CommunityPreview cohort={program.id} />
    {active && !dayPlan && (program.available || m?.state === 'CONFIRMED') && <ProgramReport cohort={program.id} />}
    <Heading title="일정과 장소" />
    {program.sessions.length > 1 && <>
      <T>등록 일정 {program.sessions.length}회{activity?.repeat ? ' · 같은 기수에 두 번 이상 참석 ' + activity.repeat + '명' : ''}</T>
      {activity?.nextConfirmed != null && <T type="small">다음 일정의 참가 확정 명단 {activity.nextConfirmed}명</T>}
    </>}
    <T>{program.venue}</T>
    <T color={colors.textSecondary}>강사 {program.instructor} · 진행 {program.host}</T>
    {program.sessions.map((slot) => <View key={slot.id} style={[styles.session, { borderColor: colors.border }]}>
      <T type="h3">{sessionTime(slot.startsAt)}</T>
      <T>{slot.agenda} · {Math.round((Date.parse(slot.endsAt) - Date.parse(slot.startsAt)) / 60000)}분</T>
      {slot.attendance && <Badge tone="success">{slot.attendance === 'HOST' ? '진행자 참석 확인' : '내가 요청한 참석'}</Badge>}
      {m?.state === 'CONFIRMED' && !slot.attendance && slot.checkInOpen && slot.id !== current?.id &&
        <Button label="도착했어요" variant="secondary" busy={change.isPending}
          onPress={() => change.mutate({ action: 'self_attendance', body: { id: slot.id } })} />}
      {slot.attendance === 'HOST' && slot.ended && <NavRow href={sessionHref(slot.id)}
        title="이 회차 마무리" icon="edit-3" />}
    </View>)}
  </Section>;
}

export function BeforeParticipation({ program, busy, action }: { program: Detail; busy: boolean; action: ProgramAction }) {
  const [beforeChoice, setBeforeChoice] = useState(false);
  const m = program.membership;
  return <Section>
    <Row><Choice label={beforeChoice ? '사전 선택 접기' : '참가자 간 사전 선택'} active={beforeChoice}
      icon={beforeChoice ? 'chevron-up' : 'chevron-down'} onPress={() => setBeforeChoice(!beforeChoice)} /></Row>
    {beforeChoice && program.people.map((person) => <View key={person.id} style={{ gap: 7 }}>
        <Row><Avatar path={person.photo} name={person.nickname} size={46} />
          <View style={{ flex: 1 }}><T type="h3">{person.nickname}</T>{Boolean(person.bio) && <T>{person.bio}</T>}</View>
        </Row>
        {person.mutual && <Badge tone="success">서로 함께하고 싶어요</Badge>}
        {m?.state === 'CONFIRMED' && m.preview && program.kind === 'TRIAL' && program.status === 'RECRUITING' &&
          <Button label={person.nickname + (person.selected ? ' 선택 취소' : ' 함께하고 싶어요')}
            variant="secondary" busy={busy} onPress={() => action('before_choice', { peer: person.id, enabled: !person.selected })} />}
        <NavRow href={peopleHref('program', program.id, person.id)} title={person.nickname + '님과 알아가기'} icon="users" />
        {person.mutual && m?.preview && <T>이 체험은 각자 신청할 수 있어요. 두 사람의 참가가 각각 확정되면 같은 체험에 참여해요.</T>}
    </View>)}
  </Section>;
}

export function sessionHref(id: string, mode?: 'live' | 'recall') {
  return { pathname: '/experience-session/[id]' as const, params: { id, mode } };
}

export function Section({ children }: { children: ReactNode }) {
  const colors = useColors();
  return <View style={[styles.section, { borderColor: colors.border }]}>{children}</View>;
}

const styles = StyleSheet.create({
  section: { borderTopWidth: 1, paddingTop: 16, gap: 10 },
  session: { borderTopWidth: 1, paddingTop: 10, gap: 6 },
  hero: { gap: 10 },
  wrap: { flexWrap: 'wrap' },
  facts: { paddingVertical: 10, borderTopWidth: 1, borderBottomWidth: 1, gap: 7 },
  fact: { alignItems: 'flex-start' },
  factLabel: { width: 48 },
  factValue: { flex: 1, minWidth: 0, fontWeight: '700' },
  share: { alignSelf: 'flex-start' },
});

export function ProgramHero({ program, facts, main, dockAction, hasEnrollment, hasMembership, active, publicLink, saved, savedReady, save, onShare }: {
  program: Detail; facts: { label: string; text: string; icon: IconName }[]; main: ReactNode; dockAction: boolean;
  hasEnrollment: boolean; hasMembership: boolean; active: boolean; publicLink: boolean;
  saved: SavedProgram;
  savedReady: boolean; save: ReturnType<typeof useSaveProgram>; onShare: () => void;
}) {
  const colors = useColors();
  return (
    <View style={styles.hero}>
      <ProgramPhoto activity={program.activity} fixture={program.fixture} hero />
      <Row style={styles.wrap}>
        <Badge icon="calendar">{formatLabel[program.format]}</Badge>
        {program.fixture && <T type="caption" color={colors.textSecondary}>가상 예시</T>}
        <T type="small" color={colors.textSecondary}>{program.region}</T>
      </Row>
      <T type="title" accessibilityRole="header">{program.title}</T>
      <T color={colors.textSecondary}>{program.description}</T>
      <View style={[styles.facts, { borderColor: colors.border }]}>
        {facts.map(({ label, text, icon }) => <Row key={label} style={styles.fact}>
          <Icon name={icon} size={16} color={colors.textSecondary} />
          <T type="small" color={colors.textSecondary} style={styles.factLabel}>{label}</T>
          <T type="small" style={styles.factValue}>{text}</T>
        </Row>)}
      </View>
      <T type="small" color={colors.textSecondary}>별도 비용 · {program.additionalCosts || '식비·음료·장비 등 별도 비용은 참가 안내 또는 운영자에게 확인해 주세요.'}</T>
      {!dockAction && main}
      {!hasEnrollment && !hasMembership && !program.available && publicLink &&
        <NavRow href="/experiences" title="다른 프로그램 둘러보기" icon="compass" />}
      {active && !hasMembership && program.available && !program.source && !['AFTER_TRIAL', 'INVITE'].includes(program.admission) &&
        <NavRow href={{ pathname: '/activities', params: { cohort: program.id, source: 'activity_detail' } }}
          title="함께 신청하기" icon="users" />}
      {publicLink && <ProgramShareRow program={program} active={active} saved={saved}
        savedReady={savedReady} save={save} onShare={onShare} />}
    </View>
  );
}

function ProgramShareRow({ program, active, saved, savedReady, save, onShare }: {
  program: Detail; active: boolean; saved: SavedProgram; savedReady: boolean;
  save: ReturnType<typeof useSaveProgram>; onShare: () => void;
}) {
  return <Row style={[styles.wrap, styles.share]}>
    <Button label="프로그램 공유" icon="link" variant="ghost" compact onPress={() => onShare()} />
    {active && savedReady && <Button label={saved ? '저장 취소' : '활동 저장'} icon="bookmark" variant="ghost" compact busy={save.isPending}
      onPress={() => save.mutate({ id: program.id, action: saved ? 'remove' : 'save' })} />}
    {saved && <Choice label="새 기수 알림 받기" compact active={saved.notify} onPress={() => {
      if (!save.isPending) save.mutate({ id: program.id, action: 'save', notify: !saved.notify });
    }} />}
  </Row>;
}

export function TodaySection({ program, dayPlan, active, onNotice }: {
  program: Detail; dayPlan: Session; active: boolean; onNotice: (notice: string) => void;
}) {
  return <Section>
    <Heading title="오늘 일정" />
    <T>{sessionTime(dayPlan.startsAt)} · {program.venue}</T>
    <T>{program.requirements}</T>
    {program.announcement ? <T>{program.announcement}</T> : null}
    {dayPlan.attendance === 'SELF' && <T>도착을 알렸어요. 운영자의 참석 확인을 기다리고 있어요.</T>}
    {dayPlan.attendance !== 'HOST' && <T type="small">운영자가 참석을 확인하면 지금 함께하는 사람을 찾을 수 있어요.</T>}
    <T type="small">늦거나 참석이 어려우면 운영 공지와 아래 참가 취소 조건을 확인해 주세요.</T>
    {!program.fixture && <Button label="지도에서 장소 보기" icon="map-pin" variant="secondary" compact
      onPress={() => void Linking.openURL('https://www.google.com/maps/search/?api=1&query=' + encodeURIComponent(program.region + ' ' + program.venue))
        .catch(() => onNotice('지도를 열지 못했어요. 위의 장소 이름을 확인해 주세요.'))} />}
    {active && <ProgramReport cohort={program.id} />}
  </Section>;
}

export function GuideSections({ program, active, hasDayPlan }: { program: Detail; active: boolean; hasDayPlan: boolean }) {
  const dayPlan = hasDayPlan ? true : undefined;
  return <>
    {(Boolean(!dayPlan && program.announcement) || Boolean(program.partnerIntroduction)) && <Section>
      {Boolean(!dayPlan && program.announcement) && <><T type="h3">운영자 공지</T><T>{program.announcement}</T></>}
      {Boolean(program.partnerIntroduction) && <><T type="h3">{program.partnerName ?? '프로그램 운영자'}</T><T>{program.partnerIntroduction}</T></>}
    </Section>}
    <Section>
      <Heading title="참가 안내" />
      <T>{admissionLabel[program.admission]}{program.partnerName ? ' · ' + program.partnerName : ''}</T>
      <T>난이도 {program.difficulty} · 최소 {program.minimum}명 · 정원 {program.capacity}명</T>
      <T type="h3">참여 조건과 준비물</T>
      <T>{program.requirements}</T>
      <T type="h3">취소와 환불</T><T>{program.policy}</T>
      <T type="h3">안전 안내</T><T>{program.safety}</T>
      {active && <NavRow href="/settings" title="신고·차단과 안전 설정" icon="shield" />}
    </Section>
  </>;
}

