import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { router } from 'expo-router';
import { useState } from 'react';
import { z } from 'zod';
import { Busy, Button, Card, Choice, ErrorText, Field, NavRow, Row, T, useColors } from '@/components/ui';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { useApp, useCommand, useData } from '@/lib/api';
import type { Group, Person } from '@/lib/types';
import { GroupPreflight, useGroupPreflight } from './preflight';

const socialNotificationModes = [
  { mode: 'realtime', label: '실시간' },
  { mode: 'digest', label: '하루 한 번 요약' },
  { mode: 'off', label: '끄기' },
] as const;
const preferenceSchema = z.object({
  mode: z.enum(['realtime', 'digest', 'off']),
  timezone: z.string(),
  digestHour: z.number().int().min(0).max(23),
});
type Preference = z.infer<typeof preferenceSchema>;
type PreferenceUpdate = Pick<Preference, 'mode'> & Partial<Omit<Preference, 'mode'>>;

function DigestTime({ preference, timezone, busy, save }: {
  preference: Preference; timezone: string; busy: boolean; save: (value: PreferenceUpdate) => void;
}) {
  const [hour, setHour] = useState(String(preference.digestHour));
  const valid = /^\d{1,2}$/.test(hour) && Number(hour) <= 23;
  return <>
    <T type="small">현재 설정된 시간대 · {preference.timezone}</T>
    <Field label="요약 받을 시각 (0~23시)" value={hour} onChangeText={setHour} inputMode="numeric" maxLength={2} editable={!busy} />
    <Button label="요약 시간 저장" variant="secondary" compact busy={busy}
      disabled={!valid || (Number(hour) === preference.digestHour && timezone === preference.timezone)}
      onPress={() => save({ mode: 'digest', digestHour: Number(hour), timezone })} />
    {timezone !== preference.timezone && <T type="small">저장하면 이 기기의 시간대({timezone})를 사용해요.</T>}
  </>;
}

function SocialNotificationSettings({ room, uid }: { room: string; uid: string }) {
  const queryClient = useQueryClient();
  const queryKey = [uid, 'group-social-notifications', room];
  const timezone = Intl.DateTimeFormat().resolvedOptions().timeZone || 'Asia/Seoul';
  const preference = useQuery({
    queryKey,
    queryFn: () => rpcOutput('group_notification_preferences', 'get', { room }, preferenceSchema),
  });
  const save = useMutation({
    mutationFn: (value: PreferenceUpdate) => {
      if (useApp.getState().uid !== uid) throw new Error('다시 로그인해 주세요.');
      return rpcOutput('group_notification_preferences', 'set', { room, ...value }, preferenceSchema);
    },
    onMutate: () => queryClient.cancelQueries({ queryKey }),
    onSuccess: (value) => queryClient.setQueryData(queryKey, value),
  });
  return <Card>
    <T type="h3">그룹 소셜 알림</T>
    <T type="small">채팅, 사진, 답장, 반응 소식을 기기에서 받을 방법을 정해요. 약속·결제 안내는 앱 알림함에서 확인할 수 있어요.</T>
    {preference.isPending ? <Busy /> : <ErrorText error={preference.error} retry={() => void preference.refetch()} />}
    {preference.data && <>
      <Row style={{ flexWrap: 'wrap' }}>
        {socialNotificationModes.map(({ mode, label }) => <Choice key={mode} label={label} compact
          active={mode === preference.data?.mode}
          onPress={() => {
            if (mode !== preference.data?.mode && !save.isPending) save.mutate(mode === 'digest' ? { mode, timezone } : { mode });
          }} />)}
      </Row>
      {preference.data.mode === 'digest' && <DigestTime
        key={preference.data.digestHour + preference.data.timezone}
        preference={preference.data} timezone={timezone} busy={save.isPending} save={save.mutate} />}
    </>}
    <ErrorText error={save.error} />
  </Card>;
}

