import { Redirect, router, useLocalSearchParams } from 'expo-router';
import { useEffect, useState } from 'react';
import { Platform, Share } from 'react-native';
import { setStringAsync } from 'expo-clipboard';
import { Brand, Busy, Button, Card, Empty, ErrorText, Heading, NavRow, Screen, T } from '@/components/ui';
import { useApp, useData } from '@/lib/api';
import { pilotOrigin } from '@/lib/config';
import { useFriendTeamInvite, useTeamOnboarding, useTeamOnboardingWrite } from './api';
import {
  friendInviteCheckFailedCopy, friendInviteCopy,
  isTerminalInviteState, type FriendInviteState,
} from './friend-invite';
import { clearPendingFriendInvite, pendingFriendInviteToken, rememberPendingFriendInvite } from '@/lib/pending-friend-invite';
import {
  clearIssuedFriendInvite, loadIssuedFriendInvite, saveIssuedFriendInvite, type IssuedFriendInvite,
} from './friend-invite-storage';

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
  const [confirmReissue, setConfirmReissue] = useState(false);
  const [issued, setIssued] = useState<IssuedFriendInvite | null>(null);
  const pending = status.data?.invites.find((invite) => invite.state === 'PENDING');
  const origin = Platform.OS === 'web' ? pilotOrigin ?? globalThis.location?.origin : pilotOrigin;
  // Re-show the link issued on this device for the still-pending invite, so a
  // refresh does not force a reissue that would kill the already-shared link.
  const token = pending && issued?.inviteId === pending.id ? issued.token : undefined;
  const link = token && origin ? new URL('/friend-team-invite/' + token, origin).href : undefined;

  useEffect(() => {
    let live = true;
    void loadIssuedFriendInvite(uid).then((saved) => { if (live) setIssued(saved); });
    return () => { live = false; };
  }, [uid]);

  async function share() {
    if (!link) return;
    try {
      if (Platform.OS !== 'web') await Share.share({ message: 'Reel에서 함께할 팀에 초대해요.\n' + link });
      else if (globalThis.navigator?.share) await globalThis.navigator.share({ title: 'Reel 친구 초대', url: link });
      else if (!await setStringAsync(link)) throw new Error('초대 링크를 복사하지 못했어요.');
      setShared(true);
      setShareError(false);
    } catch {
      setShared(false);
      setLinkVisible(true);
      setShareError(true);
    }
  }

  function issue() {
    setShared(false);
    setLinkVisible(false);
    setShareError(false);
    write.mutate({ action: 'invite' }, { onSuccess: (result) => {
      const inviteId = result.invites.find((invite) => invite.state === 'PENDING')?.id;
      if (!result.token || !inviteId || uid !== useApp.getState().uid) return;
      const newInvite = { token: result.token, inviteId };
      setIssued(newInvite);
      setConfirmReissue(false);
      void saveIssuedFriendInvite(uid, newInvite);
    } });
  }

  if (status.isPending) return <Busy />;
  if (status.error) return <ErrorText error={status.error} retry={() => void status.refetch()} />;
  if (!status.data?.enabled) return <Empty title="친구 초대를 사용할 수 없어요" icon="users" />;
  return <Card>
    <FriendTeamHeading manage={manage} complete={status.data.complete} />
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
    <InviteLinkActions link={link} hasPending={Boolean(pending)} confirmReissue={confirmReissue}
      linkVisible={linkVisible} shared={shared} shareError={shareError} busy={write.isPending}
      onShare={() => void share()} onToggleLink={() => setLinkVisible(!linkVisible)}
      onRequestReissue={() => setConfirmReissue(true)} onIssue={issue}
      onBack={() => setConfirmReissue(false)} />
    {pending && <Button label="초대 취소" variant="ghost" disabled={write.isPending}
      onPress={() => write.mutate({ action: 'cancel', id: pending.id }, {
        onSuccess: () => { setIssued(null); void clearIssuedFriendInvite(uid); },
      })} />}
    <ErrorText error={write.error} />
  </Card>;
}

