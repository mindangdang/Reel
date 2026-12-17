import { useLocalSearchParams } from 'expo-router';
import { useEffect, useRef, useState } from 'react';
import { Linking, View } from 'react-native';
import { Badge, Button, Card, Empty, ErrorText, Field, Heading, Row, Screen, Skeleton, T, useColors } from '@/components/ui';
import { activityBudget, useActivity, useExperienceFlags, useExperienceWrite } from '@/features/activities/api';
import { useData } from '@/lib/api';
import { mockMode } from '@/lib/config';
import { dateLabel } from '@/lib/format';

export default function ActivityDetail() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const detail = useActivity(id);
  const activity = detail.data;
  const flags = useExperienceFlags();
  const self = useData('self');
  const groups = useData('groups', {}, Boolean(activity));
  const write = useExperienceWrite('experience_catalog_write');
  const markViewed = write.mutate;
  const viewed = useRef<string>(undefined);
  const [showGroups, setShowGroups] = useState(false);
  const [showReport, setShowReport] = useState(false);
  const [reason, setReason] = useState('');
  const [message, setMessage] = useState('');
  const colors = useColors();
  useEffect(() => {
    if (!activity || viewed.current === activity.id) return;
    viewed.current = activity.id;
    markViewed({ action: 'view', body: { id: activity.id } });
  }, [activity, markViewed]);
  if (detail.error) return <Screen back><ErrorText error={detail.error} retry={() => void detail.refetch()} /></Screen>;
  if (detail.isFetching && !activity) return <Screen back><Skeleton count={2} /></Screen>;
  if (!activity) return <Screen back><Empty title="지금 열 수 없는 놀거리예요" icon="compass" /></Screen>;
  const current = activity;
  function change(action: string, data = {}, success?: string) {
    setMessage('');
    write.mutate({ action, body: { ...data, id: current.id } }, { onSuccess: () => {
      if (success) setMessage(success);
      if (action === 'report') { setReason(''); setShowReport(false); }
    } });
  }
  async function openSource(url: string) {
    try { await Linking.openURL(url); } catch { setMessage('링크를 열지 못했어요. 잠시 후 다시 시도해 주세요.'); }
  }
  const eligibleGroups = groups.data?.filter((group) => ['ACTIVE', 'MEETING_SCHEDULED', 'VERIFIED'].includes(group.status)) ?? [];
  const canPublish = mockMode && flags.data?.activity_matching && self.data?.acceptingInvites;
  const showInterest = mockMode && flags.data?.activity_matching
    && (self.data?.acceptingInvites || activity.publicInterest) && activity.saved;
  return <Screen back pageWidth={650}>
    <Row style={{ flexWrap: 'wrap' }}><Badge>{activity.kind === 'EVENT' ? '행사' : '활동 레시피'}</Badge>
      {activity.fixture && <Badge icon="info">개발 예시</Badge>}</Row>
    <Heading title={activity.title} subtitle={activity.summary} />
    <ActivityInfoCard activity={activity} openSource={openSource} />
    <ActivityStepsCard activity={activity} />
    <Button label={activity.saved ? '저장 해제' : '위시리스트에 저장'} icon="bookmark" busy={write.isPending} onPress={() => change(activity.saved ? 'unsave' : 'save')} />
    {canPublish && !activity.saved ? <View style={{ gap: 5 }}>
      <T type="small" color={colors.textSecondary}>위시리스트 저장은 기본으로 나만 볼 수 있어요.</T>
      <Button label="친구에게 공개하고 저장" variant="secondary" icon="users" busy={write.isPending}
        onPress={() => change('save', { publicInterest: true }, '공개 위시리스트에 저장했어요.')} />
    </View> : null}
    {showInterest && <Card>
      <T type="h3">이 활동의 초대 받기</T>
      <T color={colors.textSecondary}>저장은 비공개예요. 관심을 공개하면 조건이 맞는 친구의 이 활동 추천 목록에 보여요.</T>
      <Button label={activity.publicInterest ? '관심 공개 끄기' : '관심 공개에 동의'} variant="secondary" busy={write.isPending}
        onPress={() => change('interest', { enabled: !activity.publicInterest })} />
    </Card>}
    <Button label="내 그룹에 공유하기" variant="secondary" icon="send" onPress={() => setShowGroups((value) => !value)} />
    {showGroups && <ShareGroupsCard groups={groups} eligibleGroups={eligibleGroups}
      busy={write.isPending} change={change} />}
    <SourceCard activity={activity} openSource={openSource} showReport={showReport}
      toggleReport={() => setShowReport((value) => !value)} reason={reason} setReason={setReason}
      busy={write.isPending} change={change} />
    <ErrorText error={write.error} />
    {message ? <T accessibilityLiveRegion="polite">{message}</T> : null}
  </Screen>;
}

