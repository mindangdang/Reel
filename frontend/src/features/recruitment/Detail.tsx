import { useLocalSearchParams } from 'expo-router';
import { StyleSheet, View } from 'react-native';
import { Badge, Button, Card, Empty, ErrorText, Heading, Icon, NavRow, Row, Screen, Skeleton, T, useColors, type IconName } from '@/components/ui';
import { ProgramPhoto } from '@/features/experience-programs/ProgramCard';
import { frequencyLabels } from '@/features/meeting-intents/contract';
import { ParticipantBoard } from '@/features/activity-connections/ParticipantBoard';
import { CommunityActivity } from '@/features/people-discovery/DiscoveryPreview';
import { idSchema } from '@/infrastructure/supabase/contracts';
import { mockMode } from '@/lib/config';
import { useRecruitment, useRecruitmentWrite } from './api';
import { ApplicationStatus } from './Applications';

export default function Detail() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const colors = useColors();
  const body = { groupId: id };
  const validId = idSchema.safeParse(id).success;
  const detail = useRecruitment('detail', body, validId);
  const refresh = useRecruitmentWrite('refresh');
  const { group, application, state } = detail.data ?? {};
  const activeApplication = application && ['PENDING', 'APPROVED', 'JOINED'].includes(application.status);
  const facts: [IconName, string | null | undefined][] = group ? [
    ['map-pin', group.area],
    ['calendar', group.frequency && frequencyLabels[group.frequency]],
    ['users', '현재 ' + group.memberCount + '명 · ' + group.slots + '명 모집'],
    ['info', group.ageRange],
  ] : [];
  return <Screen back pageWidth={660}>
    {!group && <Heading title="그룹 소개" />}
    {!validId ? <Empty title="그룹을 열 수 없어요" icon="users" /> :
      detail.isPending ? <Skeleton /> : detail.error ? <ErrorText error={detail.error} retry={() => void detail.refetch()} /> :
        <>
          {group ? <>
            <View style={styles.hero}>
              <ProgramPhoto activity={group.activityIds[0] ?? ''} artwork hero />
              <Row style={styles.wrap}>
                <Badge icon="users">{group.status === 'OPEN' ? '기존 모집 열림 · 새 신청 종료' : group.status === 'PAUSED' ? '모집 일시 중지' : '모집 종료'}</Badge>
                {mockMode && <T type="caption" color={colors.textSecondary}>가상 예시</T>}
              </Row>
              <Heading title={group.name} subtitle={group.description || undefined} />
              <T type="small">{group.activityLabels.join(' · ') || group.activityTitle || '함께 활동을 정하는 그룹'}</T>
              <View style={[styles.section, { borderColor: colors.border }]}>
                {facts.map(([icon, fact]) => fact ? <Row key={icon}><Icon name={icon} size={16} color={colors.textSecondary} />
                  <T type="small" style={styles.fact}>{fact}</T></Row> : null)}
              </View>
              {group.reasons.length > 0 && <T type="small">{group.reasons.join(' ')}</T>}
            </View>
            {state === 'eligible' && <View style={[styles.section, { borderColor: colors.border }]}>
              <ParticipantBoard scope="community" id={id} />
            </View>}
            <View style={[styles.section, { borderColor: colors.border }]}>
              <T type="h3" accessibilityRole="header">공개 활동 기록</T>
              <T type="small">{group.meetingCount ? '확인된 그룹 만남 ' + group.meetingCount + '회' : '공개된 만남 기록 없음'}</T>
              <CommunityActivity id={id} showComposition={false} />
            </View>
          </> : <Empty title={state === 'checking' ? '이동시간을 확인하고 있어요' :
            state === 'closed' ? '지금은 모집이 마감됐어요' : '지금은 참여할 수 없는 그룹이에요'} icon="users">
            {state === 'checking' ? <Button variant="secondary" label="이동시간 다시 확인" busy={refresh.isPending}
              onPress={() => refresh.mutate(body)} /> :
              !activeApplication && <NavRow href="/activities" title="다른 활동 살펴보기" icon="compass" />}
          </Empty>}
          {application && <Card><T type="h3">내 가입 신청</T><ApplicationStatus item={application} /></Card>}
        </>}
    <ErrorText error={refresh.error} />
  </Screen>;
}

const styles = StyleSheet.create({
  hero: { gap: 10 },
  wrap: { flexWrap: 'wrap' },
  section: { borderTopWidth: 1, paddingTop: 12, gap: 8 },
  fact: { flex: 1, minWidth: 0 },
});