function FriendTeamHeading({ manage, complete }: { manage: boolean; complete: boolean }) {
  const next = manage ? '함께할 친구에게 초대 링크를 보내세요.' : '본인인증을 마친 친구가 초대를 수락하면 가입이 완료돼요.';
  return <Heading title={manage ? '친구 연결' : '친구와 함께 가입하기'}
    subtitle={complete ? '함께 소셜링에 참여할 수 있어요.' : next} />;
}

function InviteLinkActions({ link, hasPending, confirmReissue, linkVisible, shared, shareError, busy,
  onShare, onToggleLink, onRequestReissue, onIssue, onBack }: {
  link?: string; hasPending: boolean; confirmReissue: boolean; linkVisible: boolean;
  shared: boolean; shareError: boolean; busy: boolean;
  onShare: () => void; onToggleLink: () => void; onRequestReissue: () => void;
  onIssue: () => void; onBack: () => void;
}) {
  if (link && !confirmReissue) return <>
    <Button label="친구 초대 링크 공유" onPress={onShare} />
    <Button label={linkVisible ? '초대 링크 숨기기' : '초대 링크 직접 보기'} variant="ghost" compact
      onPress={onToggleLink} />
    {linkVisible && <T selectable type="small">{link}</T>}
    {shared && <T accessibilityLiveRegion="polite" type="small">친구에게 링크를 전달해 주세요.</T>}
    {shareError && <T accessibilityLiveRegion="polite" type="small">공유나 복사가 되지 않았어요. 링크를 직접 확인해 주세요.</T>}
    <Button label="새 초대 링크 만들기" variant="ghost" compact disabled={busy} onPress={onRequestReissue} />
  </>;
  if (hasPending && !confirmReissue) return <>
    <T accessibilityLiveRegion="polite">이미 보낸 초대 링크가 있어요. 새 링크를 만들면 기존 링크는 사용할 수 없게 돼요.</T>
    <Button label="새 초대 링크 만들기" variant="ghost" compact disabled={busy}
      onPress={onRequestReissue} />
  </>;
  return <>
    {hasPending && <T accessibilityLiveRegion="polite">새 링크를 만들면 이미 공유한 기존 링크는 사용할 수 없게 돼요.</T>}
    <Button label={hasPending ? '기존 링크를 무효로 하고 새 링크 만들기' : '친구 초대 링크 만들기'} busy={busy}
      onPress={onIssue} />
    {hasPending && <Button label="돌아가기" variant="ghost" compact disabled={busy} onPress={onBack} />}
  </>;
}

export function FriendTeamInvite() {
  const { token: raw } = useLocalSearchParams<{ token?: string }>();
  const token = pendingFriendInviteToken(raw) ?? undefined;
  return <FriendTeamInviteFlow key={token} token={token} />;
}

function FriendTeamInviteFlow({ token }: { token?: string }) {
  const uid = useApp((state) => state.uid);
  const [owner, setOwner] = useState(uid);
  if (!owner && uid) setOwner(uid);
  if (owner && owner !== uid) return <Screen header={false} pageWidth={565}>
    <Brand />
    <Empty title="로그인 계정이 바뀌었어요" icon="users">
      <T>이 계정으로 진행하려면 초대를 다시 확인해 주세요.</T>
      <Button label="현재 계정으로 초대 다시 확인" onPress={() => setOwner(uid)} />
    </Empty>
    <NavRow href="/onboarding" title="내 가입 상태 보기" icon="users" push />
  </Screen>;
  return <FriendTeamInviteDetails key={uid} token={token} />;
}