type Activity = NonNullable<ReturnType<typeof useActivity>['data']>;
type ActivityChange = (action: string, data?: Record<string, unknown>, success?: string) => void;

function ActivityInfoCard({ activity, openSource }: {
  activity: Activity; openSource: (url: string) => Promise<void>;
}) {
  const colors = useColors();
  return <Card>
    <T type="h3">활동 정보</T>
    <T>{activity.region} · {activity.place}</T>
    {activity.address ? <T color={colors.textSecondary}>{activity.address}</T> : null}
    <T>{activityBudget(activity)} · {activity.duration}분 · {activity.minPeople}~{activity.maxPeople}명</T>
    <T>{activity.indoors ? '실내' : '야외'} · {activity.season} · {activity.reservation ? '예약 필요' : '별도 예약 없음'}</T>
    {activity.startsAt ? <T>{dateLabel(activity.startsAt)} ~ {dateLabel(activity.endsAt)}</T> : null}
    {activity.hours ? <T>{activity.hours}</T> : null}
    {activity.bookingUrl ? <Button label="예약 사이트 열기" variant="secondary" icon="external-link" onPress={() => void openSource(activity.bookingUrl!)} /> : null}
  </Card>;
}

function ActivityStepsCard({ activity }: { activity: Activity }) {
  return <>
    {activity.steps.length > 0 && <Card><T type="h3">함께하는 순서</T>
      {activity.steps.map((step, index) => <T key={index}>{index + 1}. {step}</T>)}
      {activity.supplies.length > 0 && <T>준비물 · {activity.supplies.join(', ')}</T>}
      {activity.roles.length > 0 && <T>나눠 맡을 일 · {activity.roles.join(', ')}</T>}
    </Card>}
    {activity.alternative || activity.firstMeetingTip || activity.safety ? <Card>
      <T type="h3">가기 전에</T>
      {activity.firstMeetingTip ? <T>첫 만남 · {activity.firstMeetingTip}</T> : null}
      {activity.alternative ? <T>대안 · {activity.alternative}</T> : null}
      {activity.safety ? <T>안전 · {activity.safety}</T> : null}
    </Card> : null}
  </>;
}

function ShareGroupsCard({ groups, eligibleGroups, busy, change }: {
  groups: ReturnType<typeof useData<'groups'>>;
  eligibleGroups: NonNullable<ReturnType<typeof useData<'groups'>>['data']>;
  busy: boolean; change: ActivityChange;
}) {
  return <Card>
    {groups.isPending ? <Skeleton /> : groups.error ? <ErrorText error={groups.error} /> :
      eligibleGroups.length ? eligibleGroups.map((group) => <Button key={group.id} label={group.name} icon="users" variant="ghost" busy={busy}
        onPress={() => change('share', { groupId: group.id }, '그룹 채팅에 공유했어요.')} />) : <T>공유할 활성 그룹이 없어요.</T>}
  </Card>;
}

function SourceCard({ activity, openSource, showReport, toggleReport, reason, setReason, busy, change }: {
  activity: Activity; openSource: (url: string) => Promise<void>; showReport: boolean;
  toggleReport: () => void; reason: string; setReason: (reason: string) => void;
  busy: boolean; change: ActivityChange;
}) {
  const colors = useColors();
  return <Card><T type="small" color={colors.textSecondary}>출처 · {activity.source}{activity.verifiedAt ? ` · 확인 ${dateLabel(activity.verifiedAt)}` : ''}</T>
    {activity.sourceUrl ? <Button label="공식 출처 열기" variant="ghost" icon="external-link" onPress={() => void openSource(activity.sourceUrl!)} /> : null}
    <Button label="잘못된 정보 신고" variant="ghost" icon="flag" onPress={toggleReport} />
    {showReport && <View style={{ gap: 8 }}>
      <Field label="잘못된 정보" value={reason} onChangeText={setReason} maxLength={300} multiline />
      <Button label="신고 보내기" variant="secondary" disabled={!reason.trim()} busy={busy} onPress={() => change('report', { reason }, '신고를 접수했어요.')} />
    </View>}
  </Card>;
}