export function useChatGroupSettings(id: string, settings: boolean, item: Group | null | undefined) {
  const [leave, setLeave] = useState(false);
  const [candidateOffset, setCandidateOffset] = useState(0);
  const [invitee, setInvitee] = useState<Person>();
  const hasRoom = Boolean(item && !['EXPIRED', 'DISBANDED'].includes(item.status) && item.memberCount + item.pendingCount < 6);
  const canInvite = hasRoom && !item?.friendGroup;
  const candidates = useData('group_candidates', { id, offset: candidateOffset }, settings && canInvite);
  const preflight = useGroupPreflight(invitee ? [invitee.id] : [], settings && canInvite && Boolean(invitee), id);
  return { leave, setLeave, candidateOffset, setCandidateOffset, invitee, setInvitee, canInvite, candidates, preflight };
}

export function ChatGroupSettings({ item, uid, controls, update, onBlock }: {
  item: Group; uid: string | null; controls: ReturnType<typeof useChatGroupSettings>;
  update: ReturnType<typeof useCommand>; onBlock: () => void;
}) {
  const colors = useColors();
  const id = item.id;
  const { leave, setLeave, candidateOffset, setCandidateOffset, invitee, setInvitee, canInvite, candidates, preflight } = controls;
  const report = (params: { groupId?: string; userId?: string }) => router.push({ pathname: '/report', params });
  return <>
      {!item.friendGroup && !['EXPIRED', 'DISBANDED'].includes(item.status) && <NavRow
        href={{ pathname: '/group-recruitment-settings/[id]', params: { id } }}
        title="모집 설정과 가입 신청" icon="users" />}
      {uid && item.activatedAt && ['ACTIVE', 'MEETING_SCHEDULED', 'VERIFIED'].includes(item.status) &&
        <SocialNotificationSettings room={id} uid={uid} />}
      <Card><T type="h3">그룹 구성원</T>
        {item.members.map((member) => <Row key={member.id} style={{ justifyContent: 'space-between', flexWrap: 'wrap' }}>
          <T>{member.nickname}{member.id === uid ? ' (나)' : ''}</T>
          {member.id !== uid && <Row>
            <Button label="차단" variant="ghost" compact onPress={() => update.mutate({ action: 'block', body: { userId: member.id } }, { onSuccess: onBlock })} />
            <Button label="신고" variant="ghost" compact onPress={() => report({ userId: member.id })} />
          </Row>}
        </Row>)}
      </Card>
      {canInvite && <Card>
        <T type="h3">친구 추가 초대</T>
        {candidates.isPending ? <Busy /> : <ErrorText error={candidates.error} retry={() => void candidates.refetch()} />}
        {candidates.data?.length === 0 && <T color={colors.textSecondary}>지금 초대할 수 있는 친구가 없어요.</T>}
        {candidates.data?.map((person) =>
          <Row key={person.id} style={{ justifyContent: 'space-between', flexWrap: 'wrap' }}>
            <T>{person.nickname} · {person.region}</T>
            <Button label={invitee?.id === person.id ? '선택됨' : '이동 시간 확인'} compact variant="secondary" disabled={update.isPending || invitee?.id === person.id} onPress={() => setInvitee(person)} />
          </Row>)}
        {invitee && <>
          <T type="small">{invitee.nickname}님 초대</T>
          <GroupPreflight check={preflight} />
          <Button label="추가 초대 보내기" icon="send" busy={update.isPending}
            disabled={Boolean(preflight.error) || preflight.data?.state !== 'ready'}
            onPress={() => update.mutate({ action: 'invite', body: { groupId: id, userId: invitee.id } }, {
              onSuccess: () => setInvitee(undefined), onError: () => void preflight.refetch(),
            })} />
        </>}
        <Row>
          {candidateOffset > 0 && <Button label="이전 후보" variant="ghost" compact onPress={() => setCandidateOffset(candidateOffset - 24)} />}
          {candidates.data?.length === 24 && <Button label="다음 후보" variant="ghost" compact onPress={() => setCandidateOffset(candidateOffset + 24)} />}
        </Row>
      </Card>}
      <Card>
        <Button variant="ghost" label="그룹 신고" icon="flag" onPress={() => report({ groupId: id })} />
        <Button variant="danger" label={leave ? '그룹 탈퇴 확인' : '그룹 탈퇴'} icon="log-out" busy={update.isPending}
          onPress={() => leave ? update.mutate({ action: 'leave_group', body: { groupId: id } }, { onSuccess: () => router.replace('/groups') }) : setLeave(true)} />
        {leave && <Button variant="ghost" label="돌아가기" onPress={() => setLeave(false)} />}
      </Card>
  </>;
}
