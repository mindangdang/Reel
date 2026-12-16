import { useState } from 'react';
import { View } from 'react-native';
import { Button, Card, Choice, ErrorText, Field, Row, T } from '@/components/ui';
import { useExperienceFlags, useExperienceWrite } from '@/features/activities/api';
import { useGroupExperience, usePlannerRoles } from './api';

// Minimal finish paths for obligations started before the group-experience
// surface retired. New quests and role claims stay blocked server-side;
// only completing a started quest, releasing a claimed role, and editing or
// deleting an own attendance memory note remain reachable here.

export function GroupObligations({ groupId }: { groupId: string }) {
  const flags = useExperienceFlags();
  const quests = useGroupExperience('quests', { groupId }, Boolean(flags.data?.group_quests));
  const planner = useGroupExperience('planner', { groupId }, Boolean(flags.data?.group_planner));
  const activityIds = planner.data?.activities.map((activity) => activity.id) ?? [];
  const roleReads = usePlannerRoles(groupId, activityIds, Boolean(flags.data?.group_planner));
  const write = useExperienceWrite('group_experience_write');
  const [confirmQuest, setConfirmQuest] = useState('');
  const pendingQuests = quests.data?.filter((quest) => quest.startedAt && !quest.completedAt) ?? [];
  const myRoles = roleReads.flatMap((read, index) => (read.data?.roles ?? [])
    .filter((role) => role.mine)
    .map((role) => ({ activityId: activityIds[index], activityTitle: planner.data?.activities[index]?.title ?? '',
      role: role.role })));
  if (!pendingQuests.length && !myRoles.length) {
    return <ErrorText error={quests.error ?? planner.error} />;
  }
  return <Card>
    <T type="h3" accessibilityRole="header">진행 중인 그룹 약속 마무리</T>
    {pendingQuests.map((quest) => <View key={quest.id} style={{ gap: 7 }}>
      <T type="h3">{quest.title}</T>
      <T type="small">{quest.description}</T>
      <Button label={confirmQuest === quest.id ? '함께 완료했어요' : '퀘스트 완료 표시'} variant="secondary"
        busy={write.isPending} onPress={() => {
          if (confirmQuest !== quest.id) { setConfirmQuest(quest.id); return; }
          write.mutate({ action: 'quest_complete', body: { groupId, quest: quest.id, confirmed: true } },
            { onSuccess: () => setConfirmQuest('') });
        }} />
    </View>)}
    {myRoles.map((entry) => <Row key={entry.activityId + entry.role} style={{ flexWrap: 'wrap', justifyContent: 'space-between' }}>
      <T>{entry.activityTitle} · {entry.role}</T>
      <Button label="역할 내려놓기" variant="ghost" compact busy={write.isPending}
        onPress={() => write.mutate({ action: 'role_release',
          body: { groupId, activityId: entry.activityId, role: entry.role } })} />
    </Row>)}
    <ErrorText error={write.error ?? quests.error ?? planner.error} />
  </Card>;
}

export function MeetingMemory({ groupId, meetingId }: { groupId: string; meetingId: string }) {
  const flags = useExperienceFlags();
  const enabled = Boolean(flags.data?.activities && flags.data?.group_memories);
  const overview = useGroupExperience('overview', { groupId }, enabled);
  const write = useExperienceWrite('group_experience_write');
  const [editing, setEditing] = useState(false);
  const [note, setNote] = useState('');
  const [revisit, setRevisit] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const entry = overview.data?.memoryMeetings.find((item) => item.id === meetingId && item.canWrite);
  if (!entry) return null;
  return <Card>
    <T type="h3" accessibilityRole="header">함께한 기록</T>
    {entry.note && !editing ? <T>{entry.note}</T> : null}
    {entry.revisit && !editing ? <T type="small">다시 가고 싶은 곳으로 표시했어요.</T> : null}
    {editing ? <>
      <Field label="그룹에 남길 한 줄 기록" maxLength={300} value={note} onChangeText={setNote} multiline />
      <Choice label="다시 가고 싶어요" active={revisit} onPress={() => setRevisit(!revisit)} />
      <Row style={{ flexWrap: 'wrap' }}>
        <Button label="공동 기록 저장" variant="secondary" disabled={!note.trim()} busy={write.isPending}
          onPress={() => write.mutate({ action: 'memory_save', body: { meetingId, note, revisit } },
            { onSuccess: () => setEditing(false) })} />
        <Button label="작성 취소" variant="ghost" disabled={write.isPending} onPress={() => setEditing(false)} />
      </Row>
    </> : <Row style={{ flexWrap: 'wrap' }}>
      <Button label={entry.note ? '한 줄 기록 수정' : '한 줄 기록 남기기'} variant="ghost" onPress={() => {
        setNote(entry.note ?? '');
        setRevisit(Boolean(entry.revisit));
        setEditing(true);
      }} />
      {entry.note ? <Button label={confirmDelete ? '내 기록 삭제 확인' : '내 기록 삭제'} variant="ghost"
        busy={write.isPending} onPress={() => confirmDelete
          ? write.mutate({ action: 'memory_delete', body: { meetingId } },
            { onSuccess: () => setConfirmDelete(false) })
          : setConfirmDelete(true)} /> : null}
    </Row>}
    <ErrorText error={write.error} />
  </Card>;
}
