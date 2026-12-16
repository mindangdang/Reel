import { useMutation, useQuery } from '@tanstack/react-query';
import { Image } from 'expo-image';
import { useState } from 'react';
import { View } from 'react-native';
import { z } from 'zod';
import { Button, Card, Choice, ErrorText, Field, Row, Skeleton, T } from '@/components/ui';
import { useExperienceFlags, useExperienceWrite } from '@/features/activities/api';
import { queryClient, useApp } from '@/lib/api';
import { photoDataUrl, photoRequest } from '@/lib/private-photo';
import { useGroupExperience, usePlannerRoles } from './api';

// Minimal finish paths for obligations started before the group-experience
// surface retired. New quests and role claims stay blocked server-side;
// only completing a started quest, releasing a claimed role, editing or
// deleting an own attendance memory note, and managing existing regular
// group memory photos remain reachable here. New memory-photo uploads are
// blocked server-side (migration 155); this surface never offers one.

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

const gallerySchema = z.object({ canUpload: z.boolean(),
  photos: z.array(z.object({ id: z.uuid(), mine: z.boolean(), shared: z.boolean() })) });
type PhotoAction = 'delete' | 'report' | 'withdraw' | 'restore';

// Existing regular group memory photos only: list, read, own delete, own
// sharing withdrawal and explicit re-sharing, and reporting another
// member's shared photo. Restore requires the same two-step confirmation
// as the retired surface, so sharing is never re-enabled silently.
export function MeetingPhotos({ meetingId }: { meetingId: string }) {
  const uid = useApp((state) => state.uid);
  const key = [uid, 'memory_photos', meetingId];
  const [selected, setSelected] = useState<string>();
  const [confirm, setConfirm] = useState<PhotoAction>();
  const [feedback, setFeedback] = useState('');
  const gallery = useQuery({
    queryKey: key, enabled: Boolean(uid), gcTime: 0,
    queryFn: async () => gallerySchema.parse(await (await photoRequest({ action: 'list', meeting: meetingId })).json()),
  });
  const active = gallery.data?.photos.find((item) => item.id === selected);
  const photo = useQuery({
    queryKey: [...key, active?.id], enabled: Boolean(active), gcTime: 0,
    queryFn: () => photoDataUrl(active!.id),
  });
  const change = useMutation({
    mutationFn: async (action: PhotoAction) => {
      setFeedback('');
      if (active) await photoRequest({ action, photo: active.id });
    },
    onSuccess: async (_changed, action) => {
      if (action === 'delete') setSelected(undefined);
      if (action === 'report') setFeedback('사진 신고를 접수했어요.');
      if (action === 'withdraw') setFeedback('이제 나만 볼 수 있어요.');
      if (action === 'restore') setFeedback('그룹에 다시 공유했어요.');
      setConfirm(undefined);
      await queryClient.invalidateQueries({ queryKey: key });
    },
  });
  const ask = (action: PhotoAction) => confirm === action ? change.mutate(action) : setConfirm(action);
  if (!gallery.data?.photos.length) return <ErrorText error={gallery.error} />;
  return <Card>
    <T type="h3" accessibilityRole="header">함께한 사진</T>
    <Row style={{ flexWrap: 'wrap' }}>{gallery.data.photos.map((item, index) =>
      <Choice key={item.id} label={item.shared ? `그룹 사진 ${index + 1}` : `나만 보는 사진 ${index + 1}`}
        active={selected === item.id}
        onPress={() => { setSelected(selected === item.id ? undefined : item.id); setConfirm(undefined); setFeedback(''); }} />)}</Row>
    {active && <>
      {photo.isPending && <Skeleton count={1} />}
      {photo.data ? <Image source={photo.data} contentFit="contain" cachePolicy="none" alt="그룹에 공유한 추억 사진"
        style={{ width: '100%', height: 190 }} /> : null}
      <ErrorText error={photo.error} />
      {active.mine ? <Row style={{ flexWrap: 'wrap' }}>
        <Button label={confirm === 'delete' ? '사진 삭제 확인' : '내 사진 삭제'} variant="ghost" busy={change.isPending}
          onPress={() => ask('delete')} />
        {active.shared ? <Button label={confirm === 'withdraw' ? '공유 철회 확인' : '공유 철회'} variant="ghost"
          busy={change.isPending} onPress={() => ask('withdraw')} /> :
          <Button label={confirm === 'restore' ? '그룹에 다시 공유 확인' : '그룹에 다시 공유'} variant="ghost"
            busy={change.isPending} onPress={() => ask('restore')} />}
      </Row> : <Button label={confirm === 'report' ? '사진 신고 확인' : '사진 신고'} variant="ghost"
        busy={change.isPending} onPress={() => ask('report')} />}
    </>}
    {feedback ? <T>{feedback}</T> : null}
    <ErrorText error={change.error} />
  </Card>;
}
