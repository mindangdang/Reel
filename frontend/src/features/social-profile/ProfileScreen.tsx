import { router } from 'expo-router';
import { setStringAsync } from 'expo-clipboard';
import { useState } from 'react';
import { View } from 'react-native';
import { Avatar } from '@/components/photos';
import { Badge, Busy, Button, Card, useColors, ErrorText, Heading, NavRow, Row, Screen, T } from '@/components/ui';
import { supabase, useApp, useData } from '@/lib/api';
import { interests, pilotOrigin } from '@/lib/config';
import { detachPush } from '@/lib/push';
import type { Self } from '@/lib/types';


export default function ProfileScreen() {
  const uid = useApp((state) => state.uid);
  const result = useData('self');
  if (result.isPending) return <Screen><Busy /></Screen>;
  if (result.error || !result.data) return <Screen><ErrorText error={result.error} retry={() => void result.refetch()} /></Screen>;
  return uid && result.data.id === uid ? <ProfileContent key={uid} self={result.data} /> : <Screen><Busy /></Screen>;
}

function ProfileContent({ self }: { self: Self }) {
  const colors = useColors();
  const [error, setError] = useState<unknown>();
  const [busy, setBusy] = useState(false);
  const [copy, setCopy] = useState<'copied' | 'failed'>();
  async function copyInviteId() {
    if (self.id !== useApp.getState().uid) return;
    setCopy(undefined);
    try {
      const copied = await setStringAsync(self.id, { android: { isSensitive: true } });
      if (self.id === useApp.getState().uid) setCopy(copied ? 'copied' : 'failed');
    } catch {
      if (self.id === useApp.getState().uid) setCopy('failed');
    }
  }
  async function signOut() {
    setBusy(true);
    setError(undefined);
    try {
      await detachPush();
      const { error: failure } = await supabase.auth.signOut({ scope: 'local' });
      if (failure) throw new Error('로그아웃을 완료하지 못했어요.');
    } catch (failure) { setError(failure); }
    finally { setBusy(false); }
  }
  return <Screen location={self.region}>
    <Heading title="내 프로필" subtitle="관계와 만남 기록은 실제 활동과 만남을 기준으로 관리해요." />
    <Card>
      <T type="h3" accessibilityRole="header">프로필</T>
      <Row style={{ gap: 13 }}><Avatar path={self.photo} name={self.nickname ?? '내'} size={72} />
        <View style={{ flex: 1, gap: 5 }}>
          <T type="h2">{self.nickname}</T>
          <T type="small" color={colors.textSecondary}>{[self.age != null ? self.age + '세' : null, self.region].filter(Boolean).join(' · ')}</T>
        </View>
      </Row>
      <Row style={{ flexWrap: 'wrap' }}>
        {self.identity && <Badge icon="shield">본인 인증 완료</Badge>}
        {self.face && <Badge icon="user-check">얼굴 확인 완료</Badge>}
      </Row>
      <Row style={{ flexWrap: 'wrap', gap: 5 }}>
        {interests.filter((interest) => self.interests.includes(interest.id)).map((interest) => <Badge key={interest.id}>{interest.label}</Badge>)}
      </Row>
      <NavRow href="/profile-edit" title="프로필 수정" icon="edit-2" />
      <Button label="프로그램 초대용 ID 복사" icon="copy" variant="ghost" onPress={() => void copyInviteId()} />
      {copy === 'copied' && <T accessibilityLiveRegion="polite">프로그램 초대용 ID를 복사했어요.</T>}
      {copy === 'failed' && <T accessibilityLiveRegion="polite">클립보드에 복사하지 못했어요. 브라우저 권한을 확인해 주세요.</T>}
    </Card>
    <Card>
      <T type="h3" accessibilityRole="header">친구와 만남</T>
      <NavRow href="/settings?section=team" title="가입 친구·팀 연결 관리" subtitle="초대, 수락, 연결 해제" icon="users" />
      <NavRow href="/friends" title="실제 만난 친구" subtitle="개인 대화와 함께할 활동" icon="user-check" />
      <NavRow href="/activity-history" title="만남 기록" icon="clock" />
      <NavRow href="/my-applications" title="공개 활동 신청 내역" icon="calendar" />
    </Card>
    <Card>
      <T type="h3" accessibilityRole="header">크레딧과 기록</T>
      <NavRow href="/friend-points" title="크레딧 잔액 및 원장" subtitle="잔액·예치·보상·반환 기록을 구분해요." icon="star" />
    </Card>
    <Card>
      <T type="h3" accessibilityRole="header">설정 및 지원</T>
      <NavRow href="/settings?section=privacy" title="개인정보 및 안전" icon="shield" />
      <NavRow href="/settings?section=push" title="알림 설정" icon="bell" />
      <NavRow href="/settings?section=deposits" title="보증금·환불 내역" icon="credit-card" />
      <NavRow href="/settings?section=support" title="고객지원" icon="help-circle" />
      {(self.admin || self.contentOperator || self.supplierOperator) && Boolean(pilotOrigin) &&
        <NavRow href="/pilot-operations" title="운영자 인증 및 도구" icon="settings" />}
      {self.admin && !pilotOrigin && <>
        <NavRow href="/experience-operations" title="프로그램 운영" icon="settings" />
        <NavRow href="/market-admin" title="동네 수요와 운영 대기열" icon="settings" />
        <NavRow href="/moderation" title="신고·이의제기 검토" icon="shield" />
      </>}
      <ErrorText error={error} />
      <Row style={{ flexWrap: 'wrap' }}>
        <Button label="로그아웃" variant="ghost" busy={busy} onPress={() => void signOut()} />
        <Button label="회원 탈퇴 요청" variant="danger" onPress={() => router.push('/settings?section=delete')} />
      </Row>
    </Card>
  </Screen>;
}
