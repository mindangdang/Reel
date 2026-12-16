import { Redirect, router, useLocalSearchParams } from 'expo-router';
import { useState } from 'react';
import { Platform, Share } from 'react-native';
import { setStringAsync } from 'expo-clipboard';
import { Brand, Busy, Button, Card, Empty, ErrorText, Heading, NavRow, Screen, T } from '@/components/ui';
import { useApp, useData } from '@/lib/api';
import { pilotOrigin } from '@/lib/config';
import { useFriendTeamInvite, useTeamOnboarding, useTeamOnboardingWrite } from './api';

const inviteState = { PENDING: '응답 대기 중', ACCEPTED: '수락됨', DECLINED: '거절됨', CANCELLED: '취소됨', EXPIRED: '만료됨' };
const displayTime = (value: string) =>
  new Date(value).toLocaleString('ko-KR', { timeZone: 'Asia/Seoul', month: 'long', day: 'numeric', hour: '2-digit', minute: '2-digit' });

export function FriendTeam({ uid, manage = false }: { uid: string; manage?: boolean }) {
  const status = useTeamOnboarding(uid);
  const write = useTeamOnboardingWrite(uid);
  const [shared, setShared] = useState(false);
  const [linkVisible, setLinkVisible] = useState(false);
  const [shareError, setShareError] = useState(false);
  const [disconnect, setDisconnect] = useState<string>();
  const pending = status.data?.invites.find((invite) => invite.state === 'PENDING');
  const origin = Platform.OS === 'web' ? pilotOrigin ?? globalThis.location?.origin : pilotOrigin;
  const token = pending ? write.data?.token : undefined;
  const link = token && origin ? new URL('/friend-team-invite/' + token, origin).href : undefined;

  async function share() {
    if (!link) return;
    try {
      if (Platform.OS !== 'web') await Share.share({ message: 'Find Friend에서 함께할 팀에 초대해요.\n' + link });
      else if (globalThis.navigator?.share) await globalThis.navigator.share({ title: 'Find Friend 친구 초대', url: link });
      else if (!await setStringAsync(link)) throw new Error('초대 링크를 복사하지 못했어요.');
      setShared(true);
      setShareError(false);
    } catch {
      setShared(false);
      setLinkVisible(true);
      setShareError(true);
    }
  }

  if (status.isPending) return <Busy />;
  if (status.error) return <ErrorText error={status.error} retry={() => void status.refetch()} />;
  if (!status.data?.enabled) return <Empty title="친구 초대를 사용할 수 없어요" icon="users" />;
  return <Card>
    <Heading title={manage ? '친구 연결' : '친구와 함께 가입하기'}
      subtitle={status.data.complete ? '함께 소셜링에 참여할 수 있어요.' : '본인인증을 마친 친구가 초대를 수락하면 가입이 완료돼요.'} />
    {status.data.friends.map((friend) => <Card key={friend.id}>
      <T type="h3">{friend.name}</T>
      {disconnect === friend.id && <T>연결을 해제하면 이 친구와 새 매칭을 신청하려면 다시 초대해야 해요.</T>}
      <Button label={disconnect === friend.id ? '연결 해제 확인' : '연결 해제'} variant="ghost" compact busy={write.isPending}
        onPress={() => {
          if (disconnect !== friend.id) setDisconnect(friend.id);
          else write.mutate({ action: 'disconnect', id: friend.id }, { onSuccess: () => setDisconnect(undefined) });
        }} />
      {disconnect === friend.id && <Button label="돌아가기" variant="ghost" compact onPress={() => setDisconnect(undefined)} />}
    </Card>)}
    {pending ? <T accessibilityLiveRegion="polite">친구가 {displayTime(pending.expiresAt)}까지 응답할 수 있어요.</T>
      : status.data.invites[0] && <T accessibilityLiveRegion="polite">최근 초대 · {inviteState[status.data.invites[0].state]}</T>}
    {link ? <>
      <Button label="친구 초대 링크 공유" onPress={() => void share()} />
      <Button label={linkVisible ? '초대 링크 숨기기' : '초대 링크 직접 보기'} variant="ghost" compact
        onPress={() => setLinkVisible(!linkVisible)} />
      {linkVisible && <T selectable type="small">{link}</T>}
      {shared && <T accessibilityLiveRegion="polite" type="small">친구에게 링크를 전달해 주세요.</T>}
      {shareError && <T accessibilityLiveRegion="polite" type="small">공유나 복사가 되지 않았어요. 링크를 직접 확인해 주세요.</T>}
    </> : <Button label={pending ? '새 초대 링크 만들기' : '친구 초대 링크 만들기'} busy={write.isPending}
      onPress={() => { setShared(false); setLinkVisible(false); setShareError(false); write.mutate({ action: 'invite' }); }} />}
    {pending && <Button label="초대 취소" variant="ghost" disabled={write.isPending}
      onPress={() => write.mutate({ action: 'cancel', id: pending.id })} />}
    <ErrorText error={write.error} />
  </Card>;
}

export function FriendTeamInvite() {
  const { token: raw } = useLocalSearchParams<{ token?: string }>();
  const token = typeof raw === 'string' && /^[a-f0-9]{64}$/.test(raw) ? raw : undefined;
  const ready = useApp((state) => state.ready);
  const uid = useApp((state) => state.uid);
  const self = useData('self');
  const preview = useFriendTeamInvite(token);
  const write = useTeamOnboardingWrite(uid);
  if (write.isSuccess && write.variables?.action === 'accept') return <Redirect href="/socialing" />;
  return <Screen header={false} pageWidth={565}>
    <Brand />
    {!ready || (uid && self.isPending) || (token && preview.isPending) ? <Busy />
      : preview.error ? <ErrorText error={preview.error} retry={() => void preview.refetch()} />
      : write.isSuccess && write.variables?.action === 'decline' ? <Empty title="친구 초대를 거절했어요" icon="mail" />
      : token && preview.data ? <Card>
        <Heading title="친구와 함께 시작할래요?" subtitle="두 사람의 본인인증과 동의가 확인되면 함께 소셜링을 신청할 수 있어요." />
        <T type="small">{displayTime(preview.data.expiresAt)}까지 응답할 수 있어요.</T>
        {self.data?.active ? <>
          <Button label="친구 초대 수락" busy={write.isPending} onPress={() => write.mutate({ action: 'accept', token })} />
          <Button label="친구 초대 거절" variant="ghost" disabled={write.isPending}
            onPress={() => write.mutate({ action: 'decline', token })} />
        </> : <Button label="로그인하고 친구 초대 확인" onPress={() => router.push({
          pathname: '/onboarding', params: { friendTeamInvite: token },
        })} />}
        <ErrorText error={write.error} />
      </Card> : <Empty title="사용할 수 없는 친구 초대장이에요" icon="clock">
        <T>친구에게 새 링크를 요청할 수 있어요.</T>
      </Empty>}
    <NavRow href="/onboarding" title="내 가입 상태 보기" icon="users" push />
  </Screen>;
}
