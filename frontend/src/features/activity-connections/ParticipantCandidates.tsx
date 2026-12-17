import { useState } from 'react';
import { Pressable, StyleSheet, View } from 'react-native';
import { Avatar } from '@/components/photos';
import { Badge, Button, Card, ErrorText, Heading, NavRow, Row, T, useColors } from '@/components/ui';
import { peopleHref } from '@/features/people-discovery/api';
import { useActivityConnectionWrite, usePodStatus, type ActivityScope, type Candidate } from './api';
import { ProgramReport } from './ProgramReport';
import { InterestMessageComposer } from './InterestMessageComposer';

export function CandidateGrid({ people, select, selected }: { people: Candidate[]; select: (id?: string) => void; selected?: string }) {
  const colors = useColors();
  const [width, setWidth] = useState(0);
  const columns = width >= 500 ? 4 : width >= 280 ? 3 : 2;
  const size = columns >= 3 ? 64 : 58;
  return <View onLayout={({ nativeEvent }) => setWidth(nativeEvent.layout.width)} style={styles.grid}>
    {people.map((person) => <Pressable key={person.id} accessibilityRole="button" accessibilityLabel={person.nickname + ' 보기'}
      aria-expanded={selected === person.id} accessibilityHint={[
        person.age === null ? undefined : person.age + '세', ...person.interests.slice(0, 2),
      ].filter(Boolean).join(', ') || undefined} onPress={() => select(selected === person.id ? undefined : person.id)}
      style={({ pressed }) => [styles.tile, { flexBasis: width ? Math.floor((width - 8 * (columns - 1)) / columns) : '46%',
        backgroundColor: selected === person.id || pressed ? colors.surfaceSubtle : colors.surface,
        borderColor: selected === person.id ? colors.actionPrimary : colors.border }]}>
      <Avatar path={person.photo} name={person.nickname} size={size} />
      <T type="small" style={styles.strong} numberOfLines={1}>{person.nickname}</T>
      {person.age !== null && <T type="caption" color={colors.textSecondary}>{person.age}세</T>}
      <T type="caption" color={colors.textSecondary} numberOfLines={2}>{person.interests.slice(0, 2).join(' · ') || '관심사 비공개'}</T>
      {person.reason ? <T type="caption" color={colors.textSecondary} numberOfLines={2}>{person.reason}</T> : null}
    </Pressable>)}
  </View>;
}

export function CandidateActions({ person, id, scope, available }: { person: Candidate; id: string; scope: ActivityScope; available: boolean }) {
  const [showMessage, setShowMessage] = useState(false);
  const write = useActivityConnectionWrite();
  const body = { peer: person.id, scope, context: id };
  const pod = usePodStatus(id, scope === 'program');
  const podPerson = pod.data?.enabled && !pod.data.room ? pod.data.people.find((item) => item.id === person.id) : undefined;
  return <Card>
    <Heading title={person.nickname} subtitle={person.bio || undefined} />
    <Row style={styles.wrap}>
      {person.met && <Badge>함께한 기록 있음</Badge>}
      {person.newcomer && <Badge>확인된 이전 참석 없음</Badge>}
    </Row>
    <Button label={person.saved ? '저장 취소' : '이 활동에 참가자 저장'} variant="secondary" busy={write.isPending}
      onPress={() => write.mutate({ action: 'save', body: { ...body, enabled: !person.saved } })} />
    {person.relationshipAllowed && person.contact && (showMessage ? <InterestMessageComposer peer={person.id} nickname={person.nickname} photo={person.photo}
      scope={scope} context={id} source="activity_detail" onCancel={() => setShowMessage(false)} />
      : <Button label="호감 메시지 쓰기" variant="secondary" icon="message-circle" onPress={() => setShowMessage(true)} />)}
    {person.relationshipAllowed && available && scope === 'program' && <NavRow title="활동 같이할래요?" icon="users"
      href={{ pathname: '/activities', params: { cohort: id, peer: person.id, scope, scopeId: id, source: 'activity_detail' } }} />}
    {!person.relationshipAllowed && <T type="small">공동 참석을 확인한 뒤 개인 요청을 보낼 수 있어요.</T>}
    {podPerson && <>
      <Button label={podPerson.selected ? '같은 조 희망 취소' : '이 사람과 같은 조 희망'} variant="ghost" compact busy={write.isPending}
        onPress={() => write.mutate({ action: 'prefer', body: { scope: 'pod', cohort: id, peer: person.id, enabled: !podPerson.selected } })} />
      <T type="caption">같은 조를 서로 희망하면 편성에 반영돼요. 내 선택은 비공개예요.</T>
    </>}
    <NavRow title={person.nickname + '님과 알아가기'} icon="user" href={peopleHref(scope, id, person.id)} />
    {scope === 'program' && <ProgramReport cohort={id} peer={person.id} />}
    <ErrorText error={write.error} />
  </Card>;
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