function FriendTeamInviteDetails({ token }: { token?: string }) {
  const ready = useApp((state) => state.ready);
  const uid = useApp((state) => state.uid);
  const self = useData('self');
  const preview = useFriendTeamInvite(token);
  const write = useTeamOnboardingWrite(uid);
  const state = preview.data?.state;
  const terminalCopy = friendInviteCopy[state && state !== 'valid' ? state : 'unavailable'];

  const response = write.isSuccess ? write.variables?.action : undefined;
  useInviteCleanup(token, uid, state, response);

  if (response === 'accept') return <Redirect href="/socialing" />;
  const respond = (action: 'accept' | 'decline') => {
    if (!token) return;
    // A failed response usually means the state just changed; re-read the
    // preview so the screen explains the new state instead of a raw error.
    write.mutate({ action, token }, { onError: () => void preview.refetch() });
  };
  const goOnboarding = (mode: 'login' | 'register') => {
    if (!token) return;
    rememberPendingFriendInvite(token, uid);
    router.push({ pathname: '/onboarding', params: { mode } });
  };
  return <Screen header={false} pageWidth={565}>
    <Brand />
    {!ready || (uid && self.isPending) || (token && preview.isPending) ? <Busy />
      : self.error ? <ErrorText error={self.error} retry={() => void self.refetch()} />
      : preview.error ? <Empty title={friendInviteCheckFailedCopy.title} icon="wifi-off">
        <T>{friendInviteCheckFailedCopy.body}</T>
        <Button label="다시 확인하기" onPress={() => void preview.refetch()} />
      </Empty>
      : response === 'decline' ? <Empty title="친구 초대를 거절했어요" icon="mail" />
      : token && state === 'valid' ? <ValidInviteCard expiresAt={preview.data?.expiresAt}
        isActive={Boolean(self.data?.active)} hasUid={Boolean(uid)} busy={write.isPending}
        error={write.error} onRespond={respond} onGoOnboarding={goOnboarding} />
      : <Empty title={terminalCopy.title} icon="clock">
        <T>{terminalCopy.body}</T>
        {state === 'self' && <NavRow href="/onboarding" title="내 초대 링크 다시 보기" icon="users" push />}
      </Empty>}
    <NavRow href="/onboarding"
      title="내 가입 상태 보기" icon="users" push />
  </Screen>;
}

function useInviteCleanup(token: string | undefined, uid: string | null, state: FriendInviteState | undefined, response: string | undefined) {
  useEffect(() => {
    if (token && ((state && isTerminalInviteState(state)) || response === 'accept' || response === 'decline')) {
      clearPendingFriendInvite(token, uid);
    }
  }, [token, state, response, uid]);
}

function ValidInviteCard({ expiresAt, isActive, hasUid, busy, error, onRespond, onGoOnboarding }: {
  expiresAt?: string; isActive: boolean; hasUid: boolean; busy: boolean; error: unknown;
  onRespond: (action: 'accept' | 'decline') => void;
  onGoOnboarding: (mode: 'login' | 'register') => void;
}) {
  return <Card>
    <Heading title="친구와 함께 시작할래요?" subtitle="두 사람의 본인인증과 동의가 확인되면 함께 소셜링을 신청할 수 있어요." />
    {expiresAt ? <T type="small">{displayTime(expiresAt)}까지 응답할 수 있어요.</T> : null}
    {isActive ? <>
      <Button label="친구 초대 수락" busy={busy} onPress={() => onRespond('accept')} />
      <Button label="친구 초대 거절" variant="ghost" disabled={busy}
        onPress={() => onRespond('decline')} />
    </> : hasUid ? <Button label="가입 계속하고 친구 초대 확인" onPress={() => onGoOnboarding('register')} />
      : <>
        <Button label="로그인하고 친구 초대 확인" onPress={() => onGoOnboarding('login')} />
        <Button label="회원가입하고 친구 초대 확인" variant="secondary" onPress={() => onGoOnboarding('register')} />
      </>}
    <ErrorText error={error} />
  </Card>;
}
